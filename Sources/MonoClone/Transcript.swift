import SwiftUI

/// Keep only the latest revision of each reply in the mounted transcript.
final class ReplyCache {
    struct Entry {
        let source: String
        let calls: [AgentActivity]
        let visible: String
        let parts: [ReplyPart]
    }
    private var entries: [UUID: Entry] = [:]

    func parse(_ message: Message) -> Entry {
        let calls = message.activities ?? []
        let old = entries[message.id]
        // Sync can replace a reply with one of equal length. Tool status can change independently.
        let visible: String
        if let old, old.source.utf8.count == message.text.utf8.count, old.source == message.text {
            if old.calls == calls { return old }
            visible = old.visible
        } else {
            visible = Orchestrator.strip(AskUser.strip(message.text))
        }
        let entry = Entry(source: message.text, calls: calls, visible: visible, parts: ReplyPart.split(visible, calls))
        entries[message.id] = entry
        return entry
    }
}

struct Transcript: View {
    @State private var cache = ReplyCache()
    private var target: UUID? { store.selected == session.id ? store.searchTarget : nil }
    @EnvironmentObject var store: Store
    let session: Session
    @Environment(\.workspaceLiveResize) private var liveResizing
    @State private var resizeViewport: CGSize?
    @AppStorage(ChatAppearance.sizeKey) private var textSize = "M"
    @AppStorage(ChatAppearance.widthKey) private var widthChoice = "wide"

    /// Follow a reply only while you are at the bottom. Scrolling up lets go; returning picks it up.
    @State private var pinned = true
    /// How many messages are drawn. A plain stack of a recent stretch scrolls smoothly; a lazy one
    /// guesses heights it has not drawn and jumps while you scroll.
    @State private var limit = 40

    var body: some View {
        GeometryReader { viewport in
            let size = resizeViewport ?? viewport.size
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 25) {
                        if session.messages.count > limit {
                            Button { pinned = false; limit += 40 } label: { Text("Show earlier messages").frame(minHeight: 28) }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(T.dim).frame(maxWidth: .infinity)
                        }
                        let page = TranscriptWindow(count: session.messages.count, limit: limit) { session.messages[$0].role == .user }
                        ForEach(session.messages[page.history]) { message in keyedRow(message).id(message.id) }
                        VStack(alignment: .leading, spacing: 25) {
                            ForEach(session.messages[page.turn]) { message in
                                keyedRow(message).id(message.id)
                            }
                        // Leave room for the top/bottom padding, stack spacing and end marker.
                        }.frame(minHeight: max(0, size.height - 76), alignment: .top)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: ChatAppearance.maxWidth(widthChoice))
                    .padding(.horizontal, 24)
                    .padding(.top, 28) // The workspace reserves 46 points above; this keeps resting text clear of the fade.
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.top, for: .alignment)
                .onScrollGeometryChange(for: ScrollPlace.self, of: { ScrollPlace($0) }) { old, new in
                    if new.fromBottom < 30 { pinned = true }
                    else if new.offset < old.offset - 0.5 && new.height >= old.height - 0.5 { pinned = false }   // you scrolled up
                    // The reply grew (words are revealed a few at a time): keep up if following.
                    if pinned && new.height > old.height { scroll.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: session.messages.count) { _, _ in
                    if pinned { scroll.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: session.id) { cache = ReplyCache() }
                // Opening a chat starts at its end. Heights settle over the first moments, so go there more than once.
                .task(id: [session.id, target]) {
                    if let target, let index = session.messages.firstIndex(where: { $0.id == target }) {
                        pinned = false
                        limit = max(40, session.messages.count - index)
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        scroll.scrollTo(target, anchor: .top)
                        return
                    }
                    pinned = true; limit = 40
                    for wait: UInt64 in [0, 60, 250, 600] {
                        try? await Task.sleep(nanoseconds: wait * 1_000_000)
                        if Task.isCancelled || !pinned { return }
                        scroll.scrollTo("end", anchor: .bottom)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            // Soft fades under the top bar and above the chat box instead of hard slices through the text.
            .edgeFade(top: 34, bottom: 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .onChange(of: liveResizing) { _, resizing in
                // Keep the same scroll view and text layout during the drag.
                resizeViewport = resizing ? viewport.size : nil
            }
        }
    }

    struct ScrollPlace: Equatable {
        var offset: CGFloat, height: CGFloat, fromBottom: CGFloat
        init(_ g: ScrollGeometry) {
            offset = g.contentOffset.y; height = g.contentSize.height
            fromBottom = g.contentSize.height + g.contentInsets.bottom - g.contentOffset.y - g.containerSize.height
        }
    }

    /// What a row is drawn from besides the message itself. Rows with an unchanged key are not evaluated again.
    struct RowKey: Equatable {
        let message: Message, model: ModelOption, folder: String, textSize: String
        let note: String?, live: Bool
    }
    private func keyedRow(_ message: Message) -> some View {
        let running = !message.done && message.role == .agent
        return EquatableRow(key: RowKey(message: message, model: session.model, folder: session.folder, textSize: textSize,
                                        note: running ? store.statusNotes[session.id] : nil, live: running ? store.isLive(session) : false)) {
            row(message)
        }.equatable()
    }

    @ViewBuilder func row(_ message: Message) -> some View {
        if message.role == .user, message.text.hasPrefix("Worker reports (round ") {
            Label("Worker reports sent to the lead", systemImage: "person.2").font(.system(size: 11)).foregroundStyle(T.dim)
                .frame(maxWidth: .infinity, alignment: .leading).help(message.text)
        } else if message.role == .user {
            VStack(alignment: .leading, spacing: 8) {
                if !message.attachments.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(message.attachments, id: \.self) { file in
                            AttachmentPicture(file: file) { store.preview = file }
                        }
                    }.padding(.bottom, 1)
                }
                Text(message.text).font(.system(size: ChatAppearance.textSize(textSize))).lineSpacing(5).foregroundStyle(T.text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18).fill(T.raised))
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let writer = message.by ?? session.model
            VStack(alignment: .leading, spacing: 13) {
                if message.activities?.contains(where: { $0.title == "Context compacted" }) == true {
                    Label("Context compacted · system instructions retained", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 12)).foregroundStyle(T.dim)
                }
                HStack(spacing: 8) {
                    providerBadge(writer)
                    Text(compactModelName(writer) + (message.done ? " worked" : message.answeredWithCommandsRunning ? " done · " + message.backgroundNote : " working")).font(.system(size: 13, weight: .medium)).foregroundStyle(T.dim)
                }
                if let capability = message.capability {
                    Label(capability, systemImage: "exclamationmark.shield")
                        .font(.system(size: 11)).foregroundStyle(Color.yellow)
                }
                if let thinking = message.thinking, !thinking.isEmpty { ThinkingBox(text: thinking, live: !message.done && message.text.isEmpty) }
                let parsed = cache.parse(message)
                // A question block at the end is the popup's, not part of the words (tool calls keep their recorded places).
                let parts = parsed.parts
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    switch part {
                    case .words(let words):
                        // Only the newest words are still being written.
                        SmoothMarkdown(text: words, live: !message.done && index == parts.count - 1 && writer.provider != .ollama).environment(\.chatFolder, session.folder)
                    case .tools(let calls):
                        CommandGroup(calls: calls)
                    }
                }
                if let ask = message.ask {
                    Label(ask.question + (ask.options.isEmpty ? "" : "  [" + ask.options.joined(separator: " / ") + "]"), systemImage: "questionmark.bubble")
                        .font(.system(size: 12)).foregroundStyle(T.dim).padding(.vertical, 2)
                }
                if message.done || message.answeredWithCommandsRunning { LinkButtons(text: message.text) }
                else { ThinkingStatus(since: message.created, color: T.source(writer.provider), note: store.statusNotes[session.id], live: store.isLive(session)) }
                if message.done && !message.text.isEmpty {
                    HStack(spacing: 2) {
                        ConfiguredMenuItems(menu: MenuRegistry.replyActions, customRow: { item, run in
                            AnyView(IconButton(name: item.icon, actionName: item.title, size: 11, action: run).help(item.title))
                        }) { item in
                            IconButton(name: item.icon, actionName: item.title, size: 11) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(item.id == "copyRaw" ? message.text : parsed.visible, forType: .string)
                            }.help(item.title)
                        }
                        if let stats = message.stats {
                            Text(stats).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1)
                                .padding(.leading, 6).help(stats)
                        }
                        if message.took != nil || message.fivePercent != nil {
                            let timing = [message.fivePercent.map { String(format: "%.1f%% of 5h", $0) }, message.took.map { "took " + ElapsedTime.text($0) }].compactMap { $0 }.joined(separator: " · ")
                            Text(timing).font(.system(size: 11).monospacedDigit()).foregroundStyle(T.faint).lineLimit(1).padding(.leading, 6)
                                .help(timing + "\nOther chats on this login can also increase the 5-hour reading.")
                        }
                    }.padding(.leading, -5).padding(.top, 1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).textScrim()
        }
    }

    private func providerBadge(_ model: ModelOption) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5)
                .fill(LinearGradient(colors: model.provider == .claude
                    ? [Color(red: 0.9, green: 0.59, blue: 0.46), T.accent]
                    : [Color(red: 0.51, green: 0.57, blue: 0.93), Color(red: 0.35, green: 0.39, blue: 0.79)], startPoint: .top, endPoint: .bottom))
            if model.provider == .claude || model.provider == .codex {
                BrandMark(brand: model.provider == .claude ? .claude : .openai).foregroundStyle(.white).frame(width: 12, height: 12)
            } else {
                Image(systemName: model.provider == .ollama ? "desktopcomputer" : model.provider == .openrouter ? "cloud.fill" : "circle.hexagongrid.fill")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white)
            }
        }.frame(width: 20, height: 18)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.2), lineWidth: 0.5))
    }
}

/// Equatable so replies that have not changed are not read and laid out again while another is written.
extension Markdown: Equatable { static func == (a: Markdown, b: Markdown) -> Bool { a.text == b.text } }

struct Markdown: View {
    let text: String

    /// A reply in order: stretches of text, and the pictures between them.
    enum Part: Equatable { case words(String), picture(String, String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.parts(text).enumerated()), id: \.offset) { _, part in
                switch part {
                case .words(let words): ReplyText(source: words)
                case .picture(let alt, let source): ChatImageView(alt: alt, source: source)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Splits only at picture links outside code blocks, so everything else stays selectable together.
    static func parts(_ text: String) -> [Part] {
        var out: [Part] = [], buffer: [String] = []
        var fence: Character?
        func flush() {
            let words = buffer.joined(separator: "\n")
            if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.words(words)) }
            buffer = []
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence { if trimmed.hasPrefix(String(repeating: String(open), count: 3)) { fence = nil }; buffer.append(line); continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence = trimmed.first; buffer.append(line); continue }
            // A picture written inside backticks is an example, not a picture.
            guard !trimmed.contains("`"), let found = MarkdownBlocks.pictures(in: trimmed) else { buffer.append(line); continue }
            for block in found {
                if case .image(let alt, let source) = block { flush(); out.append(.picture(alt, source)) }
                else if case .text(let words) = block { buffer.append(words) }
            }
        }
        flush()
        return out
    }
}

/// A disclosure whose whole header row (chevron, label, empty space) toggles it. Owns its own state.
struct FoldBox<Label: View, Content: View>: View {
    @State private var open = false
    @ViewBuilder let label: () -> Label
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                    label()
                    Spacer(minLength: 0)
                }.frame(minHeight: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open { content().padding(.leading, 16) }
        }
    }
}

/// Multiple commands stay folded until opened; each command keeps its own disclosure.
struct CommandGroup: View {
    let calls: [AgentActivity]
    var body: some View {
        if calls.count > 1 {
            FoldBox(label: {
                Text("\(calls.count) commands" + (calls.contains { $0.status == "running" } ? " · running" : "") + (calls.contains { $0.status == "failed" } ? " · failed" : ""))
                    .font(.system(size: 12)).foregroundStyle(T.dim)
            }) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(calls) { ActivityRow(activity: $0) }
                }
            }.padding(.vertical, 2)
        } else {
            ForEach(calls) { ActivityRow(activity: $0) }
        }
    }
}

struct ActivityRow: View {
    let activity: AgentActivity
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    if activity.status == "running" { ProgressView().controlSize(.mini).frame(width: 15, height: 15) }
                    else { Image(systemName: activity.status == "failed" ? "exclamationmark.circle" : activity.status == "interrupted" ? "pause.circle" : "checkmark.circle").font(.system(size: 12)).foregroundStyle(activity.status == "failed" ? T.del : T.dim).frame(width: 15) }
                    Text(activity.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    if !expanded { Text(activity.detail.components(separatedBy: "\n").first ?? "").font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1) }
                    Spacer(minLength: 3)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 9)).foregroundStyle(T.faint)
                }.foregroundStyle(T.dim).padding(.horizontal, 8).frame(height: 29).contentShape(Rectangle()).hoverRow()
            }.buttonStyle(.plain)
            if expanded {
                Text(activity.title).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(activity.detail.isEmpty ? activity.status.capitalized : activity.detail)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(T.dim).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(T.panel).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

/// Splits a paragraph of Markdown into the block types the transcript can draw: headings,
/// tables, lists, quotes, rules and plain text. Inline styling (bold, code, links) is handled
/// separately by `Markdown.inline`.
enum MarkdownBlocks {
    enum Alignment { case leading, center, trailing }
    struct ListItem { var indent: Int; var marker: String; var text: String }
    enum Block {
        case text(String), heading(Int, String), rule, quote(String), list([ListItem])
        case table([String], [[String]], [Alignment])
        case image(String, String)
    }

    /// "![alt](source)" anywhere in a line, split into text and picture pieces.
    static func pictures(in line: String) -> [Block]? {
        guard line.contains("!["), let regex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\(([^)\n]+)\)"#) else { return nil }
        let matches = regex.matches(in: line, range: NSRange(line.startIndex..., in: line))
        guard !matches.isEmpty else { return nil }
        var out: [Block] = [], from = line.startIndex
        func words(_ to: String.Index) { let t = String(line[from..<to]).trimmingCharacters(in: .whitespaces); if !t.isEmpty { out.append(.text(t)) } }
        for m in matches {
            guard let all = Range(m.range, in: line), let alt = Range(m.range(at: 1), in: line), let source = Range(m.range(at: 2), in: line) else { continue }
            words(all.lowerBound); out.append(.image(String(line[alt]), String(line[source]))); from = all.upperBound
        }
        words(line.endIndex)
        return out
    }

    static func parse(_ paragraph: String) -> [Block] {
        let lines = paragraph.components(separatedBy: "\n")
        var blocks: [Block] = [], buffer: [String] = []
        func flush() {
            let text = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.text(text)) }
            buffer = []
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { flush(); i += 1; continue }
            if let found = pictures(in: trimmed) { flush(); blocks += found; i += 1; continue }
            if let level = headingLevel(trimmed) {
                flush(); blocks.append(.heading(level, String(trimmed.dropFirst(level + 1)))); i += 1; continue
            }
            if isRule(trimmed) { flush(); blocks.append(.rule); i += 1; continue }
            if trimmed.contains("|"), i + 1 < lines.count, let alignments = separator(lines[i + 1]) {
                flush()
                let header = cells(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    rows.append(cells(lines[i])); i += 1
                }
                blocks.append(.table(header, rows, alignments)); continue
            }
            if trimmed.hasPrefix(">") {
                flush()
                var quoted: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quoted.append(lines[i].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces)); i += 1
                }
                blocks.append(.quote(quoted.joined(separator: "\n"))); continue
            }
            if listItem(line) != nil {
                flush()
                var items: [ListItem] = []
                while i < lines.count, let item = listItem(lines[i]) { items.append(item); i += 1 }
                blocks.append(.list(items)); continue
            }
            buffer.append(line); i += 1
        }
        flush()
        return blocks
    }

    static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).hasPrefix(" ") else { return nil }
        return hashes.count
    }

    static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    static func listItem(_ line: String) -> ListItem? {
        let spaces = line.prefix(while: { $0 == " " || $0 == "\t" }).count
        let rest = line.dropFirst(spaces)
        for bullet in ["- ", "* ", "+ "] where rest.hasPrefix(bullet) {
            return ListItem(indent: spaces / 2, marker: "•", text: String(rest.dropFirst(2)))
        }
        let digits = rest.prefix(while: { $0.isNumber })
        if !digits.isEmpty, digits.count <= 3 {
            let after = rest.dropFirst(digits.count)
            if (after.hasPrefix(". ") || after.hasPrefix(") ")) { return ListItem(indent: spaces / 2, marker: digits + ".", text: String(after.dropFirst(2))) }
        }
        return nil
    }

    static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }

    /// A table separator row such as `|---|:---:|---:|`. Returns the column alignments.
    static func separator(_ line: String) -> [Alignment]? {
        let parts = cells(line)
        guard !parts.isEmpty else { return nil }
        var result: [Alignment] = []
        for part in parts {
            let core = part.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard core.count >= 1, core.allSatisfy({ $0 == "-" }) else { return nil }
            result.append(part.hasPrefix(":") && part.hasSuffix(":") ? .center : part.hasSuffix(":") ? .trailing : .leading)
        }
        return result
    }
}

/// Line-based fences preserve literal backticks, indentation and incomplete streamed blocks.
enum CodeFences {
    struct Block { var text: String; var code: Bool; var language: String }
    static func parse(_ text: String) -> [Block] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [Block] = [], buffer: [String] = []
        var marker: Character?, length = 0, language = ""
        func flush(_ code: Bool) {
            let value = buffer.joined(separator: "\n")
            if code || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(Block(text: value, code: code, language: code ? language : ""))
            }
            buffer = []
        }
        for line in lines {
            let trimmed = line.drop(while: { $0 == " " })
            let indent = line.count - trimmed.count
            let first = trimmed.first
            let count = trimmed.prefix(while: { $0 == first }).count
            if let active = marker {
                if indent <= 3, first == active, count >= length,
                   trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    flush(true); marker = nil
                } else { buffer.append(line) }
            } else if indent <= 3, first == "`" || first == "~", count >= 3,
                      !(first == "`" && trimmed.dropFirst(count).contains("`")) {
                flush(false); marker = first; length = count
                language = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces)
            } else { buffer.append(line) }
        }
        flush(marker != nil)
        return result
    }
}

/// A picture attached to a sent message, decoded off the main thread; other files show their name.
struct AttachmentPicture: View {
    let file: URL
    let open: () -> Void
    @State private var image: NSImage?
    @State private var done = false
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1)))
                    .frame(maxWidth: 320, maxHeight: 240, alignment: .leading)
                    .onTapGesture(perform: open)
                    .help("Click to enlarge")
            } else if done {
                Label(file.lastPathComponent, systemImage: "doc.text").font(.system(size: 11)).foregroundStyle(T.dim)
            } else { Color.clear.frame(width: 1, height: 1) }
        }
        .task(id: file) {
            if let hit = Thumbs.cached(file, maxPixel: 700) { image = hit; done = true; return }
            image = await Thumbs.load(file, maxPixel: 700); done = true
        }
    }
}
