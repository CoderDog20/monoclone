import SwiftUI
import AppKit
import Observation

/// The resolved colours for one config. Pure, so tests can check it without a window.
struct AppearancePalette {
    var bg, canvasShade, sidebar, panel, raised, menu, hover, selected, line, text, dim, faint, accent: Color
    var toggle, add, del, local, cloud, offline, codex, claudeSecond, sendCloud: Color

    static func make(_ c: AppearanceConfig, dark: Bool) -> AppearancePalette {
        func over(_ hex: String, _ fallback: Color) -> Color { AppearanceColor.color(hex) ?? fallback }
        func named(_ key: String, _ fallback: Color) -> Color { c.sourceColors[key].flatMap(AppearanceColor.color) ?? fallback }
        let ink: Double = dark ? 1 : 0          // overlays are white on dark, black on light
        func mix(_ base: Double, _ extreme: Double) -> Double { base + (extreme - base) * c.textContrast }
        let accent = over(c.accentHex, Color(red: 0.91, green: 0.45, blue: 0.27))
        return AppearancePalette(
            bg: Color(white: dark ? 0.055 : 0.97),
            canvasShade: (dark ? Color.black : Color.white).opacity(c.canvasShade),
            sidebar: Color(white: dark ? 0.075 : 0.94).opacity(c.sidebarOpacity),
            panel: Color(white: ink, opacity: c.panelOpacity),
            raised: Color(white: ink, opacity: c.raisedOpacity),
            menu: Color(white: dark ? 0.13 : 0.985).opacity(c.menuOpacity),
            hover: Color(white: ink, opacity: c.hoverOpacity),
            selected: Color(white: ink, opacity: c.selectedOpacity),
            line: Color(white: ink, opacity: c.lineOpacity),
            text: Color(white: dark ? mix(0.88, 1) : mix(0.12, 0)),
            dim: Color(white: dark ? mix(0.66, 0.85) : mix(0.36, 0.15)),
            faint: Color(white: dark ? mix(0.56, 0.75) : mix(0.46, 0.25)),
            accent: accent,
            toggle: named("toggle", Color(white: 0.52)),
            add: named("add", Color(red: 0.35, green: 0.8, blue: 0.5)),
            del: named("del", Color(red: 0.93, green: 0.35, blue: 0.35)),
            local: named("local", Color(red: 0.32, green: 0.78, blue: 0.62)),
            cloud: named("cloud", Color(red: 0.96, green: 0.36, blue: 0.64)),
            offline: named("offline", Color(red: 0.25, green: 0.68, blue: 1.0)),
            codex: named("codex", Color(red: 0.45, green: 0.42, blue: 1.0)),
            claudeSecond: named("claude2", Color(red: 0.96, green: 0.36, blue: 0.64)),
            sendCloud: named("sendCloud", Color(red: 0.62, green: 0.55, blue: 0.95)))
    }
}

/// Live appearance state. SwiftUI views read it through `T`, so any change repaints without a restart.
@Observable
final class AppearanceStore {
    static let shared = AppearanceStore()

    var config: AppearanceConfig { didSet { if config != oldValue { configChanged() } } }
    var presets: [AppearancePreset] = []
    var activePreset: String?
    private(set) var palette: AppearancePalette
    private(set) var isDark = true
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// `persist: false` keeps tests and previews away from the user's saved file.
    init(persist: Bool? = nil) {
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        self.persist = persist ?? !testing
        var file = AppearanceFile()
        if self.persist, let data = try? Data(contentsOf: PersonalConfig.url("appearance")) { file = AppearanceFile.decode(data) }
        file.config.clamp()
        config = file.config; presets = file.presets; activePreset = file.activePreset
        palette = AppearancePalette.make(file.config, dark: true)
        refresh()
        if self.persist {
            observer = NotificationCenter.default.addObserver(forName: PersonalConfig.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
    }

    // MARK: Resolved values used by T and the glass helpers

    static func systemIsDark() -> Bool {
        (NSApp?.effectiveAppearance ?? NSApplication.shared.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    private func refresh() {
        isDark = config.scheme == .auto ? Self.systemIsDark() : config.scheme != .light
        palette = AppearancePalette.make(config, dark: isDark)
    }
    var colorScheme: ColorScheme { isDark ? .dark : .light }
    var reduceMotion: Bool {
        switch config.motion {
        case .reduce: return true
        case .full: return false
        case .system: return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }
    func radius(_ base: CGFloat) -> CGFloat { base * CGFloat(config.cornerScale) }
    var density: CGFloat { CGFloat(config.density.factor) }
    /// Source or named colour override, for the providers code: `color(for: "claude")`. Nil means no override.
    func color(for key: String) -> Color? { config.sourceColors[key].flatMap(AppearanceColor.color) }
    /// Seconds after applying the speed setting; zero when motion is reduced.
    func duration(_ base: Double) -> Double { reduceMotion ? 0 : base / config.animationSpeed }

    func font(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let s = size * CGFloat(config.uiScale)
        if !config.uiFont.isEmpty, design == .default { return .custom(config.uiFont, size: s).weight(weight) }
        if !config.monoFont.isEmpty, design == .monospaced { return .custom(config.monoFont, size: s).weight(weight) }
        return .system(size: s, weight: weight, design: design)
    }

    // MARK: Presets

    var allPresets: [AppearancePreset] { AppearancePreset.builtIns + presets }
    func apply(_ preset: AppearancePreset) { config = preset.config; activePreset = preset.id; save() }
    @discardableResult func saveCurrent(as name: String) -> AppearancePreset {
        let p = AppearancePreset(name: name.isEmpty ? "My preset" : name, config: config)
        presets.append(p); activePreset = p.id; save(); return p
    }
    func rename(_ id: String, to name: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        presets[i].name = name; save()
    }
    func delete(_ id: String) {
        presets.removeAll { $0.id == id }
        if activePreset == id { activePreset = nil }
        save()
    }
    @discardableResult func duplicate(_ id: String) -> AppearancePreset? {
        guard let src = allPresets.first(where: { $0.id == id }) else { return nil }
        let p = AppearancePreset(name: src.name + " copy", config: src.config)
        presets.append(p); save(); return p
    }
    @discardableResult func importPreset(_ data: Data) -> AppearancePreset? {
        guard var p = AppearancePreset.importPreset(data) else { return nil }
        p.id = UUID().uuidString
        presets.append(p); save(); return p
    }
    func resetAll() { config = AppearanceConfig(); activePreset = "near-black"; save() }
    /// Marks the live config as no longer matching a preset and stores it.
    func edited() { if let id = activePreset, allPresets.first(where: { $0.id == id })?.config != config { activePreset = nil }; save() }

    // MARK: Persistence

    /// Slider drags change the config many times a second; write the file once they settle.
    private var pendingSave: DispatchWorkItem?
    private func configChanged() {
        config.clamp(); refresh()
        guard persist else { return }
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
    func save() {
        guard persist else { return }
        var file = AppearanceFile(); file.config = config; file.presets = presets; file.activePreset = activePreset
        PersonalConfig.save(file, as: "appearance")
    }
    func reload() {
        guard persist else { return }
        var file = AppearanceFile()
        if let data = try? Data(contentsOf: PersonalConfig.url("appearance")) { file = AppearanceFile.decode(data) }
        config = file.config; presets = file.presets; activePreset = file.activePreset
        refresh()
    }
}
