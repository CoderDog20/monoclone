import Foundation
import SwiftUI
import AppKit

/// Everything visual a user can change. Stored as the "appearance" personalization area.
/// Every field decodes with a default, so older or partial files (and imported presets) keep working.
struct AppearanceConfig: Codable, Equatable {
    enum GlassMode: String, Codable, CaseIterable { case regular, clear, off }
    enum Density: String, Codable, CaseIterable { case compact, comfortable, spacious
        var factor: Double { self == .compact ? 0.85 : self == .spacious ? 1.15 : 1 }
    }
    enum Scheme: String, Codable, CaseIterable { case auto, dark, light }
    enum DotStyle: String, Codable, CaseIterable { case off, staticDots = "static", interactive }
    enum Motion: String, Codable, CaseIterable { case system, reduce, full }

    // Glass
    var glassMode = GlassMode.regular
    /// 0 to 100. 100 is plain Liquid Glass; lower values lay a shade over it so panels read more solid.
    var glassIntensity = 100.0
    /// 0 to 100. A blur material laid under the glass for a frosted look.
    var glassFrost = 0.0
    // Canvas and surfaces
    var scheme = Scheme.dark
    var canvasShade = 0.82
    var sidebarOpacity = 1.0
    var panelOpacity = 0.04
    var raisedOpacity = 0.065
    var menuOpacity = 1.0
    var hoverOpacity = 0.045
    var selectedOpacity = 0.075
    var lineOpacity = 0.055
    /// 0 to 1. Pushes text toward full contrast.
    var textContrast = 0.0
    // Colours (hex "RRGGBB")
    var accentHex = "E87345"
    /// Overrides by source key ("claude", "codex", "ollama", "openrouter", or a provider id), plus
    /// the named colours "local", "cloud", "codex", "offline", "add", "del" and "toggle".
    var sourceColors: [String: String] = [:]
    // Shape, density, type
    var cornerScale = 1.0
    var density = Density.comfortable
    var uiFont = ""
    var uiScale = 1.0
    var chatTextScale = 1.0
    /// 0 keeps the narrow/wide choice from the chat menu; otherwise the message column width in points.
    var chatWidth = 0.0
    var monoFont = ""
    // Dot field
    var dotStyle = DotStyle.off
    var dotDensity = 0.5
    var dotColorHex = "FFFFFF"
    var dotTrailReach = 0.5
    var dotBurst = 0.5
    // Mascot, motion, layout
    var showMascot = true
    var showBrandMarks = true
    var animationSpeed = 1.0
    var motion = Motion.system
    var sidebarWidth = 240.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func v<V: Decodable>(_ key: Keys, _ fallback: V) -> V { (try? c.decodeIfPresent(V.self, forKey: key)) ?? fallback }
        let d = AppearanceConfig.defaults
        glassMode = v(.glassMode, d.glassMode); glassIntensity = v(.glassIntensity, d.glassIntensity); glassFrost = v(.glassFrost, d.glassFrost)
        scheme = v(.scheme, d.scheme); canvasShade = v(.canvasShade, d.canvasShade)
        sidebarOpacity = v(.sidebarOpacity, d.sidebarOpacity); panelOpacity = v(.panelOpacity, d.panelOpacity)
        raisedOpacity = v(.raisedOpacity, d.raisedOpacity); menuOpacity = v(.menuOpacity, d.menuOpacity)
        hoverOpacity = v(.hoverOpacity, d.hoverOpacity); selectedOpacity = v(.selectedOpacity, d.selectedOpacity)
        lineOpacity = v(.lineOpacity, d.lineOpacity); textContrast = v(.textContrast, d.textContrast)
        accentHex = v(.accentHex, d.accentHex); sourceColors = v(.sourceColors, d.sourceColors)
        cornerScale = v(.cornerScale, d.cornerScale); density = v(.density, d.density)
        uiFont = v(.uiFont, d.uiFont); uiScale = v(.uiScale, d.uiScale)
        chatTextScale = v(.chatTextScale, d.chatTextScale); chatWidth = v(.chatWidth, d.chatWidth); monoFont = v(.monoFont, d.monoFont)
        dotStyle = v(.dotStyle, d.dotStyle); dotDensity = v(.dotDensity, d.dotDensity); dotColorHex = v(.dotColorHex, d.dotColorHex)
        dotTrailReach = v(.dotTrailReach, d.dotTrailReach); dotBurst = v(.dotBurst, d.dotBurst)
        showMascot = v(.showMascot, d.showMascot); showBrandMarks = v(.showBrandMarks, d.showBrandMarks)
        animationSpeed = v(.animationSpeed, d.animationSpeed); motion = v(.motion, d.motion); sidebarWidth = v(.sidebarWidth, d.sidebarWidth)
        clamp()
    }

    enum Keys: String, CodingKey {
        case glassMode, glassIntensity, glassFrost, scheme, canvasShade, sidebarOpacity, panelOpacity, raisedOpacity, menuOpacity
        case hoverOpacity, selectedOpacity, lineOpacity, textContrast, accentHex, sourceColors, cornerScale, density, uiFont, uiScale
        case chatTextScale, chatWidth, monoFont, dotStyle, dotDensity, dotColorHex, dotTrailReach, dotBurst
        case showMascot, showBrandMarks, animationSpeed, motion, sidebarWidth
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(glassMode, forKey: .glassMode); try c.encode(glassIntensity, forKey: .glassIntensity); try c.encode(glassFrost, forKey: .glassFrost)
        try c.encode(scheme, forKey: .scheme); try c.encode(canvasShade, forKey: .canvasShade)
        try c.encode(sidebarOpacity, forKey: .sidebarOpacity); try c.encode(panelOpacity, forKey: .panelOpacity)
        try c.encode(raisedOpacity, forKey: .raisedOpacity); try c.encode(menuOpacity, forKey: .menuOpacity)
        try c.encode(hoverOpacity, forKey: .hoverOpacity); try c.encode(selectedOpacity, forKey: .selectedOpacity)
        try c.encode(lineOpacity, forKey: .lineOpacity); try c.encode(textContrast, forKey: .textContrast)
        try c.encode(accentHex, forKey: .accentHex); try c.encode(sourceColors, forKey: .sourceColors)
        try c.encode(cornerScale, forKey: .cornerScale); try c.encode(density, forKey: .density)
        try c.encode(uiFont, forKey: .uiFont); try c.encode(uiScale, forKey: .uiScale)
        try c.encode(chatTextScale, forKey: .chatTextScale); try c.encode(chatWidth, forKey: .chatWidth); try c.encode(monoFont, forKey: .monoFont)
        try c.encode(dotStyle, forKey: .dotStyle); try c.encode(dotDensity, forKey: .dotDensity); try c.encode(dotColorHex, forKey: .dotColorHex)
        try c.encode(dotTrailReach, forKey: .dotTrailReach); try c.encode(dotBurst, forKey: .dotBurst)
        try c.encode(showMascot, forKey: .showMascot); try c.encode(showBrandMarks, forKey: .showBrandMarks)
        try c.encode(animationSpeed, forKey: .animationSpeed); try c.encode(motion, forKey: .motion); try c.encode(sidebarWidth, forKey: .sidebarWidth)
    }

    /// Plain defaults; the `init()` values are the current look.
    static let defaults = AppearanceConfig()

    /// Keeps imported or hand-edited values inside ranges the UI can render.
    mutating func clamp() {
        func c(_ x: Double, _ lo: Double, _ hi: Double) -> Double { x.isFinite ? min(max(x, lo), hi) : lo }
        glassIntensity = c(glassIntensity, 0, 100); glassFrost = c(glassFrost, 0, 100)
        canvasShade = c(canvasShade, 0, 1)
        for kp in [\AppearanceConfig.sidebarOpacity, \.panelOpacity, \.raisedOpacity, \.menuOpacity, \.hoverOpacity, \.selectedOpacity, \.lineOpacity, \.textContrast, \.dotDensity, \.dotTrailReach, \.dotBurst] {
            self[keyPath: kp] = c(self[keyPath: kp], 0, 1)
        }
        cornerScale = c(cornerScale, 0.3, 2); uiScale = c(uiScale, 0.7, 1.5); chatTextScale = c(chatTextScale, 0.7, 1.6)
        chatWidth = chatWidth == 0 ? 0 : c(chatWidth, 420, 1400)
        animationSpeed = c(animationSpeed, 0.25, 3); sidebarWidth = c(sidebarWidth, 180, 420)
        if AppearanceColor.rgb(accentHex) == nil { accentHex = Self.defaults.accentHex }
        if AppearanceColor.rgb(dotColorHex) == nil { dotColorHex = Self.defaults.dotColorHex }
        sourceColors = sourceColors.filter { AppearanceColor.rgb($0.value) != nil }
    }
}

/// Hex helpers shared by the store, the palette and the pickers.
enum AppearanceColor {
    static func rgb(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let n = UInt32(s, radix: 16) else { return nil }
        return (Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255)
    }
    static func color(_ hex: String) -> Color? {
        guard let c = rgb(hex) else { return nil }
        return Color(red: c.r, green: c.g, blue: c.b)
    }
    static func hex(_ color: Color) -> String {
        let n = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func b(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", b(n.redComponent), b(n.greenComponent), b(n.blueComponent))
    }
}

/// A named look. Built-in presets cannot be edited or deleted; copies can.
struct AppearancePreset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var config: AppearanceConfig
    var builtIn = false

    private enum CodingKeys: String, CodingKey { case id, name, config }
    init(id: String = UUID().uuidString, name: String, config: AppearanceConfig, builtIn: Bool = false) {
        self.id = id; self.name = name; self.config = config; self.builtIn = builtIn
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? c.decode(String.self, forKey: .name)) ?? "Imported"
        config = (try? c.decode(AppearanceConfig.self, forKey: .config)) ?? AppearanceConfig()
    }

    static let builtIns: [AppearancePreset] = {
        func make(_ id: String, _ name: String, _ edit: (inout AppearanceConfig) -> Void) -> AppearancePreset {
            var c = AppearanceConfig(); edit(&c); c.clamp()
            return AppearancePreset(id: id, name: name, config: c, builtIn: true)
        }
        return [
            make("near-black", "Near-black") { _ in },
            make("clear-glass", "Clear glass") { c in
                c.glassMode = .clear; c.canvasShade = 0.35; c.panelOpacity = 0.06; c.raisedOpacity = 0.09; c.sidebarOpacity = 0.35; c.menuOpacity = 0.6
            },
            make("frosted", "Frosted") { c in
                c.glassIntensity = 70; c.glassFrost = 60; c.canvasShade = 0.55; c.sidebarOpacity = 0.6; c.menuOpacity = 0.75
            },
            make("solid-dark", "Solid dark") { c in
                c.glassMode = .off; c.canvasShade = 1; c.panelOpacity = 0.05; c.raisedOpacity = 0.08; c.lineOpacity = 0.08
            },
            make("light", "Light") { c in
                c.scheme = .light; c.canvasShade = 0.7; c.panelOpacity = 0.04; c.raisedOpacity = 0.07; c.hoverOpacity = 0.05; c.selectedOpacity = 0.09; c.lineOpacity = 0.12
            },
            make("high-contrast", "High contrast") { c in
                c.canvasShade = 1; c.glassMode = .off; c.textContrast = 1; c.lineOpacity = 0.3; c.panelOpacity = 0.08
                c.raisedOpacity = 0.14; c.hoverOpacity = 0.14; c.selectedOpacity = 0.22; c.accentHex = "FFB000"
            },
        ]
    }()

    // MARK: Import / export (one preset as .json)

    private struct Envelope: Codable { var monoclonePreset = 1; var name: String; var config: AppearanceConfig }

    func exportData() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(Envelope(name: name, config: config))
    }

    /// Reads a file made by `exportData`, or a bare appearance config. Returns nil for anything else.
    static func importPreset(_ data: Data) -> AppearancePreset? {
        let decoder = JSONDecoder()
        if let e = try? decoder.decode(Envelope.self, from: data) {
            var c = e.config; c.clamp()
            return AppearancePreset(name: e.name.isEmpty ? "Imported" : e.name, config: c)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["glassMode"] != nil || object["accentHex"] != nil || object["canvasShade"] != nil,
              var c = try? decoder.decode(AppearanceConfig.self, from: data) else { return nil }
        c.clamp()
        return AppearancePreset(name: "Imported", config: c)
    }
}

/// What the "appearance" file holds: the live config plus the user's saved presets.
struct AppearanceFile: Codable, Equatable {
    var config = AppearanceConfig()
    var presets: [AppearancePreset] = []
    var activePreset: String? = "near-black"

    init() {}
    /// Accepts the current shape, or an older bare `AppearanceConfig` file (migration).
    static func decode(_ data: Data) -> AppearanceFile {
        let decoder = JSONDecoder()
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["config"] != nil,
           let file = try? decoder.decode(AppearanceFile.self, from: data) { return file }
        var file = AppearanceFile()
        if let bare = try? decoder.decode(AppearanceConfig.self, from: data) { file.config = bare; file.activePreset = nil }
        return file
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        config = (try? c.decode(AppearanceConfig.self, forKey: .config)) ?? AppearanceConfig()
        presets = (try? c.decode([AppearancePreset].self, forKey: .presets)) ?? []
        activePreset = try? c.decodeIfPresent(String.self, forKey: .activePreset)
    }
    private enum CodingKeys: String, CodingKey { case config, presets, activePreset }
}
