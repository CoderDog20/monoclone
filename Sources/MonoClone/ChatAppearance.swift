import SwiftUI

/// Chat look the user can change from the composer's three-dots menu. Stored in UserDefaults (@AppStorage) and read live.
enum ChatAppearance {
    static let sizeKey = "chat.textSize"     // "S", "M", "L"
    static let widthKey = "chat.width"       // "narrow", "wide"

    static let sizes = ["S", "M", "L"]
    static func textSize(_ choice: String) -> CGFloat { (choice == "S" ? 12.5 : choice == "L" ? 16 : 14) * CGFloat(AppearanceStore.shared.config.chatTextScale) }
    static func maxWidth(_ choice: String) -> CGFloat {
        let custom = AppearanceStore.shared.config.chatWidth
        return custom > 0 ? CGFloat(custom) : (choice == "narrow" ? 620 : 800)
    }

    /// Current text size for code that is not a SwiftUI view (the reply text view).
    static var currentTextSize: CGFloat { textSize(UserDefaults.standard.string(forKey: sizeKey) ?? "M") }
}

/// The Appearance panel opened from the three-dots menu.
struct ChatAppearancePanel: View {
    @AppStorage(ChatAppearance.sizeKey) private var size = "M"
    @AppStorage(ChatAppearance.widthKey) private var width = "wide"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("Text size") { segments(ChatAppearance.sizes, $size, ["S": "S", "M": "M", "L": "L"]) }
            row("Message width") { segments(["narrow", "wide"], $width, ["narrow": "Narrow", "wide": "Wide"]) }
            Button("Reset") { size = "M"; width = "wide" }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.dim)
        }
        .padding(14).frame(maxWidth: 300).preferredColorScheme(.dark)
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(T.dim)
            content()
        }
    }

    private func segments(_ ids: [String], _ selection: Binding<String>, _ labels: [String: String]) -> some View {
        HStack(spacing: 2) {
            ForEach(ids, id: \.self) { id in
                Button { selection.wrappedValue = id } label: {
                    Text(labels[id] ?? id).font(.system(size: 12, weight: .medium)).foregroundStyle(selection.wrappedValue == id ? T.text : T.dim)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(Capsule().fill(selection.wrappedValue == id ? Color.white.opacity(0.14) : .clear)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel((ids == ChatAppearance.sizes ? "Text size " : "Message width ") + (labels[id] ?? id)).accessibilityAddTraits(selection.wrappedValue == id ? .isSelected : []).accessibilityIdentifier("appearance." + id)
            }
        }.padding(2).background(Capsule().fill(Color.white.opacity(0.06)))
    }
}
