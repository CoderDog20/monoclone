import Foundation
import Combine

/// Only editors and the blank-chat greeting subscribe to typing.
final class DraftBuffer: ObservableObject {
    @Published fileprivate(set) var values: [UUID: String] = [:]
    fileprivate var pending: Task<Void, Never>?
    fileprivate let writer = DispatchQueue(label: "MonoClone.drafts", qos: .utility)
    deinit { pending?.cancel() }
}

extension Store {
    var draftKey: UUID { selected ?? Store.homeDraftKey }
    var draftsURL: URL { stateURL.deletingLastPathComponent().appendingPathComponent("drafts.json") }

    func setDraft(_ text: String, for key: UUID) {
        let value = text.isEmpty ? nil : text
        guard drafts[key] != value else { return }
        draftBuffer.values[key] = value
        guard canSaveState else { return }
        draftBuffer.pending?.cancel()
        draftBuffer.pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.writeDrafts(flush: false)
        }
    }

    func saveDrafts() {
        draftBuffer.pending?.cancel()
        writeDrafts(flush: true)
    }

    private func writeDrafts(flush: Bool) {
        guard canSaveState else { return }
        let snapshot = drafts, url = draftsURL
        let excluded = Set(sessions.lazy.filter { $0.incognito == true }.map(\.id))
        let write: @Sendable () -> Void = { [weak self] in
            do {
                var table = [String: String]()
                for (id, value) in snapshot where !excluded.contains(id) { table[id.uuidString] = value }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(table).write(to: url, options: .atomic)
            } catch {
                DispatchQueue.main.async { [weak self] in self?.connectionStatus = "Could not save drafts: " + error.localizedDescription }
            }
        }
        if flush { draftBuffer.writer.sync(execute: write) }
        else { draftBuffer.writer.async(execute: write) }
    }

    func loadDrafts() {
        guard canSaveState, FileManager.default.fileExists(atPath: draftsURL.path) else { return }
        do {
            let table = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: draftsURL))
            let live = Set(sessions.filter { $0.incognito != true }.map(\.id)).union([Store.homeDraftKey])
            var loaded: [UUID: String] = [:]
            for (k, v) in table { if let id = UUID(uuidString: k), live.contains(id), !v.isEmpty { loaded[id] = v } }
            draftBuffer.values = loaded
        } catch { connectionStatus = "Could not load drafts: " + error.localizedDescription }
    }
}
