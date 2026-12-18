import SwiftUI
import AppKit

/// A reply's words, lists, quotes, code and tables in one native text view, so a drag (or Command-A)
/// selects across all of it. Separate SwiftUI Text views can only be selected one at a time.
/// Pictures are drawn separately (see `Markdown`).
struct ReplyText: NSViewRepresentable {
    let source: String
    @Environment(\.chatFolder) private var chatFolder
    /// Read so the text is rebuilt when the chat text size changes.
    @AppStorage(ChatAppearance.sizeKey) private var sizeChoice = "M"

    static var size: CGFloat { ChatAppearance.currentTextSize }
    /// Space added between lines: about 1.15 times the earlier spacing.
    static let lineSpacing: CGFloat = 8

    func makeNSView(context: Context) -> ReplyTextView { ReplyTextView.make() }

    func updateNSView(_ view: ReplyTextView, context: Context) {
        view.chatFolder = chatFolder
        view.show(source)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReplyTextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 640
        nsView.show(source)
        return CGSize(width: width, height: nsView.height(for: width))
    }
}

final class ReplyTextView: NSTextView, NSTextViewDelegate {
    private var source: String?
    private var builtSize: CGFloat = 0
    var chatFolder = ""
    private var copyButtons: [NSButton] = []
    /// The unformatted text of each code block.
    private(set) var codes: [String] = []

    static func make() -> ReplyTextView {
        // Built by hand to use the older text system: tables and boxed blocks need it.
        let storage = NSTextStorage(), layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout); layout.addTextContainer(container)
        container.lineFragmentPadding = 0
        let view = ReplyTextView(frame: .zero, textContainer: container)
        view.isEditable = false; view.isSelectable = true; view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false; view.isHorizontallyResizable = false
        view.linkTextAttributes = [.foregroundColor: NSColor(T.accent), .cursor: NSCursor.pointingHand]
        view.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        view.delegate = view
        return view
    }

    func show(_ text: String) {
        guard text != source || builtSize != ReplyText.size else { return }
        source = text; builtSize = ReplyText.size
        let built = ReplyComposer.build(text)
        codes = built.codes
        copyButtons.forEach { $0.removeFromSuperview() }
        copyButtons = codes.indices.map { index in
            let button = NSButton(title: "Copy", target: self, action: #selector(copyBlock(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11, weight: .medium)
            button.setAccessibilityLabel("Copy code block \(index + 1)")
            addSubview(button)
            return button
        }
        needsLayout = true
        // While a reply is still arriving, what you already highlighted stays highlighted.
        let selection = selectedRange()
        textStorage?.setAttributedString(built.text)
        if selection.length > 0, NSMaxRange(selection) <= built.text.length { setSelectedRange(selection) }
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }

    override func layout() {
        super.layout()
        guard let storage = textStorage, let layout = layoutManager, let container = textContainer else { return }
        layout.ensureLayout(for: container)
        storage.enumerateAttribute(.codeHeader, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let index = value as? Int, copyButtons.indices.contains(index) else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 10)
            let baseline = line.minY + layout.location(forGlyphAt: glyph).y
            let center = baseline - (font.ascender + font.descender) / 2
            copyButtons[index].frame = NSRect(x: max(11, bounds.width - 73), y: center - 14, width: 60, height: 28)
        }
    }

    @objc private func copyBlock(_ button: NSButton) {
        guard codes.indices.contains(button.tag) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(codes[button.tag], forType: .string)
        button.title = "Copied"
    }

    // The chat scrolls, not this view.
    override func scrollRangeToVisible(_ range: NSRange) {}

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        let address = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
        if let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        } else if let file = Self.localFile(for: address, chatFolder: chatFolder) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
        return true
    }

    // Reveal local files in Finder so clicking a reply cannot launch a script or application.
    static func localFile(for address: String, chatFolder: String) -> URL? {
        guard let link = URLComponents(string: address), !link.path.isEmpty else { return nil }
        switch link.scheme?.lowercased() {
        case nil:
            guard link.host == nil else { return nil }
        case "file":
            guard link.host.map({ $0.isEmpty || $0.lowercased() == "localhost" }) ?? true,
                  link.path.hasPrefix("/") else { return nil }
        default: return nil
        }

        let file: URL
        if link.path.hasPrefix("/") {
            file = URL(fileURLWithPath: link.path)
        } else {
            guard chatFolder.hasPrefix("/") else { return nil }
            file = URL(fileURLWithPath: chatFolder).appendingPathComponent(link.path)
        }

        let target = file.standardizedFileURL
        if FileManager.default.fileExists(atPath: target.path) { return target }
        // Chat citations can append a line number to the path.
        guard let colon = target.path.lastIndex(of: ":"),
              let line = Int(target.path[target.path.index(after: colon)...]), line > 0 else { return nil }
        let cited = URL(fileURLWithPath: String(target.path[..<colon]))
        return FileManager.default.fileExists(atPath: cited.path) ? cited : nil
    }
}

private extension NSAttributedString.Key { static let codeHeader = Self("MonoCloneCodeHeader") }

/// Turns Markdown into the styled text that `ReplyTextView` shows.
enum ReplyComposer {
    static func build(_ source: String) -> (text: NSAttributedString, codes: [String]) {
        let out = NSMutableAttributedString()
        var codes: [String] = []
        for piece in CodeFences.parse(source) {
            if piece.code {
                code(piece.text, language: piece.language, index: codes.count, into: out)
                codes.append(piece.text)
                continue
            }
            for paragraph in piece.text.components(separatedBy: "\n\n") {
                for block in MarkdownBlocks.parse(paragraph) { add(block, into: out) }
            }
        }
        // The last paragraph break would leave an empty line under the reply.
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return (out, codes)
    }

    private static var text: NSColor { NSColor(T.text) }
    private static var dim: NSColor { NSColor(T.dim) }
    private static var line: NSColor { NSColor(T.line) }

    private static func style(_ change: (NSMutableParagraphStyle) -> Void = { _ in }) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = ReplyText.lineSpacing
        p.paragraphSpacing = 10
        change(p)
        return p
    }

    private static func add(_ block: MarkdownBlocks.Block, into out: NSMutableAttributedString) {
        let body = NSFont.systemFont(ofSize: ReplyText.size)
        switch block {
        case .text(let words):
            append(inline(words, font: body, color: text.withAlphaComponent(0.84)), style(), into: out)
        case .heading(let level, let words):
            let font = NSFont.systemFont(ofSize: level == 1 ? 20 : level == 2 ? 17 : 15, weight: .semibold)
            append(inline(words, font: font, color: text), style { $0.paragraphSpacingBefore = 8; $0.paragraphSpacing = 8 }, into: out)
        case .list(let items):
            for (n, item) in items.enumerated() {
                let start = CGFloat(item.indent) * 18, hang = start + 22
                let row = NSMutableAttributedString(string: item.marker + "\t", attributes: [.font: body, .foregroundColor: dim])
                row.append(inline(item.text, font: body, color: text.withAlphaComponent(0.84)))
                append(row, style {
                    $0.firstLineHeadIndent = start; $0.headIndent = hang
                    $0.tabStops = [NSTextTab(textAlignment: .left, location: hang)]
                    $0.lineSpacing = 6; $0.paragraphSpacing = n == items.count - 1 ? 10 : 5
                }, into: out)
            }
        case .quote(let words):
            let box = NSTextBlock()
            box.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
            box.setBorderColor(NSColor(white: 0.45, alpha: 1), for: .minX)
            box.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
            box.setValue(100, type: .percentageValueType, for: .width)
            // A line break inside one block would start a second box.
            append(inline(words.replacingOccurrences(of: "\n", with: "\u{2028}"), font: body, color: dim), style { $0.textBlocks = [box]; $0.paragraphSpacing = 0 }, into: out)
            gap(into: out)
        case .rule:
            let box = NSTextBlock()
            box.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
            box.setBorderColor(line, for: .minY)
            box.setValue(100, type: .percentageValueType, for: .width)
            box.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)
            append(NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 2)]), style { $0.textBlocks = [box]; $0.lineSpacing = 0; $0.paragraphSpacing = 0 }, into: out)
        case .table(let header, let rows, let alignments):
            table([header] + rows, alignments, into: out)
        case .image(let alt, let source):
            // Pictures are normally drawn on their own; this is only reached for one inside another block.
            append(inline("![\(alt)](\(source))", font: body, color: dim), style(), into: out)
        }
    }

    private static func code(_ source: String, language: String, index: Int, into out: NSMutableAttributedString) {
        let box = NSTextBlock()
        box.backgroundColor = NSColor(T.panel)
        box.setBorderColor(line)
        box.setWidth(1, type: .absoluteValueType, for: .border)
        box.setWidth(11, type: .absoluteValueType, for: .padding)
        box.setValue(100, type: .percentageValueType, for: .width)
        let small = NSFont.systemFont(ofSize: 10, weight: .medium)
        let head = NSAttributedString(string: language.isEmpty ? "Code" : language,
                                      attributes: [.font: small, .foregroundColor: dim, .codeHeader: index])
        append(head, style {
            $0.textBlocks = [box]; $0.lineSpacing = 0; $0.paragraphSpacing = 4
            $0.minimumLineHeight = 30; $0.tailIndent = -80
        }, into: out)
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        // One paragraph with soft breaks, so the whole block shares one box.
        let lines = source.replacingOccurrences(of: "\n", with: "\u{2028}")
        append(NSAttributedString(string: lines, attributes: [.font: mono, .foregroundColor: text]), style { $0.textBlocks = [box]; $0.lineSpacing = 4; $0.paragraphSpacing = 0 }, into: out)
        gap(into: out)
    }

    /// A little air after a boxed block. A margin on the box itself gets painted like the box.
    private static func gap(into out: NSMutableAttributedString) {
        append(NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 7)]), style { $0.lineSpacing = 0; $0.paragraphSpacing = 4 }, into: out)
    }

    private static func table(_ rows: [[String]], _ alignments: [MarkdownBlocks.Alignment], into out: NSMutableAttributedString) {
        let columns = rows.first?.count ?? 0
        guard columns > 0 else { return }
        let table = NSTextTable()
        table.numberOfColumns = columns
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        table.collapsesBorders = true
        for (r, row) in rows.enumerated() {
            for column in 0..<columns {
                let cell = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: column, columnSpan: 1)
                cell.setBorderColor(line)
                cell.setWidth(1, type: .absoluteValueType, for: .border)
                cell.setWidth(7, type: .absoluteValueType, for: .padding)
                cell.backgroundColor = NSColor.white.withAlphaComponent(r == 0 ? 0.06 : 0.015)
                let font = NSFont.systemFont(ofSize: 13, weight: r == 0 ? .semibold : .regular)
                let alignment = alignments.indices.contains(column) ? alignments[column] : .leading
                append(inline(column < row.count ? row[column] : "", font: font, color: text.withAlphaComponent(r == 0 ? 0.95 : 0.84)), style {
                    $0.textBlocks = [cell]; $0.lineSpacing = 3; $0.paragraphSpacing = 0
                    $0.alignment = alignment == .trailing ? .right : alignment == .center ? .center : .left
                }, into: out)
            }
        }
        gap(into: out)
    }

    private static func append(_ words: NSAttributedString, _ paragraph: NSParagraphStyle, into out: NSMutableAttributedString) {
        let piece = NSMutableAttributedString(attributedString: words)
        let font = piece.length > 0 ? piece.attribute(.font, at: piece.length - 1, effectiveRange: nil) : nil
        piece.append(NSAttributedString(string: "\n", attributes: font.map { [.font: $0] } ?? [:]))
        piece.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: piece.length))
        out.append(piece)
    }

    /// Bold, italics, inline code, strikethrough and links.
    static func inline(_ string: String, font: NSFont, color: NSColor) -> NSAttributedString {
        let parsed = (try? AttributedString(markdown: string, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(string)
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let intent = run.inlinePresentationIntent ?? []
            var face = font
            if intent.contains(.code) {
                face = .monospacedSystemFont(ofSize: font.pointSize - 1.5, weight: .regular)
                attributes[.backgroundColor] = NSColor.white.withAlphaComponent(0.07)
                attributes[.foregroundColor] = NSColor(T.text)
            }
            if intent.contains(.stronglyEmphasized) { face = NSFontManager.shared.convert(face, toHaveTrait: .boldFontMask) }
            if intent.contains(.emphasized) { face = NSFontManager.shared.convert(face, toHaveTrait: .italicFontMask) }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            attributes[.font] = face
            if let link = run.link { attributes[.link] = link }
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return out
    }
}
