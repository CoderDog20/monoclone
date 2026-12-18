import XCTest
import SwiftUI
import AppKit
@testable import MonoClone

final class AppearanceTests: XCTestCase {
    private func rgb(_ c: Color) -> [Double] {
        let n = NSColor(c).usingColorSpace(.sRGB)!
        return [n.redComponent, n.greenComponent, n.blueComponent, n.alphaComponent].map { Double($0) }
    }
    private func assertSame(_ a: Color, _ b: Color, _ msg: String = "", file: StaticString = #filePath, line: UInt = #line) {
        for (x, y) in zip(rgb(a), rgb(b)) { XCTAssertEqual(x, y, accuracy: 0.005, msg, file: file, line: line) }
    }

    func testConfigRoundTrip() throws {
        var c = AppearanceConfig()
        c.glassMode = .clear; c.accentHex = "112233"; c.sourceColors["claude"] = "FF0000"; c.density = .compact
        let back = try JSONDecoder().decode(AppearanceConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(c, back)
    }

    func testPartialAndInvalidFilesFallBackToDefaults() throws {
        let c = try JSONDecoder().decode(AppearanceConfig.self, from: Data(#"{"glassMode":"off","canvasShade":9,"accentHex":"zzz","density":"bogus"}"#.utf8))
        XCTAssertEqual(c.glassMode, .off)
        XCTAssertEqual(c.canvasShade, 1)
        XCTAssertEqual(c.accentHex, AppearanceConfig.defaults.accentHex)
        XCTAssertEqual(c.density, .comfortable)
    }

    func testBareConfigMigratesIntoFile() {
        let file = AppearanceFile.decode(Data(#"{"canvasShade":0.3}"#.utf8))
        XCTAssertEqual(file.config.canvasShade, 0.3)
        XCTAssertTrue(file.presets.isEmpty)
        let wrapped = AppearanceFile.decode(try! JSONEncoder().encode(file))
        XCTAssertEqual(wrapped.config.canvasShade, 0.3)
    }

    func testPresetExportImport() throws {
        var c = AppearanceConfig(); c.cornerScale = 1.5
        let p = AppearancePreset(name: "Mine", config: c)
        let back = try XCTUnwrap(AppearancePreset.importPreset(try XCTUnwrap(p.exportData())))
        XCTAssertEqual(back.name, "Mine"); XCTAssertEqual(back.config, c)
        XCTAssertNil(AppearancePreset.importPreset(Data("[1,2]".utf8)))
        XCTAssertNil(AppearancePreset.importPreset(Data(#"{"hello":1}"#.utf8)))
    }

    func testBuiltInPresets() {
        XCTAssertGreaterThanOrEqual(AppearancePreset.builtIns.count, 6)
        XCTAssertEqual(AppearancePreset.builtIns.first?.config, AppearanceConfig.defaults)
        XCTAssertEqual(Set(AppearancePreset.builtIns.map(\.id)).count, AppearancePreset.builtIns.count)
    }

    func testStorePresetLifecycle() throws {
        let s = AppearanceStore(persist: false)
        let saved = s.saveCurrent(as: "A")
        s.rename(saved.id, to: "B")
        XCTAssertEqual(s.presets.first?.name, "B")
        let copy = try XCTUnwrap(s.duplicate(saved.id))
        XCTAssertEqual(s.presets.count, 2)
        s.delete(copy.id)
        XCTAssertEqual(s.presets.count, 1)
        let imported = try XCTUnwrap(s.importPreset(try XCTUnwrap(saved.exportData())))
        XCTAssertNotEqual(imported.id, saved.id)
        s.config.glassMode = .off
        s.resetAll()
        XCTAssertEqual(s.config, AppearanceConfig.defaults)
    }

    func testDefaultsEqualPreviousConstants() {
        let p = AppearancePalette.make(AppearanceConfig(), dark: true)
        assertSame(p.bg, Color(white: 0.055)); assertSame(p.canvasShade, Color.black.opacity(0.82))
        assertSame(p.sidebar, Color(white: 0.075)); assertSame(p.panel, Color(white: 1, opacity: 0.04))
        assertSame(p.raised, Color(white: 1, opacity: 0.065)); assertSame(p.menu, Color(white: 0.13))
        assertSame(p.hover, Color(white: 1, opacity: 0.045)); assertSame(p.selected, Color(white: 1, opacity: 0.075))
        assertSame(p.line, Color(white: 1, opacity: 0.055)); assertSame(p.text, Color(white: 0.88))
        assertSame(p.dim, Color(white: 0.66)); assertSame(p.faint, Color(white: 0.56))
        assertSame(p.accent, Color(red: 0.91, green: 0.45, blue: 0.27))
        assertSame(p.local, Color(red: 0.32, green: 0.78, blue: 0.62)); assertSame(p.cloud, Color(red: 0.96, green: 0.36, blue: 0.64))
        assertSame(p.codex, Color(red: 0.45, green: 0.42, blue: 1.0)); assertSame(p.offline, Color(red: 0.25, green: 0.68, blue: 1.0))
        XCTAssertEqual(AppearanceConfig().sidebarWidth, 240)
    }

    func testThemeReadsStore() {
        let store = AppearanceStore.shared
        let saved = store.config
        defer { store.config = saved }
        store.config.accentHex = "00FF00"; store.config.sidebarWidth = 300; store.config.sourceColors["local"] = "0000FF"
        assertSame(T.accent, Color(red: 0, green: 1, blue: 0))
        assertSame(T.local, Color(red: 0, green: 0, blue: 1))
        XCTAssertEqual(T.sidebarW, 300)
        XCTAssertNotNil(store.color(for: "local")); XCTAssertNil(store.color(for: "claude"))
        store.config.cornerScale = 2
        XCTAssertEqual(T.radius(10), 20)
    }

    func testLightSchemeAndMotion() {
        var c = AppearanceConfig(); c.scheme = .light
        let p = AppearancePalette.make(c, dark: false)
        XCTAssertLessThan(rgb(p.text)[0], 0.2)
        let s = AppearanceStore(persist: false)
        s.config.motion = .reduce; XCTAssertEqual(s.duration(0.3), 0)
        s.config.motion = .full; s.config.animationSpeed = 2; XCTAssertEqual(s.duration(0.4), 0.2, accuracy: 0.001)
    }

}
