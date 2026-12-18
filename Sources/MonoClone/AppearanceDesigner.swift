import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings > Appearance: presets, a live preview and every visual setting, each section resettable.
struct AppearanceDesigner: View {
    @Bindable var store = AppearanceStore.shared
    @State private var presetName = ""
    @State private var notice = ""

    private let fontFamilies = NSFontManager.shared.availableFontFamilies

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            AppearancePreviewCard()
            presetsCard
            section("Liquid glass", reset: { c, d in c.glassMode = d.glassMode; c.glassIntensity = d.glassIntensity; c.glassFrost = d.glassFrost }) {
                row("Style") { segments(AppearanceConfig.GlassMode.allCases, \.glassMode, ["regular": "Regular", "clear": "Clear", "off": "Off"]) }
                slider("Intensity", \.glassIntensity, 0...100, step: 1, unit: "%")
                slider("Frost", \.glassFrost, 0...100, step: 1, unit: "%")
            }
            section("Canvas and surfaces", reset: { c, d in
                c.scheme = d.scheme; c.canvasShade = d.canvasShade; c.sidebarOpacity = d.sidebarOpacity; c.panelOpacity = d.panelOpacity
                c.raisedOpacity = d.raisedOpacity; c.menuOpacity = d.menuOpacity; c.hoverOpacity = d.hoverOpacity
                c.selectedOpacity = d.selectedOpacity; c.lineOpacity = d.lineOpacity; c.textContrast = d.textContrast
            }) {
                row("Scheme") { segments(AppearanceConfig.Scheme.allCases, \.scheme, ["auto": "Auto", "dark": "Dark", "light": "Light"]) }
                slider("Window shade (translucency)", \.canvasShade, 0...1, step: 0.01, percent: true)
                slider("Sidebar", \.sidebarOpacity, 0...1, step: 0.01, percent: true)
                slider("Panel", \.panelOpacity, 0...0.3, step: 0.005, percent: true)
                slider("Raised", \.raisedOpacity, 0...0.3, step: 0.005, percent: true)
                slider("Menu", \.menuOpacity, 0...1, step: 0.01, percent: true)
                slider("Hover", \.hoverOpacity, 0...0.3, step: 0.005, percent: true)
                slider("Selected", \.selectedOpacity, 0...0.4, step: 0.005, percent: true)
                slider("Lines", \.lineOpacity, 0...0.5, step: 0.005, percent: true)
                slider("Text contrast", \.textContrast, 0...1, step: 0.01, percent: true)
            }
            section("Colours", reset: { c, d in c.accentHex = d.accentHex; c.sourceColors = d.sourceColors }) {
                row("Accent") { picker(Binding(get: { store.config.accentHex }, set: { store.config.accentHex = $0 }), fallback: T.accent) }
                ForEach(Self.colorKeys, id: \.key) { item in
                    row(item.title) {
                        HStack(spacing: 8) {
                            picker(Binding(get: { store.config.sourceColors[item.key] ?? "" }, set: { store.config.sourceColors[item.key] = $0 }),
                                   fallback: store.color(for: item.key) ?? Self.defaultColor(item.key))
                            if store.config.sourceColors[item.key] != nil {
                                Button("Default") { store.config.sourceColors[item.key] = nil }.buttonStyle(.plain).foregroundStyle(T.dim).font(.system(size: 11))
                            }
                        }
                    }
                }
            }
            section("Shape and density", reset: { c, d in c.cornerScale = d.cornerScale; c.density = d.density; c.sidebarWidth = d.sidebarWidth }) {
                slider("Corner radius", \.cornerScale, 0.3...2, step: 0.05, unit: "x")
                row("Density") { segments(AppearanceConfig.Density.allCases, \.density, ["compact": "Compact", "comfortable": "Comfortable", "spacious": "Spacious"]) }
                slider("Sidebar width", \.sidebarWidth, 180...420, step: 2, unit: " pt")
            }
            section("Fonts and chat", reset: { c, d in
                c.uiFont = d.uiFont; c.uiScale = d.uiScale; c.monoFont = d.monoFont; c.chatTextScale = d.chatTextScale; c.chatWidth = d.chatWidth
            }) {
                row("Interface font") { fontMenu(\.uiFont) }
                slider("Interface size", \.uiScale, 0.7...1.5, step: 0.05, unit: "x")
                row("Code font") { fontMenu(\.monoFont) }
                slider("Chat text size", \.chatTextScale, 0.7...1.6, step: 0.05, unit: "x")
                slider("Message width (0 = chat menu choice)", \.chatWidth, 0...1400, step: 20, unit: " pt")
            }
            section("Motion and marks", reset: { c, d in c.animationSpeed = d.animationSpeed; c.motion = d.motion; c.showMascot = d.showMascot; c.showBrandMarks = d.showBrandMarks }) {
                slider("Animation speed", \.animationSpeed, 0.25...3, step: 0.05, unit: "x")
                row("Reduce motion") { segments(AppearanceConfig.Motion.allCases, \.motion, ["system": "System", "reduce": "On", "full": "Off"]) }
                toggleRow("Show mascot", \.showMascot)
                toggleRow("Show provider logos", \.showBrandMarks)
            }
            HStack {
                Button("Reset all appearance settings") { store.resetAll() }.buttonStyle(.plain).foregroundStyle(T.del).font(.system(size: 12, weight: .medium))
                Spacer()
            }.padding(.leading, 6)
        }
        .onChange(of: store.config) { _, _ in store.edited() }
    }

    // MARK: Presets

    private var presetsCard: some View {
        block("Presets") {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(store.allPresets) { p in
                        Button { store.apply(p) } label: {
                            Text(p.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                .foregroundStyle(store.activePreset == p.id ? T.text : T.dim)
                                .frame(maxWidth: .infinity).frame(height: 28)
                                .background(Capsule().fill(store.activePreset == p.id ? T.selected : T.raised))
                        }.buttonStyle(.plain).accessibilityAddTraits(store.activePreset == p.id ? .isSelected : [])
                    }
                }
                HStack(spacing: 8) {
                    TextField("Preset name", text: $presetName).panelField().frame(maxWidth: 200)
                    Button("Save as new") { store.saveCurrent(as: presetName); presetName = "" }.buttonStyle(PanelButton())
                    Button("Rename") { if let id = userActive { store.rename(id, to: presetName); presetName = "" } }
                        .buttonStyle(PanelButton()).disabled(userActive == nil || presetName.isEmpty)
                    Button("Duplicate") { if let id = store.activePreset { store.duplicate(id) } }
                        .buttonStyle(PanelButton()).disabled(store.activePreset == nil)
                    Button("Delete") { if let id = userActive { store.delete(id) } }
                        .buttonStyle(PanelButton(danger: true)).disabled(userActive == nil)
                }
                HStack(spacing: 8) {
                    Button("Import preset...") { importPreset() }.buttonStyle(PanelButton())
                    Button("Export preset...") { exportPreset() }.buttonStyle(PanelButton())
                    if !notice.isEmpty { Text(notice).font(.system(size: 11)).foregroundStyle(T.dim) }
                }
            }.padding(16)
        }
    }

    private var userActive: String? { store.presets.first(where: { $0.id == store.activePreset })?.id }

    private func exportPreset() {
        let current = store.allPresets.first(where: { $0.id == store.activePreset }) ?? AppearancePreset(name: "My look", config: store.config)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = current.name + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var out = current; out.config = store.config
        notice = out.exportData().flatMap { try? $0.write(to: url, options: .atomic) } != nil ? "Exported." : "Could not write the file."
    }

    private func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        if let p = store.importPreset(data) { store.apply(p); notice = "Imported " + p.name + "." } else { notice = "Not a MonoClone preset." }
    }

    // MARK: Building blocks

    static let colorKeys: [(key: String, title: String)] = [
        ("claude", "Claude"), ("codex", "Codex"), ("ollama", "Local models"), ("openrouter", "Cloud models"),
        ("local", "Local (green)"), ("cloud", "Cloud (pink)"), ("offline", "Offline speed"), ("add", "Added"), ("del", "Removed"),
    ]
    static func defaultColor(_ key: String) -> Color {
        let p = AppearancePalette.make(AppearanceConfig(), dark: true)
        switch key {
        case "claude": return p.accent
        case "codex": return p.codex
        case "ollama", "local": return p.local
        case "openrouter", "cloud": return p.cloud
        case "offline": return p.offline
        case "add": return p.add
        case "del": return p.del
        default: return p.accent
        }
    }

    private func block<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(T.dim).padding(.leading, 6)
            content().frame(maxWidth: .infinity, alignment: .leading).glassCard(20)
        }
    }

    private func section<C: View>(_ title: String, reset: @escaping (inout AppearanceConfig, AppearanceConfig) -> Void, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(T.dim)
                Spacer()
                Button("Reset") { var c = store.config; reset(&c, AppearanceConfig.defaults); store.config = c }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.faint)
            }.padding(.horizontal, 6)
            VStack(alignment: .leading, spacing: 12) { content() }.padding(16).frame(maxWidth: .infinity, alignment: .leading).glassCard(20)
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13)).foregroundStyle(T.text)
            Spacer(minLength: 12)
            content()
        }
    }

    private func slider(_ title: String, _ key: WritableKeyPath<AppearanceConfig, Double>, _ range: ClosedRange<Double>, step: Double, unit: String = "", percent: Bool = false) -> some View {
        let value = store.config[keyPath: key]
        let label = percent ? "\(Int((value * 100).rounded()))%" : (step < 1 ? String(format: "%.2f", value) : "\(Int(value))") + unit
        return row(title) {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { store.config[keyPath: key] }, set: { store.config[keyPath: key] = $0 }), in: range, step: step)
                    .tint(T.accent).frame(width: 190).accessibilityLabel(title)
                Text(label).font(.system(size: 11, design: .rounded)).foregroundStyle(T.dim).frame(width: 52, alignment: .trailing)
            }
        }
    }

    private func toggleRow(_ title: String, _ key: WritableKeyPath<AppearanceConfig, Bool>) -> some View {
        row(title) { Toggle("", isOn: Binding(get: { store.config[keyPath: key] }, set: { store.config[keyPath: key] = $0 })).labelsHidden().toggleStyle(.switch).tint(T.toggle).controlSize(.small) }
    }

    private func segments<V: RawRepresentable & Hashable>(_ all: [V], _ key: WritableKeyPath<AppearanceConfig, V>, _ labels: [String: String]) -> some View where V.RawValue == String {
        HStack(spacing: 2) {
            ForEach(all, id: \.rawValue) { v in
                let on = store.config[keyPath: key] == v
                Button { store.config[keyPath: key] = v } label: {
                    Text(labels[v.rawValue] ?? v.rawValue).font(.system(size: 12, weight: .medium)).foregroundStyle(on ? T.text : T.dim)
                        .padding(.horizontal, 10).frame(height: 28).background(Capsule().fill(on ? T.selected : .clear)).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(2).background(Capsule().fill(T.raised))
    }

    private func picker(_ hex: Binding<String>, fallback: Color) -> some View {
        ColorPicker("", selection: Binding(get: { AppearanceColor.color(hex.wrappedValue) ?? fallback },
                                           set: { hex.wrappedValue = AppearanceColor.hex($0) }), supportsOpacity: false).labelsHidden()
    }

    private func fontMenu(_ key: WritableKeyPath<AppearanceConfig, String>) -> some View {
        Picker("", selection: Binding(get: { store.config[keyPath: key] }, set: { store.config[keyPath: key] = $0 })) {
            Text("System").tag("")
            ForEach(fontFamilies, id: \.self) { Text($0).tag($0) }
        }.labelsHidden().frame(width: 190)
    }
}

/// A small mock window drawn with the live settings.
struct AppearancePreviewCard: View {
    var store = AppearanceStore.shared
    var body: some View {
        let cfg = store.config
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Projects").font(T.font(11, .medium)).foregroundStyle(T.faint)
                ForEach(["Session one", "Session two"], id: \.self) { n in
                    Text(n).font(T.font(12)).foregroundStyle(T.text).padding(.horizontal, 8).frame(height: 26 * store.density)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: T.radius(7)).fill(n == "Session one" ? T.selected : T.hover))
                }
                Spacer()
            }.padding(10).frame(width: 130).background(T.sidebar)
            VStack(alignment: .leading, spacing: 10) {
                Text("Hello. This is how replies look.").font(.system(size: 14 * cfg.chatTextScale)).foregroundStyle(T.text)
                Text("let sample = 42").font(T.font(12, design: .monospaced)).foregroundStyle(T.dim).padding(8)
                    .background(RoundedRectangle(cornerRadius: T.radius(8)).fill(T.raised))
                    .overlay(RoundedRectangle(cornerRadius: T.radius(8)).stroke(T.line))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text("Message").font(T.font(12)).foregroundStyle(T.faint).padding(.horizontal, 12).frame(height: 30)
                        .frame(maxWidth: .infinity, alignment: .leading).appearanceGlass(in: Capsule())
                    Circle().fill(T.accent).frame(width: 26, height: 26)
                    if let m = Mascot.all.first { MascotView(mascot: m, color: T.accent, size: 14, always: false) }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 190)
        .background(T.bg)
        .clipShape(RoundedRectangle(cornerRadius: T.radius(20), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: T.radius(20), style: .continuous).stroke(T.line))
        .preferredColorScheme(store.colorScheme)
    }
}
