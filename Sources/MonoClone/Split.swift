import SwiftUI
import AppKit

/// How the chats of a split view are laid out. Every pane in a row is the same width and every row the same height,
/// so adding or removing a pane resizes the rest to fill the space.
enum SplitLayout {
    static let maxPanes = 6

    /// Panes per row, top to bottom: 2 → [2], 3 → [3], 4 → [2, 2], 5 → [3, 2], 6 → [3, 3].
    static func rows(_ count: Int) -> [Int] {
        switch min(max(count, 0), maxPanes) {
        case 0: return []
        case 1: return [1]
        case 2: return [2]
        case 3: return [3]
        case 4: return [2, 2]
        case 5: return [3, 2]
        default: return [3, 3]
        }
    }

    static func chunks<T>(_ items: [T]) -> [[T]] {
        var rest = items[...].prefix(maxPanes), out: [[T]] = []
        for size in rows(items.count) { out.append(Array(rest.prefix(size))); rest = rest.dropFirst(size) }
        return out
    }
}

/// Several chats on screen at once, each with its own transcript and model. The chat you last clicked
/// (the focused pane, outlined) has the full composer; the others have a one-line reply box.
struct SplitWorkspace: View {
    @EnvironmentObject var store: Store

    var body: some View {
        GeometryReader { space in
            let panes = store.livePanes
            let rows = SplitLayout.rows(panes.count)
            let fits = space.size.width >= CGFloat(rows.max() ?? 1) * 300 + 24
                && space.size.height >= CGFloat(rows.count) * 260 + 18
            if fits {
                VStack(spacing: 6) {
                    ForEach(Array(SplitLayout.chunks(panes).enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 6) {
                            ForEach(row, id: \.self) { id in
                                PaneView(id: id).environment(\.chatHeight, space.size.height / CGFloat(rows.count) - 52).environment(\.compact, Compact.level(
                                    width: space.size.width / CGFloat(row.count) - 26,
                                    height: space.size.height / CGFloat(rows.count) - 12))
                            }
                        }
                    }
                }.padding(6)
            } else if let active = store.selected, panes.contains(active) {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(panes, id: \.self) { id in
                                    Button { store.select(id) } label: {
                                        Text(store.sessions.first { $0.id == id }?.title ?? "Chat")
                                            .lineLimit(1).padding(.horizontal, 8).frame(maxWidth: 160, minHeight: 28)
                                            .hoverRow(selected: active == id)
                                    }.buttonStyle(.plain).id(id)
                                }
                            }
                        }.frame(height: 30)
                        .onChange(of: active, initial: true) { _, id in proxy.scrollTo(id) }
                    }
                    PaneView(id: active).environment(\.chatHeight, max(0, space.size.height - 72))
                }
            }
        }
    }
}

struct PaneView: View {
    @EnvironmentObject var store: Store
    let id: UUID
    @Environment(\.chatHeight) private var paneHeight
    private var focused: Bool { store.selected == id }

    var body: some View {
        if let session = store.sessions.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    header(session)
                    if session.messages.isEmpty {
                        Spacer()
                        Text("New chat").font(.system(size: 13)).foregroundStyle(T.faint)
                        Spacer()
                    } else {
                        Transcript(session: session)
                    }
                }
                // Clicking the words or the title bar focuses the pane. The reply box below does its own focusing.
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { if !focused { store.select(id) } })
                VStack(spacing: 6) {
                    if store.isLive(session) && paneHeight >= 180 { UsageRow(working: true) }
                    if focused { Composer(buffer: store.draftBuffer) } else { MiniComposer(id: id, buffer: store.draftBuffer) }
                }.padding(.horizontal, 10).padding(.bottom, 10)
            }
            .coordinateSpace(name: "chatArea")
            .background(RoundedRectangle(cornerRadius: 10).fill(T.bg.opacity(0.94)))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused ? T.accent.opacity(0.75) : T.line, lineWidth: focused ? 1.5 : 1).allowsHitTesting(false))
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Chat pane: " + session.title)
        }
    }

    private func header(_ session: Session) -> some View {
        HStack(spacing: 6) {
            ProviderIcon(provider: session.model.provider, size: 10).frame(width: 16)
            Text(session.title).font(.system(size: 12, weight: .medium)).foregroundStyle(focused ? T.text : T.dim).lineLimit(1)
            Spacer(minLength: 4)
            if session.working { ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10) }
            Text(compactModelName(session.model)).font(.system(size: 10.5)).foregroundStyle(T.faint).lineLimit(1)
            Button { store.closePane(id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(T.dim).frame(width: 28, height: 28).hoverRow()
            }.buttonStyle(.plain).help("Close this pane").accessibilityLabel("Close pane")
        }
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 32)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line.opacity(0.6)).frame(height: 1) }
    }
}

/// The reply box of a pane that is not focused: send to that chat with its own model, or click the
/// model name to focus it and get the full controls (model, permissions, files).
struct MiniComposer: View {
    @EnvironmentObject var store: Store
    let id: UUID
    @ObservedObject var buffer: DraftBuffer
    @Environment(\.chatHeight) private var chatHeight
    private var text: String { buffer.values[id] ?? "" }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let ask = store.askFor(id) {
                ScrollView { AskDock(request: ask) }.frame(maxHeight: max(48, chatHeight * 0.35))
            }
            if store.routing.contains(id) { RoutingStatus() }
            row
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 12).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.line, lineWidth: 1))
    }

    private var row: some View {
        HStack(spacing: 6) {
            Button { store.select(id) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(T.text).frame(width: 28, height: 28)
                    .glassEffect(.regular.interactive(), in: Circle())
            }.buttonStyle(.plain).help("Open this chat's full controls").accessibilityLabel("Focus pane")
            TextField("Reply…", text: Binding(get: { text }, set: { store.setDraft($0, for: id) })).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(T.text)
                .onSubmit(send).accessibilityIdentifier("pane.reply")
            let stopping = store.routing.contains(id) || (!canSend && store.sessions.first(where: { $0.id == id })?.working == true)
            Button { if stopping { store.stop(id) } else { send() } } label: {
                Image(systemName: stopping ? "stop.fill" : "arrow.up").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle((canSend || stopping) ? Color.white : T.faint).frame(width: 28, height: 28)
                    .background(Circle().fill((canSend || stopping) ? Color(red: 0.04, green: 0.52, blue: 1) : T.raised))
            }.buttonStyle(.plain).disabled(!canSend && !stopping).accessibilityLabel(stopping ? "Stop" : "Send")
        }
    }

    private func send() {
        guard canSend, store.sessions.contains(where: { $0.id == id }) else { return }
        store.submitDraft(text, for: id, includeFiles: false)
    }
}

/// Dragging a chat from the sidebar into the chat area, done with the pointer itself instead of the system
/// drag-and-drop (which the sidebar rows never started). A ghost label follows the pointer; letting go over
/// the chat area opens the chat side by side.
enum ChatDrag {
    /// The pointer is over the chat area once it is past the sidebar (anywhere, if the sidebar is hidden).
    static func overChat(x: CGFloat, sidebarWidth: CGFloat, sidebarShown: Bool) -> Bool {
        !sidebarShown || x > sidebarWidth + 8
    }
}

/// The label that follows the pointer while a chat is dragged.
struct ChatDragGhost: View {
    let title: String
    let hot: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: hot ? "rectangle.split.2x1" : "bubble.left").font(.system(size: 11))
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(T.text).padding(.horizontal, 10).frame(height: 28).frame(maxWidth: 240)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(hot ? T.accent : T.line))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .allowsHitTesting(false)
    }
}
