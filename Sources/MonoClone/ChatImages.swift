import SwiftUI
import CryptoKit
import AppKit
import UniformTypeIdentifiers

/// Pictures that are part of a chat. A reply holds `![picture](mc-image:<name>)`; the file lives in
/// Pictures/MonoClone here and in the server's image folder on your server, under the same name.
enum ChatImages {
    static var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MonoClone")
    static let scheme = "mc-image:"

    static func isName(_ name: String) -> Bool { name.range(of: #"^[0-9a-f]{32}\.(png|jpg|webp|gif)$"#, options: .regularExpression) != nil }
    static func markdown(_ name: String) -> String { "![picture](\(scheme)\(name))" }
    static func names(in text: String) -> [String] {
        text.components(separatedBy: "](" + scheme).dropFirst().compactMap { part in
            let name = String(part.prefix { $0 != ")" }); return isName(name) ? name : nil
        }
    }
    /// What a model should read in place of a picture it was shown earlier.
    static func plain(_ text: String) -> String { text.replacingOccurrences(of: #"!\[[^\]]*\]\(mc-image:[^)]*\)"#, with: "[picture]", options: .regularExpression) }

    static func save(_ data: Data, ext: String) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kind = ["png", "jpg", "webp", "gif"].contains(ext.lowercased()) ? ext.lowercased() : ext.lowercased() == "jpeg" ? "jpg" : "png"
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined() + "." + kind
        try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        return name
    }
    /// Saves a "data:image/png;base64,..." string, the form cloud models send pictures in.
    static func save(dataURL: String) -> String? {
        guard dataURL.hasPrefix("data:image/"), let comma = dataURL.firstIndex(of: ","), let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else { return nil }
        return try? save(data, ext: String(dataURL.dropFirst(11).prefix { $0 != ";" && $0 != "," }))
    }
    /// Shrunk to at most 1536 pixels, for sending a picture back to a model.
    static func dataURL(_ name: String) -> String? {
        guard isName(name), let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1536, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }

    /// Codex's image tool saves into a folder named after the thread. Copies what appeared since `since`.
    static func codexPictures(thread: String, since: Date, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        guard !thread.contains("/"), !thread.contains(".."), !thread.isEmpty else { return [] }
        let made = home.appendingPathComponent(".codex/generated_images/\(thread)")
        let files = (try? FileManager.default.contentsOfDirectory(at: made, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= since.addingTimeInterval(-1) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? save($0, ext: url.pathExtension) } }
    }

    /// Tool output uses MCP image blocks or Codex input_image blocks. Ignore ordinary text and URLs.
    static func toolDataURLs(in value: Any) -> [String] {
        if let list = value as? [Any] { return list.flatMap { toolDataURLs(in: $0) } }
        guard let block = value as? [String: Any] else { return [] }
        if block["type"] as? String == "image", let data = block["data"] as? String,
           let mime = block["mimeType"] as? String, mime.hasPrefix("image/") {
            return ["data:" + mime + ";base64," + data]
        }
        if ["input_image", "image_url"].contains(block["type"] as? String ?? ""),
           let url = block["image_url"] as? String ?? (block["image_url"] as? [String: Any])?["url"] as? String,
           url.hasPrefix("data:image/") { return [url] }
        return ["content", "output", "result"].compactMap { block[$0] }.flatMap { toolDataURLs(in: $0) }
    }

    /// codex exec can omit image blocks from its JSON events. Its local rollout retains them.
    /// Read only this thread's tool outputs from the current turn, including resumed threads.
    static func codexToolPictures(thread: String, since: Date, excluding: Set<String> = [], home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        guard !thread.isEmpty, !thread.contains("/"), !thread.contains("..") else { return [] }
        let sessions = home.appendingPathComponent(".codex/sessions")
        guard let files = FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: nil) else { return [] }
        var urls: [String] = []
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for case let file as URL in files where file.lastPathComponent.hasSuffix(thread + ".jsonl") {
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            var pending = Data()
            func consume(_ line: Data) {
                guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let stamp = json["timestamp"] as? String, let date = formatter.date(from: stamp), date >= since,
                      json["type"] as? String == "response_item",
                      let payload = json["payload"] as? [String: Any],
                      ["function_call_output", "custom_tool_call_output"].contains(payload["type"] as? String ?? "") else { return }
                urls += toolDataURLs(in: payload)
            }
            while let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty {
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 10) {
                    consume(pending.subdata(in: 0..<newline)); pending.removeSubrange(0...newline)
                }
            }
            if !pending.isEmpty { consume(pending) }
        }
        var seen = excluding
        return urls.filter { seen.insert($0).inserted }.compactMap { save(dataURL: $0) }
    }

    /// The file a picture link points to. Local paths are only shown from the chat's own folder or the
    /// pictures folder, so a reply cannot display arbitrary files. Web addresses are never loaded.
    static func local(_ source: String, chatFolder: String) -> URL? {
        if source.hasPrefix(scheme) {
            let name = String(source.dropFirst(scheme.count)); return isName(name) ? folder.appendingPathComponent(name) : nil
        }
        guard !source.contains("://") else { return nil }
        let path = source.removingPercentEncoding ?? source
        var url = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: chatFolder).appendingPathComponent(path)).standardizedFileURL.resolvingSymlinksInPath()
        guard ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "bmp", "tiff"].contains(url.pathExtension.lowercased()) else { return nil }
        // macOS screenshot names have a narrow no-break space before AM/PM, which a model types as a plain space.
        if !FileManager.default.fileExists(atPath: url.path) {
            let name = url.lastPathComponent
            for mark in [" AM.", " PM."] where name.contains(mark) {
                let fixed = url.deletingLastPathComponent().appendingPathComponent(name.replacingOccurrences(of: mark, with: "\u{202F}" + mark.dropFirst()))
                if FileManager.default.fileExists(atPath: fixed.path) { url = fixed }
            }
        }
        // The temporary folder too: that is where agents put screenshots of their work.
        let roots = [chatFolder, folder.path, "/tmp", NSTemporaryDirectory()].filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path + "/" }
        return roots.contains { url.path.hasPrefix($0) } ? url : nil
    }

    static func download(_ url: URL, to directory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]) throws -> URL {
        let base = url.deletingPathExtension().lastPathComponent.count == 32 ? "picture" : url.deletingPathExtension().lastPathComponent
        var target = directory.appendingPathComponent(base + "." + url.pathExtension), number = 2
        while FileManager.default.fileExists(atPath: target.path) { target = directory.appendingPathComponent("\(base) \(number).\(url.pathExtension)"); number += 1 }
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    // MARK: OpenRouter

    /// Models that only draw use the Images API: one prompt in, pictures out.
    static func generate(model: String, prompt: String, previous: String?, key: String, incognito: Bool) async throws -> (names: [String], cost: Double?) {
        var body: [String: Any] = ["model": model, "prompt": prompt]
        if incognito { body["provider"] = ["data_collection": "deny"] }
        if let previous, let url = dataURL(previous) { body["input_references"] = [["type": "image_url", "image_url": ["url": url]]] }
        let endpoint = try HTTP.endpoint("https://openrouter.ai/api", "/v1/images", local: false)
        func send() async throws -> [String: Any] {
            let (data, response) = try await HTTP.session.data(for: try HTTP.request(endpoint, body: body, key: key, timeout: 600))
            try HTTP.check(response, data: data, providerMessage: true)
            return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
        let json: [String: Any]
        do { json = try await send() }
        catch where body["input_references"] != nil {
            // This model cannot start from a picture: draw from the words alone. A refused request is not billed.
            body["input_references"] = nil; json = try await send()
        }
        let names = (json["data"] as? [[String: Any]] ?? []).compactMap { entry -> String? in
            guard let b64 = entry["b64_json"] as? String, let data = Data(base64Encoded: b64) else { return nil }
            return try? save(data, ext: String((entry["media_type"] as? String ?? "image/png").dropFirst(6)))
        }
        if names.isEmpty { throw ConnectionError.message("The model sent no picture.") }
        return (names, ((json["usage"] as? [String: Any])?["cost"] as? NSNumber)?.doubleValue)
    }

    /// Image-only models, which OpenRouter's main list leaves out.
    static func imageOnlyModels(from list: [[String: Any]]) -> [(model: ModelOption, facts: ModelFacts)] {
        list.compactMap { m in
            guard let id = m["id"] as? String, !id.contains("vector") else { return nil }
            let architecture = m["architecture"] as? [String: Any]
            var f = ModelFacts()
            f.desc = m["description"] as? String; f.inputs = architecture?["input_modalities"] as? [String]; f.outputs = ["image"]
            f.vision = f.inputs?.contains("image"); f.created = m["created"] as? Int
            return (ModelOption(id: id, name: m["name"] as? String ?? id, provider: .openrouter), f)
        }
    }
}

private struct ChatFolderKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues { var chatFolder: String { get { self[ChatFolderKey.self] } set { self[ChatFolderKey.self] = newValue } } }

/// Pictures are decoded and shrunk off the main thread, and kept in a small cache so rows redrawn while scrolling or
/// streaming do not read the file again.
enum Thumbs {
    private final class Box { let image: NSImage?; init(_ i: NSImage?) { image = i } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 120; return c }()
    static func key(_ url: URL, _ maxPixel: Int) -> NSString { "\(url.path)|\(maxPixel)" as NSString }
    /// A cached picture, if this one was already loaded (nil also when it loaded and was not a picture).
    static func cached(_ url: URL, maxPixel: Int) -> NSImage?? { cache.object(forKey: key(url, maxPixel)).map { $0.image } }
    static func decode(_ url: URL, maxPixel: Int) -> NSImage? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) {
            return NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
        }
        return NSImage(contentsOf: url)   // SVG and other formats ImageIO cannot shrink
    }
    static func load(_ url: URL, maxPixel: Int = 920) async -> NSImage? {
        if let hit = cached(url, maxPixel: maxPixel) { return hit }
        let image = await Task.detached(priority: .userInitiated) { decode(url, maxPixel: maxPixel) }.value
        if let image { cache.setObject(Box(image), forKey: key(url, maxPixel)) }
        return image
    }
}

/// A small picture of a file added to a message, or the fallback when the file is not a picture.
struct FileThumb<Fallback: View>: View {
    let file: URL
    var maxPixel = 640
    @ViewBuilder var fallback: (Bool) -> Fallback   // true while still loading
    @State private var image: NSImage?
    @State private var done = false
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else { fallback(!done) }
        }
        .task(id: file) {
            if let hit = Thumbs.cached(file, maxPixel: maxPixel) { image = hit; done = true; return }
            image = await Thumbs.load(file, maxPixel: maxPixel); done = true
        }
    }
}

/// A picture in a reply, with a download button when the pointer is over it.
struct ChatImageView: View {
    let alt: String, source: String
    @EnvironmentObject var store: Store
    @Environment(\.chatFolder) private var chatFolder
    @State private var image: NSImage?
    @State private var hovering = false
    @State private var saved: URL?
    @State private var missing = ""
    private var url: URL? { ChatImages.local(source, chatFolder: chatFolder) }

    var body: some View {
        if source.hasPrefix("http"), let web = URL(string: source) {
            // Loading it automatically would tell that site you opened the chat.
            Link(destination: web) { Label(alt.isEmpty ? web.absoluteString : alt, systemImage: "photo").font(.system(size: 13)).lineLimit(1) }
        } else {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.1)))
                        .overlay(alignment: .topTrailing) { if hovering || saved != nil { downloadButton } }
                        .onHover { hovering = $0 }
                        .onTapGesture { store.preview = url }
                        .contextMenu {
                            Button("Download") { download() }
                            Button("Copy picture") { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image]) }
                            if let url { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                        }
                        .accessibilityLabel(alt)
                        .frame(maxWidth: min(560, image.size.width), maxHeight: 460, alignment: .leading)
                } else {
                    if !missing.isEmpty, source.hasPrefix(ChatImages.scheme), url != nil {
                        Button("Retry picture") { missing = ""; Task { await load() } }
                    }
                    Label(missing.isEmpty ? "Loading picture…" : missing, systemImage: "photo").font(.system(size: 12)).foregroundStyle(T.dim)
                }
            }.task(id: source) { await load() }
        }
    }

    private var downloadButton: some View {
        Button { if let saved { NSWorkspace.shared.activateFileViewerSelecting([saved]) } else { download() } } label: {
            Label(saved == nil ? "Download" : "In Downloads", systemImage: saved == nil ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(.black.opacity(0.7)))
        }.buttonStyle(.plain).padding(8)
    }
    private func download() { if let url { saved = try? ChatImages.download(url) } }

    private func load() async {
        guard let url else { missing = "This picture is outside the chat's folder."; return }
        if !FileManager.default.fileExists(atPath: url.path), source.hasPrefix(ChatImages.scheme) { await store.fetchPicture(url.lastPathComponent) }
        image = await Thumbs.load(url)
        if image == nil { missing = "Picture not found. It may still be on your other device." }
    }
}

/// Files added to a message.
enum Attachments {
    static let pictureTypes = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "pdf"]

    /// Prefer the actual image data so temporary screenshot files need not remain readable.
    static func load(_ provider: NSItemProvider, incognito: Bool = false, completion: @escaping (URL) -> Void) {
        if provider.canLoadObject(ofClass: NSImage.self) {
            _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                if let image = object as? NSImage, let tiff = image.tiffRepresentation,
                   let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]),
                   let url = try? saveDrop(png, incognito: incognito) {
                    completion(url)
                } else { loadFile(provider, incognito: incognito, completion: completion) }
            }
        } else { loadFile(provider, incognito: incognito, completion: completion) }
    }

    private static func saveDrop(_ data: Data, incognito: Bool) throws -> URL {
        if !incognito { return ChatImages.folder.appendingPathComponent(try ChatImages.save(data, ext: "png")) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monoclone-" + UUID().uuidString + ".png")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func loadFile(_ provider: NSItemProvider, incognito: Bool, completion: @escaping (URL) -> Void) {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                // Copy inside the callback while the provider's temporary file is available.
                completion(keep(url, incognito: incognito))
            }
        } else if let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                if let url { completion(keep(url, incognito: incognito)) }
            }
        }
    }

    /// When the text box just received the path of a picture (a drag or a paste), returns the file and
    /// the text without it. Typed text is never touched: the whole path has to arrive at once.
    static func dropped(old: String, new: String) -> (files: [URL], rest: String)? {
        guard new.count > old.count + 3 else { return nil }
        let before = Array(old), after = Array(new)
        var head = 0
        while head < before.count, before[head] == after[head] { head += 1 }
        var tail = 0
        while tail < before.count - head, before[before.count - 1 - tail] == after[after.count - 1 - tail] { tail += 1 }
        var added = String(after[head..<(after.count - tail)])
        // A path often starts with the "/" the text already had, so widen back to it.
        var start = head
        if !added.trimmingCharacters(in: .whitespaces).hasPrefix("/"), start > 0, after[start - 1] == "/" { start -= 1; added = "/" + added }
        let paths = added.split(separator: "\n").map { line -> String in
            var path = line.trimmingCharacters(in: .whitespaces)
            if path.count > 1, path.first == path.last, "'\"".contains(path.first!) { path = String(path.dropFirst().dropLast()) }
            if path.hasPrefix("file://") { path = URL(string: path)?.path ?? path }
            return path.replacingOccurrences(of: "\\ ", with: " ")
        }
        guard !paths.isEmpty, paths.allSatisfy({ $0.hasPrefix("/") && pictureTypes.contains(($0 as NSString).pathExtension.lowercased()) }) else { return nil }
        let rest = String(after[..<start]) + String(after[(after.count - tail)...])
        return (paths.map { URL(fileURLWithPath: $0) }, rest)
    }

    /// Copies a picture somewhere lasting. If it cannot be read, the original is kept as it was.
    static func keep(_ url: URL, incognito: Bool) -> URL {
        guard !incognito, pictureTypes.contains(url.pathExtension.lowercased()), !url.path.hasPrefix(ChatImages.folder.path) else { return url }
        let holder = ChatImages.folder.appendingPathComponent("Attached/" + UUID().uuidString.prefix(8).lowercased())
        let copy = holder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
            if (try? FileManager.default.copyItem(at: url, to: copy)) != nil { return copy }
            // macOS can refuse the temporary screenshot folder; the drag itself still holds the picture.
            if let data = NSPasteboard(name: .drag).data(forType: .png) { try data.write(to: copy); return copy }
        } catch {}
        return url
    }
}

/// A picture shown large over the window. Click outside or press Escape to close.
struct PictureViewer: View {
    let url: URL
    let close: () -> Void
    @State private var saved = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.9).contentShape(Rectangle()).onTapGesture(perform: close)
            if let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(56).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 8) {
                button(saved ? "checkmark" : "arrow.down", saved ? "In Downloads" : "Download") { saved = (try? ChatImages.download(url)) != nil }
                button("xmark", "Close", close)
            }.padding(16)
        }
        .ignoresSafeArea()
        .background { Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0) }
    }
    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(Circle().fill(.white.opacity(0.14))).contentShape(Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
