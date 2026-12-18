import SwiftUI

/// A question a model wants answered before it goes on.
struct AskQuestion: Codable, Equatable {
    var question: String
    var options: [String]
    /// Skipped on some device: the box no longer offers it. The reply still shows the question.
    var closed: Bool?

    /// How it travels to the server and the other devices.
    var wire: [String: Any] {
        var d: [String: Any] = ["question": question, "options": options]
        if closed == true { d["closed"] = true }
        return d
    }
    init(question: String, options: [String], closed: Bool? = nil) { self.question = question; self.options = options; self.closed = closed }
    init?(wire: Any?) {
        guard let d = wire as? [String: Any], let q = d["question"] as? String, !q.isEmpty else { return nil }
        self.init(question: q, options: (d["options"] as? [String]) ?? [], closed: (d["closed"] as? Bool) == true ? true : nil)
    }
}

/// One popup waiting for an answer. `onAnswer` gets nil when it is skipped or closed.
struct AskRequest: Identifiable {
    var id = UUID()
    var sessionID: UUID?
    var title: String
    var question: String
    var options: [String]
    var onAnswer: (String?) -> Void
}

/// Questions from models, for every kind of model (Claude, Codex, local, cloud, and agents they start).
///
/// The Claude CLI offers no question tool in print mode (it is missing from the tool list even with
/// `--tools`), and Codex exec has none either. So the app asks the model to end its reply with an
/// `<ask>{...}</ask>` block, shows that as a popup, and sends the chosen answer back as the next message.
enum AskUser {
    static let instruction = """
    If you need the user to decide something before you can continue, end your reply with exactly one block like \
    <ask>{"question":"Which color?","options":["Red","Blue"]}</ask> and stop there. The app shows it as a popup and sends the choice back \
    as the next message. For yes or no use options ["Yes","No"]. Give 2 to 4 short options. Ask only when you truly need the answer. \
    If a sub-agent you started has a question for the user, ask it this way yourself.
    """

    private static let open = "<ask>", close = "</ask>"

    /// The text without question blocks, including one still being written.
    static func strip(_ text: String) -> String {
        guard text.contains("<") else { return text }
        var out = text
        while let start = out.range(of: open), let end = out.range(of: close, range: start.upperBound..<out.endIndex) {
            out.removeSubrange(start.lowerBound..<end.upperBound)
        }
        if let start = out.range(of: open) { out.removeSubrange(start.lowerBound..<out.endIndex) }
        // A tag still arriving ("<a", "<as"): hold it back so it does not flash on screen.
        for length in stride(from: open.count - 1, through: 1, by: -1) where out.hasSuffix(String(open.prefix(length))) {
            out.removeLast(length); break
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The last complete question block, and the text without any.
    static func extract(_ text: String) -> (clean: String, ask: AskQuestion?) {
        var found: String?
        var cursor = text.startIndex
        while let start = text.range(of: open, range: cursor..<text.endIndex), let end = text.range(of: close, range: start.upperBound..<text.endIndex) {
            found = String(text[start.upperBound..<end.lowerBound]); cursor = end.upperBound
        }
        guard let body = found?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return (text, nil) }
        return (strip(text), parse(body))
    }

    static func parse(_ body: String) -> AskQuestion? {
        var json = body
        // Models sometimes wrap the JSON in a code fence.
        if json.hasPrefix("```") { json = json.split(separator: "\n").dropFirst().filter { !$0.hasPrefix("```") }.joined(separator: "\n") }
        if let data = json.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let question = (object["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty {
            let raw = (object["options"] as? [Any]) ?? (object["choices"] as? [Any]) ?? []
            let options = raw.compactMap { ($0 as? String) ?? ($0 as? [String: Any])?["label"] as? String }
                .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }.filter { !$0.isEmpty }
            return AskQuestion(question: question, options: Array(options.prefix(6)))
        }
        // Not JSON: the whole block is the question, answered in free text.
        let plain = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : AskQuestion(question: plain, options: [])
    }
}

/// Which waiting question a chat's box shows: its own first, otherwise (so none is ever lost) the first one
/// whose chat is not on screen, or that belongs to no chat.
enum AskDockPick {
    static func pick(_ asks: [AskRequest], for chat: UUID?, visible: Set<UUID>) -> AskRequest? {
        asks.first { $0.sessionID == chat && chat != nil }
            ?? asks.first { $0.sessionID == nil || !visible.contains($0.sessionID!) }
    }
}

/// A question that grows out of the top of the chat box (like Claude's): the question, one row per option,
/// and a line for another answer. Everything is drawn with the app's own controls.
struct AskDock: View {
    @EnvironmentObject var store: Store
    let request: AskRequest
    @State private var other = ""
    @State private var hovered: Int?
    @FocusState private var otherFocused: Bool
    /// About 40% of the window height, in lines of 13pt text.
    private var maxLines: Int {
        let h = NSApp.keyWindow?.contentLayoutRect.height ?? NSApp.windows.first?.contentLayoutRect.height ?? 800
        return max(3, Int(h * 0.4 / 17))
    }
    private var typed: String { other.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(request.question).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 4)
                Button { store.answerAsk(request.id, nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(T.dim).frame(width: 28, height: 28).hoverRow()
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Skip this question").accessibilityLabel("Skip question")
            }
            if request.title != "" {
                Text(request.title).font(.system(size: 10.5)).foregroundStyle(T.faint)
            }
            VStack(spacing: 2) {
                ForEach(Array(request.options.enumerated()), id: \.offset) { index, option in
                    Button { store.answerAsk(request.id, option) } label: {
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.system(size: 11, weight: .medium)).foregroundStyle(T.dim).frame(width: 20, height: 20)
                                .background(RoundedRectangle(cornerRadius: 5).fill(T.raised))
                            Text(option).font(.system(size: 13)).foregroundStyle(T.text).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6).frame(minHeight: 32)
                        .background(RoundedRectangle(cornerRadius: 8).fill(hovered == index ? Color.white.opacity(0.08) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
                    .accessibilityIdentifier("ask.option.\(index)")
                }
                HStack(spacing: 10) {
                    Image(systemName: "pencil").font(.system(size: 10)).foregroundStyle(T.dim).frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(T.raised))
                    TextField(request.options.isEmpty ? "Your answer" : "Something else", text: $other, axis: .vertical)
                        .lineLimit(1...maxLines)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(T.text).focused($otherFocused).onSubmit(sendOther)
                        .onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in
                            guard press.modifiers.contains(.shift), let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return .ignored }
                            editor.insertNewlineIgnoringFieldEditor(nil); return .handled
                        }
                        .accessibilityIdentifier("ask.other")
                    if !typed.isEmpty {
                        Button(action: sendOther) {
                            Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(white: 0.12))
                                .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.8)))
                        }.buttonStyle(.plain).accessibilityLabel("Send answer")
                    }
                }
                .padding(.horizontal, 6).frame(minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(otherFocused ? T.raised.opacity(0.6) : .clear))
                .contentShape(Rectangle()).onTapGesture { otherFocused = true }
            }
        }
        // Its own raised card, on a layer above the chat, not loose text on the background.
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(T.menu))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .padding(.horizontal, 2).padding(.bottom, 4)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func sendOther() { if !typed.isEmpty { store.answerAsk(request.id, typed) } }
}

/// The answer to a /btw question, shown above the chat box and thrown away when closed.
struct BtwCard: View {
    @EnvironmentObject var store: Store
    let question: String
    let side: UUID
    private var session: Session? { store.sessions.first { $0.id == side } }
    private var answer: String { session?.messages.last(where: { $0.role == .agent })?.text ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text("btw").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(T.accent)
                    .padding(.horizontal, 6).frame(height: 18).background(RoundedRectangle(cornerRadius: 5).fill(T.accent.opacity(0.14)))
                Text(question).font(.system(size: 12.5, weight: .medium)).foregroundStyle(T.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 4)
                Button { store.endBtw() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(T.dim).frame(width: 28, height: 28).hoverRow()
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close this side answer").accessibilityLabel("Close side answer")
            }
            if answer.isEmpty {
                HStack(spacing: 6) { ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10); Text("Answering…").font(.system(size: 12)).foregroundStyle(T.dim) }
            } else {
                ScrollView { Markdown(text: answer).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220)
            }
            Text("Not added to the chat. Closing this deletes it.").font(.system(size: 10.5)).foregroundStyle(T.faint)
        }
        .padding(.horizontal, 4).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line.opacity(0.7)).frame(height: 1) }
    }
}
