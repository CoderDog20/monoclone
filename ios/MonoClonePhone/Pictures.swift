import SwiftUI
import PhotosUI
import CryptoKit

/// Pictures travel inside the message text as ![picture](mc-image:<name>), the same form the server uses for replies.
enum PictureLinks {
    private static let pattern = try! NSRegularExpression(pattern: #"!\[[^\]]*\]\(mc-image:([0-9a-f]{32}\.(?:png|jpg|webp|gif))\)"#)
    /// The words without the links, and the picture names in order.
    static func split(_ text: String) -> (words: String, names: [String]) {
        let range = NSRange(text.startIndex..., in: text)
        let names = pattern.matches(in: text, range: range).compactMap { m in Range(m.range(at: 1), in: text).map { String(text[$0]) } }
        let words = pattern.stringByReplacingMatches(in: text, range: range, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (words, names)
    }
    static func link(_ name: String) -> String { "![picture](mc-image:\(name))" }
}

/// A picture chosen on the phone: shrunk, then sent to your server under a name made from its contents.
struct AttachedPicture: Identifiable {
    var id: String { name }
    let name: String
    let thumbnail: UIImage
}

enum PictureUpload {
    typealias Prepared = (jpeg: Data, name: String, thumbnail: UIImage)
    static let longestSide: CGFloat = 1600
    /// JPEG bytes no larger than `longestSide`, with a thumbnail; nil when the data is not a picture.
    static func prepare(_ data: Data) -> Prepared? {
        UIImage(data: data).flatMap(prepare)
    }

    static func prepare(_ source: UIImage) -> Prepared? {
        let scale = min(1, longestSide / max(source.size.width, source.size.height, 1))
        let size = CGSize(width: max(1, (source.size.width * scale).rounded()), height: max(1, (source.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in source.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
        let name = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined().prefix(32) + ".jpg"
        return (jpeg, String(name), image)
    }
    /// Keeps the picture where `ChatPicture` looks, so your own picture shows at once without downloading it again.
    static func cache(_ jpeg: Data, name: String) {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("images")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? jpeg.write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}

/// What you attached to a message you sent: the pictures, then your words.
struct UserBubble: View {
    let text: String
    @AppStorage(TextSize.key) private var textSize = "m"
    var body: some View {
        let parts = PictureLinks.split(text)
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(parts.names, id: \.self) { ChatPicture(name: $0).frame(maxWidth: 240, alignment: .trailing) }
            if !parts.words.isEmpty {
                Text(parts.words).font(.system(size: 14 * TextSize.scale(textSize))).padding(.horizontal, 14).padding(.vertical, 10).background(T.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 44).textSelection(.enabled)
    }
}
