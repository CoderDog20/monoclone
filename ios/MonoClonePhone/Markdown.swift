import SwiftUI

enum MDBlock: Identifiable {
    case heading(Int, String), para(String), code(String), table([String], [[String]]), list(Int, [String]), quote(String), rule, picture(String)
    var id: String { UUID().uuidString }
}

enum MDParser {
    static func cells(_ l: String) -> [String] {
        var t = l.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }; if t.hasSuffix("|") { t.removeLast() }
        return t.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }
    static func isRow(_ l: String) -> Bool { let t = l.trimmingCharacters(in: .whitespaces); return t.hasPrefix("|") && t.hasSuffix("|") && t.count > 1 }
    static func isSep(_ l: String) -> Bool { let t = l.trimmingCharacters(in: .whitespaces); return t.contains("-") && t.allSatisfy { "|-: ".contains($0) } }
    static func listItem(_ l: String) -> (Bool, String)? {
        let t = l.drop { $0 == " " }
        if let f = t.first, "-*+".contains(f), t.dropFirst().first == " " { return (false, String(t.dropFirst(2))) }
        let digits = t.prefix { $0.isNumber }
        if !digits.isEmpty, let sep = t.dropFirst(digits.count).first, ".)".contains(sep), t.dropFirst(digits.count + 1).first == " " { return (true, String(t.dropFirst(digits.count + 2))) }
        return nil
    }
    static func isFence(_ l: String) -> Bool { l.drop { $0 == " " }.hasPrefix("```") }
    /// A line holding chat pictures, split into text and picture pieces.
    static func pictures(in line: String) -> [MDBlock]? {
        guard line.contains("](mc-image:"), let regex = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\(mc-image:([0-9a-f]{32}\.(?:png|jpg|webp|gif))\)"#) else { return nil }
        let matches = regex.matches(in: line, range: NSRange(line.startIndex..., in: line))
        guard !matches.isEmpty else { return nil }
        var out: [MDBlock] = [], from = line.startIndex
        func words(_ to: String.Index) { let t = String(line[from..<to]).trimmingCharacters(in: .whitespaces); if !t.isEmpty { out.append(.para(t)) } }
        for m in matches {
            guard let all = Range(m.range, in: line), let name = Range(m.range(at: 1), in: line) else { continue }
            words(all.lowerBound); out.append(.picture(String(line[name]))); from = all.upperBound
        }
        words(line.endIndex)
        return out
    }
    static func parse(_ src: String) -> [MDBlock] {
        let lines = src.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        var out: [MDBlock] = [], i = 0
        while i < lines.count {
            let l = lines[i]
            if isFence(l) {
                // A fence may be indented, for example inside a numbered list.
                let indent = l.prefix { $0 == " " }.count
                var code: [String] = []; i += 1
                while i < lines.count, !isFence(lines[i]) { code.append(String(lines[i].dropFirst(min(indent, lines[i].prefix { $0 == " " }.count)))); i += 1 }
                i += 1; out.append(.code(code.joined(separator: "\n"))); continue
            }
            if isRow(l), i + 1 < lines.count, isSep(lines[i + 1]) {
                let head = cells(l); i += 2; var rows: [[String]] = []
                while i < lines.count, isRow(lines[i]) { rows.append(cells(lines[i])); i += 1 }
                out.append(.table(head, rows)); continue
            }
            if l.hasPrefix("#") {
                let n = l.prefix { $0 == "#" }.count
                if (1...3).contains(n), l.dropFirst(n).first == " " { out.append(.heading(n, String(l.dropFirst(n + 1)))); i += 1; continue }
            }
            let trimmed = l.trimmingCharacters(in: .whitespaces)
            if trimmed.count >= 3, Set(trimmed).count == 1, "-*_".contains(trimmed.first!) { out.append(.rule); i += 1; continue }
            if l.hasPrefix(">") {
                var q: [String] = []
                while i < lines.count, lines[i].hasPrefix(">") { q.append(String(lines[i].dropFirst()).trimmingCharacters(in: .whitespaces)); i += 1 }
                out.append(.quote(q.joined(separator: " "))); continue
            }
            if let first = listItem(l) {
                var items: [String] = []
                let number = first.0 ? Int(l.drop { $0 == " " }.prefix { $0.isNumber }) ?? 1 : 0
                while i < lines.count, let it = listItem(lines[i]) { items.append(it.1); i += 1 }
                out.append(.list(number, items)); continue
            }
            if trimmed.isEmpty { i += 1; continue }
            if let pieces = pictures(in: trimmed) { out += pieces; i += 1; continue }
            var p: [String] = []
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, pictures(in: lines[i]) == nil, !isFence(lines[i]), !lines[i].hasPrefix("#"), !lines[i].hasPrefix(">"), listItem(lines[i]) == nil, !isRow(lines[i]) { p.append(lines[i]); i += 1 }
            if p.isEmpty { p = [lines[i]]; i += 1 }
            out.append(.para(p.joined(separator: "\n")))
        }
        return out
    }
}

/// A stretch of newly arrived text, counted back from the end, and how far it has faded in.
struct FadePiece: Equatable { var length: Int; var opacity: Double }

struct MarkdownView: View {
    let text: String
    var fading: [FadePiece] = []
    @State private var copiedBlock: Int?
    @State private var copyToken = 0
    @AppStorage(TextSize.key) private var textSize = "m"
    private var scale: CGFloat { TextSize.scale(textSize) }
    var body: some View {
        let blocks = MDParser.parse(text)
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in block(b, index: i, fade: i == blocks.count - 1 ? fading : []) }
            ForEach(Self.links(text), id: \.self) { linkButton($0) }
        }
    }
    /// Dims the newest characters of a block while they fade in.
    private static func faded(_ source: AttributedString, _ pieces: [FadePiece], color: Color) -> AttributedString {
        var out = source, end = out.endIndex
        for piece in pieces where end > out.startIndex {
            var start = end
            for _ in 0..<piece.length where start > out.startIndex { start = out.characters.index(before: start) }
            if piece.opacity < 1 { out[start..<end].foregroundColor = color.opacity(piece.opacity) }
            end = start
        }
        return out
    }
    static func links(_ s: String) -> [URL] {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen: [URL] = []
        for m in d.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let u = m.url, ["http", "https"].contains(u.scheme ?? ""), !seen.contains(u) { seen.append(u) }
        }
        return Array(seen.prefix(4))
    }
    /// A big tap target for each link in the message; the words themselves are small to hit.
    private func linkButton(_ url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.right.square").font(.system(size: 15))
                Text((url.host ?? "") + url.path).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.foregroundStyle(T.accent).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
                .background(T.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(T.line))
                .contentShape(Rectangle())
        }
    }
    private func inline(_ s: String, fade: [FadePiece] = [], color: Color = T.text) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
        return Text(fade.isEmpty ? parsed : Self.faded(parsed, fade, color: color))
    }
    @ViewBuilder private func block(_ b: MDBlock, index: Int, fade: [FadePiece]) -> some View {
        switch b {
        case .heading(let n, let s): inline(s, fade: fade).font(.system(size: (n == 1 ? 20 : n == 2 ? 18 : 16) * scale, weight: .semibold)).padding(.top, 2)
        case .para(let s): inline(s, fade: fade)
        case .code(let s):
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    UIPasteboard.general.string = s
                    copiedBlock = index; copyToken += 1
                    let token = copyToken
                    UIAccessibility.post(notification: .announcement, argument: "Code copied")
                    Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if copyToken == token { copiedBlock = nil } }
                } label: {
                    Label(copiedBlock == index ? "Copied" : "Copy code", systemImage: copiedBlock == index ? "checkmark" : "document.on.document")
                        .font(.system(size: 11 * scale)).padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(T.dim).frame(maxWidth: .infinity, alignment: .trailing)
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(fade.isEmpty ? AttributedString(s) : Self.faded(AttributedString(s), fade, color: T.text))
                        .font(.system(size: 12 * scale, design: .monospaced)).padding(8)
                }
            }.background(T.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(T.line))
        case .table(let head, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { ForEach(Array(head.enumerated()), id: \.offset) { _, h in cell(h, bold: true) } }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        GridRow { ForEach(0..<head.count, id: \.self) { k in cell(k < r.count ? r[k] : "", bold: false) } }
                    }
                }
            }.overlay(RoundedRectangle(cornerRadius: 4).stroke(T.line))
        case .list(let start, let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                    HStack(alignment: .firstTextBaseline, spacing: 6) { Text(start > 0 ? "\(start + i)." : "•").foregroundStyle(T.dim); inline(it, fade: i == items.count - 1 ? fade : []) }
                }
            }
        case .quote(let s): HStack(spacing: 8) { Rectangle().fill(T.line).frame(width: 3); inline(s, fade: fade, color: T.dim).foregroundStyle(T.dim) }
        case .picture(let name): ChatPicture(name: name)
        case .rule: Divider().overlay(T.line)
        }
    }
    private func cell(_ s: String, bold: Bool) -> some View {
        inline(s).font(.system(size: 14 * scale, weight: bold ? .semibold : .regular)).padding(.horizontal, 9).padding(.vertical, 5)
            .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading).background(bold ? T.panel2 : .clear).overlay(Rectangle().stroke(T.line, lineWidth: 0.5))
    }
}

/// A picture in a reply, with a download button that saves it to your photos.
struct ChatPicture: View {
    let name: String
    @State private var image: UIImage?
    @State private var url: URL?
    @State private var missing = false
    @State private var saved = false
    @State private var saveFailed = false
    @State private var showingViewer = false
    var body: some View {
        Group {
            if let image {
                // Rounded before it is sized into the row, so the corners sit on the picture itself.
                Button { showingViewer = true } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                }
                    .buttonStyle(.plain).accessibilityLabel("Open picture full screen")
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.1)))
                    .overlay(alignment: .topTrailing) {
                        Button { save() } label: {
                            Image(systemName: saveFailed ? "exclamationmark.triangle" : saved ? "checkmark" : "arrow.down").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 36, height: 36).background(Circle().fill(.black.opacity(0.65))).padding(4).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(saveFailed ? "Could not save. Allow Photos access in Settings, then tap to retry" : saved ? "Saved to Photos" : "Download picture")
                    }
                    .contextMenu {
                        Button { save() } label: { Label("Save to Photos", systemImage: "arrow.down") }
                        if let url { ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") } }
                    }
                    .frame(maxHeight: 420, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                if missing {
                    Button { Task { await load() } } label: { Label("Picture unavailable. Tap to retry", systemImage: "arrow.clockwise") }
                        .font(.system(size: 12)).foregroundStyle(T.dim)
                } else { Label("Loading picture...", systemImage: "photo").font(.system(size: 12)).foregroundStyle(T.dim) }
            }
        }
        .task(id: name) { await load() }
        .fullScreenCover(isPresented: $showingViewer) {
            if let image {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Chat picture")
                    Button { showingViewer = false } label: {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 44, height: 44)
                            .background(.black.opacity(0.75), in: Circle())
                    }
                    .buttonStyle(.plain).padding(12).accessibilityLabel("Close picture")
                }
            }
        }
    }
    /// Saved shows only after Photos says the write worked; a denied permission or full storage shows a retry instead.
    private func save() {
        guard let image else { return }
        saved = false; saveFailed = false
        PhotoSaver.shared.save(image) { ok in saved = ok; saveFailed = !ok }
    }
    private func load() async {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("images")
        let file = folder.appendingPathComponent((name as NSString).lastPathComponent)
        missing = false
        if let cached = UIImage(contentsOfFile: file.path) { image = cached; url = file; return }
        guard let data = try? await API().send("/api/images/file/" + file.lastPathComponent, timeout: 60), let loaded = UIImage(data: data) else { missing = true; return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        image = loaded; url = file
    }
}

/// Reports whether a picture really reached the photo library.
final class PhotoSaver: NSObject {
    static let shared = PhotoSaver()
    private var done: ((Bool) -> Void)?
    func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        done = completion
        UIImageWriteToSavedPhotosAlbum(image, self, #selector(finished(_:error:context:)), nil)
    }
    @objc private func finished(_ image: UIImage, error: NSError?, context: UnsafeMutableRawPointer?) {
        let handler = done; done = nil
        DispatchQueue.main.async { handler?(error == nil) }
    }
}
