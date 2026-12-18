import Foundation

/// Collects a streaming local reply and hands it to the screen a few times a second.
/// Drawing every token took longer than the tokens took to arrive, so they queued up and the reply crawled.
@MainActor final class LiveText {
    private let apply: (_ text: String, _ thinking: String) -> Void
    private var text = "", thinking = "", length = 0
    private var waiting: Task<Void, Never>?
    private let floor: TimeInterval
    /// `floor` is the shortest wait between redraws (0.1 for local models, about 16 redraws a second for cloud replies).
    init(floor: TimeInterval = 0.1, _ apply: @escaping (String, String) -> Void) { self.floor = floor; self.apply = apply }

    /// Redrawing a long reply costs more, so it happens less often.
    nonisolated static func pause(forLength length: Int, floor: TimeInterval = 0.1) -> TimeInterval { min(0.5, max(floor, Double(length) / 40_000)) }

    func add(_ piece: String) { text += piece; length += piece.count; schedule() }
    func add(thinking piece: String) { thinking += piece; schedule() }
    /// Call before anything that must come after the text so far: tool rows, questions, the end.
    func flush() {
        waiting?.cancel(); waiting = nil
        guard !text.isEmpty || !thinking.isEmpty else { return }
        let (a, b) = (text, thinking); text = ""; thinking = ""
        apply(a, b)
    }
    private func schedule() {
        guard waiting == nil else { return }
        let pause = Self.pause(forLength: length, floor: floor)
        waiting = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            if !Task.isCancelled { self?.flush() }
        }
    }
}
