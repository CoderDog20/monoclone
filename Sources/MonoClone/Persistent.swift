import Foundation

/// Persistent mode: after each finished reply the app sends a follow-up turn until the user says finish or done.
enum Persistent {
    static let prompt = "Keep going on the original request. Check your work, continue with the next unfinished step, and only if nothing remains, reply with just \"I'm done\" so persistent mode stops. Do not stop to ask for permission unless a decision is truly needed."
    static let cap = 50
    static let delay: Duration = .seconds(2)

    enum Decision: Equatable { case proceed, wait, turnOff, capReached }

    /// Pure rule for what to do when a reply ends.
    static func shouldContinue(enabled: Bool, status: Int32, incognito: Bool, side: Bool,
                               queuedCount: Int, askPending: Bool, autoTurns: Int, cap: Int = Persistent.cap) -> Decision {
        guard enabled else { return .wait }
        if incognito || side || status == 130 { return .turnOff }
        guard status == 0 else { return .wait }
        if queuedCount > 0 || askPending { return .wait }
        return autoTurns >= cap ? .capReached : .proceed
    }

    /// True when a reply says nothing is left to do, so another automatic turn would only repeat it.
    static func isIdleReply(_ text: String) -> Bool {
        text.range(of: #"(?m)idle and waiting|nothing (else )?(remains|is left|left to do)|^\W*i['’]m done\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// True when the text is the plain word that ends persistent mode.
    static func isFinish(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.range(of: #"^\W*(/?finish(ed)?|((i['’]?m|i am|im|we['’]?re)\s+)?(all\s+)?done|that['’]?s all|stop|enough)(\s*(thanks|thank you|now|for now|here))?\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    nonisolated(unsafe) static var autoTurns: [UUID: Int] = [:]
    nonisolated(unsafe) static var pending: [UUID: Task<Void, Never>] = [:]
}

extension Store {
    var persistentOn: Bool { selected.map { persistentOn($0) } ?? false }

    func persistentOn(_ id: UUID) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }) else { return false }
        return persistentOn(session)
    }

    private func persistentOn(_ session: Session) -> Bool {
        // A lead is on unless the user switched it off; an ordinary chat is off unless switched on.
        isLeadChat(session) ? session.persistent != false : session.persistent == true
    }

    func togglePersistent() {
        guard let id = selected else { return }
        if persistentOn(id) { finishPersistent(id) } else {
            Persistent.autoTurns[id] = 0
            mutate(id) { $0.persistent = true }
            persist()
        }
    }

    /// Cancels the pending auto turn and restarts the count, leaving the setting as it is.
    private func pausePersistent(_ id: UUID) {
        Persistent.pending[id]?.cancel(); Persistent.pending[id] = nil
        Persistent.autoTurns[id] = nil
    }

    func finishPersistent() { if let id = selected { finishPersistent(id) } }

    func finishPersistent(_ id: UUID) {
        Persistent.pending[id]?.cancel(); Persistent.pending[id] = nil
        Persistent.autoTurns[id] = nil
        guard let session = sessions.first(where: { $0.id == id }), persistentOn(session) else { return }
        // A lead stores an explicit off; an ordinary chat just clears the flag.
        mutate(id) { $0.persistent = isLeadChat(session) ? false : nil }
        persist()
    }

    /// Called when a reply ends (after queued messages were handled). Never runs at launch.
    func persistentContinue(_ id: UUID, status: Int32) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        let decision = Persistent.shouldContinue(
            enabled: persistentOn(session), status: status,
            incognito: session.incognito == true, side: session.side == true,
            queuedCount: queued[id]?.count ?? 0, askPending: askFor(id) != nil || session.working || routing.contains(id) || workerTasks[id] != nil,
            autoTurns: Persistent.autoTurns[id] ?? 0)
        if decision == .proceed, let last = session.messages.last, last.role == .agent, Persistent.isIdleReply(last.text) {
            // The agent said it is done: stop nagging until the user writes again.
            pausePersistent(id); return
        }
        switch decision {
        case .wait: return
        case .turnOff:
            // Stop (130) pauses a lead without switching its setting off.
            if isLeadChat(session) { pausePersistent(id) } else { finishPersistent(id) }
        case .capReached:
            let lead = isLeadChat(session)
            if lead { pausePersistent(id) } else { finishPersistent(id) }
            let action = lead ? "paused" : "turned off"
            mutate(id) { $0.messages.append(Message(role: .agent, text: "Persistent mode \(action) after \(Persistent.cap) automatic turns.")) }
            persist()
        case .proceed:
            Persistent.pending[id]?.cancel()
            Persistent.pending[id] = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Persistent.delay)
                guard !Task.isCancelled, let self else { return }
                Persistent.pending[id] = nil
                // The user, a queued message or a question takes priority.
                guard let s = self.sessions.first(where: { $0.id == id }), self.persistentOn(s), !s.working, self.workerTasks[id] == nil,
                      !self.routing.contains(id), (self.queued[id] ?? []).isEmpty, self.askFor(id) == nil else { return }
                Persistent.autoTurns[id, default: 0] += 1
                self.send(Persistent.prompt, attachments: [], to: id)
            }
        }
    }
}
