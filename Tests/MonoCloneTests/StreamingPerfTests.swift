import XCTest
import Combine
@testable import MonoClone

@MainActor
final class StreamingPerfTests: XCTestCase {
    private func chat() -> (Store, UUID) {
        let store = Store(load: false)
        var s = Session(title: "Big", project: "x", folder: "/tmp", model: .fallback)
        for i in 0..<500 { s.messages.append(Message(role: i % 2 == 0 ? .user : .agent, text: String(repeating: "word ", count: 40), done: true)) }
        s.messages.append(Message(role: .agent, text: "", done: false))
        store.sessions = [s]
        return (store, s.id)
    }

    /// 2000 tokens straight into the store redraw 2000 times; batched they redraw only when flushed.
    func testBatchingCutsRedraws() {
        let (store, id) = chat()
        var redraws = 0
        let bag = store.objectWillChange.sink { redraws += 1 }
        let start = Date()
        for _ in 0..<2000 { store.mutate(id) { $0.messages[$0.messages.count - 1].text += "tok " } }
        let direct = Date().timeIntervalSince(start)
        let directRedraws = redraws
        redraws = 0
        let live = LiveText(floor: 0.06) { text, _ in store.mutate(id) { $0.messages[$0.messages.count - 1].text += text } }
        let t2 = Date()
        for _ in 0..<2000 { live.add("tok ") }
        live.flush()
        let batched = Date().timeIntervalSince(t2)
        print("PERF direct: \(directRedraws) redraws, \(direct)s; batched: \(redraws) redraws, \(batched)s")
        XCTAssertEqual(directRedraws, 2000)
        XCTAssertLessThanOrEqual(redraws, 2)
        XCTAssertEqual(store.sessions[0].messages.last?.text, String(repeating: "tok ", count: 4000))
        bag.cancel()
    }

    func testPauseFloor() {
        XCTAssertEqual(LiveText.pause(forLength: 0, floor: 0.06), 0.06, accuracy: 0.0001)
        XCTAssertEqual(LiveText.pause(forLength: 0), 0.1, accuracy: 0.0001)
    }
}
