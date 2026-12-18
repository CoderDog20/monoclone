import AppKit
import SwiftUI
import XCTest
@testable import MonoClone

final class WindowResizeTests: XCTestCase {
    @MainActor func testLiveResizeKeepsTranscriptLayoutUntilDragEnds() throws {
        _ = NSApplication.shared
        let store = Store(load: false)
        let model = ModelOption.fallback
        var session = Session(title: "Resize fixture", project: "test", folder: "/tmp", model: model)
        for i in 0..<24 {
            session.messages.append(Message(role: .user, text: "Question \(i)"))
            let text = "## Example \(i)\n\n" + String(repeating: "A paragraph of text with **bold** and `code`. ", count: 18)
            session.messages.append(Message(role: .agent, text: text + "\n\n```swift\nlet count = 0\n```"))
        }
        store.sessions = [session]
        store.selected = session.id
        let frame = NSRect(x: 0, y: 0, width: 1050, height: 720)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: RootView().environmentObject(store).preferredColorScheme(.dark))
        host.frame = frame
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        let background = try XCTUnwrap(find(WindowGlass.GlassView.self, in: host))
        let reply = try XCTUnwrap(find(ReplyTextView.self, in: host))
        let originalWidth = reply.frame.width
        background.viewWillStartLiveResize()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        var publishes = 0
        let subscription = store.objectWillChange.sink { publishes += 1 }
        let screenshot = ProcessInfo.processInfo.environment["MC_RESIZE_SCREENSHOT"]
        var layoutSamples: [Double] = [], renderSamples: [Double] = []
        for pass in 0..<(screenshot == nil ? 1 : 3) {
            for i in 0..<24 {
                let step = pass.isMultiple(of: 2) ? i : 23 - i
                let start = ProcessInfo.processInfo.systemUptime
                window.setContentSize(NSSize(width: 720 + step * 14, height: 690))
                RunLoop.main.run(until: Date().addingTimeInterval(0.0001))
                host.layoutSubtreeIfNeeded()
                layoutSamples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertEqual(reply.frame.width, originalWidth, accuracy: 0.5)
                if screenshot != nil {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    renderSamples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                }
            }
        }
        XCTAssertEqual(publishes, 0, "Resize shouldn't broadcast unrelated workspace changes")
        window.setContentSize(NSSize(width: 760, height: 690))
        background.viewDidEndLiveResize()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThan(reply.frame.width, originalWidth)
        withExtendedLifetime(subscription) {}
        if let path = screenshot,
           let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            let layout = layoutSamples.sorted()
            let rendered = renderSamples.sorted()
            print("RESIZE BENCH layout median \(layout[layout.count / 2]) total median \(rendered[rendered.count / 2]) p95 \(rendered[Int(Double(rendered.count - 1) * 0.95)])")
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        window.close()
    }
}
