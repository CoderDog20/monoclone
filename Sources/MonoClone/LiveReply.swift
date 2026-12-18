import SwiftUI

/// Claude Code style status line while a reply is running: a turning star, a playful word that
/// changes every few seconds (or what is being waited for), and the time so far.
struct ThinkingStatus: View {
    let since: Date
    let color: Color
    var note: String? = nil
    /// False for a leftover working mark: the line stays still.
    var live = true
    @ObservedObject private var activity = AppActivity.shared
    private static let words = ["Thinking", "Dilly-dallying", "Pondering", "Noodling", "Cogitating", "Percolating", "Ruminating", "Mulling", "Simmering", "Brewing",
        "Puttering", "Tinkering", "Musing", "Marinating", "Wrangling", "Hatching", "Scheming", "Fiddling", "Spelunking", "Conjuring", "Meandering", "Whirring"]
    var body: some View {
        TimelineView(.animation(minimumInterval: Ticking.statusInterval, paused: !live || !activity.awake)) { context in
            let t = max(0, context.date.timeIntervalSince(since))
            let word = note ?? Self.words[(Int(t / 3.2) + Int(since.timeIntervalSince1970) % Self.words.count) % Self.words.count] + "…"
            HStack(spacing: 8) {
                Image(systemName: "asterisk").font(.system(size: 13, weight: .bold)).foregroundStyle(color)
                    .rotationEffect(.degrees(t * 90)).scaleEffect(1 + 0.12 * sin(t * 4)).frame(width: 18, height: 18)
                Text(word).font(.system(size: 13)).foregroundStyle(T.dim).lineLimit(2)
                Text(ElapsedTime.text(t)).font(.system(size: 11).monospacedDigit()).foregroundStyle(T.faint)
            }
        }
    }
}

/// The model's reasoning, folded away until you open it.
struct ThinkingBox: View {
    let text: String
    let live: Bool
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    Text(live ? "Thinking" : "Thought for a while").font(.system(size: 12))
                    Text("\(ReplyBudget.tokens(text)) tokens").font(.system(size: 11)).foregroundStyle(T.faint)
                    Spacer(minLength: 0)
                }.foregroundStyle(T.dim).frame(minHeight: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                Text(text).font(.system(size: 12)).foregroundStyle(T.dim).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(T.line).frame(width: 2) }
            }
        }
    }
}

/// Reveals a running reply a few characters at a time, so it flows instead of arriving in lumps.
struct SmoothMarkdown: View {
    let text: String
    @State private var shown: Int?
    init(text: String, live: Bool) { self.text = text; _shown = State(initialValue: live ? 0 : nil) }
    var body: some View {
        Markdown(text: shown.map { $0 < text.count ? String(text.prefix($0)) : text } ?? text)
            .equatable()
            .task(id: text.count) {
                // Each step re-lays-out the whole reply, so about 16 steps a second (each a little bigger).
                let total = text.count
                while let n = shown, n < total, !Task.isCancelled {
                    shown = min(total, n + max(5, (total - n) / 6))
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
            }
    }
}

/// A big click target for each web link in a reply.
struct LinkButtons: View {
    let text: String
    static func links(_ s: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen: [URL] = []
        for match in detector.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let url = match.url, ["http", "https"].contains(url.scheme ?? ""), !seen.contains(url) { seen.append(url) }
        }
        return Array(seen.prefix(4))
    }
    var body: some View {
        ForEach(Self.links(text), id: \.self) { url in
            Link(destination: url) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 14))
                    Text((url.host ?? "") + url.path).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }.foregroundStyle(T.accent).padding(.horizontal, 12).frame(maxWidth: 520, minHeight: 36, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(T.panel)).overlay(RoundedRectangle(cornerRadius: 9).stroke(T.line)).contentShape(Rectangle())
            }.help(url.absoluteString)
        }
    }
}
