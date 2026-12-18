import SwiftUI

/// Subagents a CLI started on its own (Claude Code's Agent/Task tool). They come in as tool calls, so they
/// are read back from each chat's replies and listed on the Agents tab beside MonoClone's own workers.
enum CLISubagents {
    static let toolNames: Set<String> = ["Agent", "Task", "Codex subagent"]

    static func isSubagent(_ activity: AgentActivity) -> Bool { toolNames.contains(activity.title) }

    /// Subagent calls in a chat, oldest first.
    static func calls(in session: Session) -> [AgentActivity] {
        session.messages.flatMap { $0.activities ?? [] }.filter(isSubagent)
    }

    /// The description is the first line; a finished agent's report follows "Report: ".
    static func parts(_ activity: AgentActivity) -> (title: String, report: String) {
        let pieces = activity.detail.components(separatedBy: "\n\nReport: ")
        let title = pieces[0].trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? "Subagent" : title, pieces.dropFirst().joined(separator: "\n\nReport: "))
    }
}

extension Store {
    /// Chats with CLI subagents, the selected chat first, newest activity next.
    var subagentChats: [Session] {
        sessions.filter { ($0.id == selected || $0.working) && !CLISubagents.calls(in: $0).isEmpty }
            .sorted { a, b in a.id == selected ? b.id != selected : (b.id == selected ? false : a.touched > b.touched) }
    }

    /// CLI subagents still running. A chat that is no longer working cannot have live subagents.
    var runningSubagentCount: Int {
        sessions.filter(\.working).reduce(0) { $0 + CLISubagents.calls(in: $1).filter { $0.status == "running" }.count }
    }
}

/// One chat's CLI subagents on the Agents tab.
struct SubagentSection: View {
    @EnvironmentObject var store: Store
    let session: Session
    @State private var open: Set<String> = []
    @State private var showFinished = false

    private var live: [AgentActivity] { CLISubagents.calls(in: session).filter { state($0).label == "working" } }
    private var finished: [AgentActivity] { CLISubagents.calls(in: session).filter { state($0).label != "working" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.title).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1)
                Spacer()
                if session.working, CLISubagents.calls(in: session).contains(where: { $0.status == "running" }) {
                    Button { store.stop(session.id) } label: { Text("Stop").frame(minHeight: 28) }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.dim)
                        .help("Stops the chat's agent and the subagents it started")
                }
            }
            ForEach(live) { call in card(call) }
            if !finished.isEmpty {
                Button { showFinished.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(showFinished ? 90 : 0))
                        Text(showFinished ? "Hide finished" : "\(finished.count) finished")
                    }.font(.system(size: 11)).foregroundStyle(T.dim).frame(minHeight: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if showFinished { ForEach(finished) { call in card(call) } }
            }
        }
    }

    private func state(_ call: AgentActivity) -> (label: String, color: Color) {
        // A call left "running" in a chat that has stopped did not report back.
        if call.status == "running" && !session.working { return ("stopped", T.faint) }
        switch call.status {
        case "running": return ("working", T.accent)
        case "failed": return ("failed", T.del)
        case "interrupted": return ("stopped", T.faint)
        default: return ("done", T.add)
        }
    }

    private func card(_ call: AgentActivity) -> some View {
        let isOpen = open.contains(call.id)
        let (title, report) = CLISubagents.parts(call)
        let status = state(call)
        let live = status.label == "working"
        return VStack(alignment: .leading, spacing: 6) {
            Button { if isOpen { open.remove(call.id) } else { open.insert(call.id) } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Group {
                        if live { PulsingDot(color: T.accent) } else { Circle().fill(status.color).frame(width: 7, height: 7) }
                    }.frame(width: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(T.text).lineLimit(isOpen ? nil : 1)
                        Text(call.title == "Codex subagent" ? call.title : "Claude Code subagent").font(.system(size: 10.5)).foregroundStyle(T.faint)
                    }
                    Spacer(minLength: 6)
                    Text(status.label).font(.system(size: 11, weight: .medium)).foregroundStyle(status.color)
                    if !report.isEmpty {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(T.faint)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(report.isEmpty)
            if !report.isEmpty {
                if isOpen {
                    Text("Report").font(.system(size: 10.5, weight: .medium)).foregroundStyle(T.dim)
                    ScrollView { Text(report).font(.system(size: 11.5)).foregroundStyle(T.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 220)
                } else {
                    Text(report).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(2)
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassWell(GlassKit.innerRadius)
        .overlay(RoundedRectangle(cornerRadius: GlassKit.innerRadius, style: .continuous).stroke(live ? T.accent.opacity(0.4) : .clear, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: isOpen)
    }
}
