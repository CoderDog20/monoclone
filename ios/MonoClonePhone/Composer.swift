import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct Composer: View {
    /// Local models only: whether they reason before answering. Off keeps replies quick.
    @AppStorage("chat.planMode") private var planMode = false
    @AppStorage("ollama.think") private var think = false
    @AppStorage(TextSize.key) private var textSize = "m"
    @AppStorage(LocalOptions.key) private var optionsData = Data()
    private var options: [String: Double] { LocalOptions.decode(optionsData) }
    @EnvironmentObject var store: Store
    @Binding var text: String
    @Binding var sheet: Sheet?
    @State private var focused = false
    /// Changing this rebuilds the text field, which is the only sure way to empty it on iOS.
    @State private var fieldID = 0
    /// One line sits between the buttons; once it wraps, the text moves above them and stays there until the box is empty.
    @State private var tall = false
    /// Pictures chosen with the orb, sent with the next message.
    @State private var picked: [PhotosPickerItem] = []
    @State private var addingPicture = false
    @State private var showingEffort = false
    /// Pictures and pending uploads per chat ("new" before a chat exists), so a picture never goes to another chat.
    @State private var attached: [String: [AttachedPicture]] = [:]
    @State private var uploads: [String: Int] = [:]
    private var key: String { store.selected ?? "new" }
    private var pictures: [AttachedPicture] { attached[key] ?? [] }
    private var uploading: Int { uploads[key] ?? 0 }

    private static let appCommands: [(String, String)] = [("btw", "Ask a side question that stays out of this chat"), ("new", "Start a new session"), ("incognito", "Start an incognito session"), ("model", "Choose model"), ("thinking", "Set effort"),
        ("permissions", "Set permissions"), ("workspace", "Files and changes"), ("notes", "Workspace notes"), ("plan", "Toggle Plan mode"), ("web", "Toggle web search"), ("finish", "End persistent mode"), ("stop", "Stop the running reply"), ("settings", "Open settings"), ("models", "Choose cloud models")]
    private var slashActive: Bool { text.hasPrefix("/") && !text.contains(" ") && !text.contains("\n") }
    private var slashItems: [(name: String, desc: String, app: Bool)] {
        let q = text.dropFirst().lowercased()
        return (Self.appCommands.map { ($0.0, $0.1, true) } + store.slash.filter { ($0.provider ?? "claude") == store.model.provider.rawValue }.map { ($0.name, $0.description, false) }).filter { q.isEmpty || $0.0.lowercased().contains(q) }
    }
    private var running: Bool { store.selected.map { store.running.contains($0) } ?? false }
    /// Same rules as submit: nothing goes while a picture is still uploading, and an empty box has nothing to send.
    private var canSend: Bool { uploading == 0 && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pictures.isEmpty) }

    var body: some View {
        VStack(spacing: 0) {
            MessagesView(draft: text)
            HStack(alignment: .bottom, spacing: 0) { UsageBars(open: { sheet = .usage }); PhoneMascot().padding(.bottom, 2) }
            stack
        }
        .contentShape(Rectangle())
        .onDrop(of: [.image], isTargeted: nil) { providers in
            attachPictures(providers)
        }
        #if DEBUG
            .task { if ProcessInfo.processInfo.environment["MC_SHEET"] == "effort" { showingEffort = !store.levels.isEmpty } }
            .task { if ProcessInfo.processInfo.environment["MC_STOP"] != nil { try? await Task.sleep(nanoseconds: 7_000_000_000); store.stop() } }
            .task { if ProcessInfo.processInfo.environment["MC_SUBMIT"] != nil { focused = true; try? await Task.sleep(nanoseconds: 3_000_000_000); submit() } }
        #endif
    }
    private var stack: some View {
        VStack(spacing: 0) {
            if slashActive && !slashItems.isEmpty { slashMenu }
            cards
            VStack(alignment: .leading, spacing: 8) {
                if !pictures.isEmpty || uploading > 0 { pictureStrip }
                RowOrStack(tall: tall) {
                    HStack(spacing: 6) { moreMenu; if finishShown { finishPill }; if showIncognitoButton { incognitoButton } }
                    MessageInput(text: $text, focused: $focused,
                                 placeholder: store.current?.incognito == true ? "Incognito, not saved" : "Message",
                                 maxLines: maxLines, pastePictures: { _ = attachPictures($0) })
                        .id(fieldID)
                        .padding(.leading, 4).padding(.vertical, 8)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in if h > 40 { tall = true } }
                    sendButton
                }
                .onChange(of: text) { _, t in if t.isEmpty || fitsOneRow(t) { tall = false } }
            }
            .padding(.horizontal, 6).padding(.vertical, 8)
            .glassShape(RoundedRectangle(cornerRadius: 26, style: .continuous), fallback: T.panel)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).onTapGesture { focused = true }
            .photosPicker(isPresented: $addingPicture, selection: $picked, maxSelectionCount: max(1, pictureSlots), matching: .images)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                let k = key
                for item in items.prefix(pictureSlots) {
                    uploads[k, default: 0] += 1
                    Task {
                        defer { uploads[k, default: 1] -= 1 }
                        await uploadPicture(try? await item.loadTransferable(type: Data.self), to: k)
                    }
                }
            }
            .onChange(of: store.selected) { old, new in
                // A blank chat that disappeared when another was opened leaves its pictures under "new", where the next blank chat picks them up.
                if let old, store.chat(old) == nil, let a = attached[old], !a.isEmpty { attached["new", default: []] += a; attached[old] = nil }
                if let new, store.chat(new)?.messages.isEmpty == true, let a = attached["new"], !a.isEmpty { attached[new, default: []] += a; attached["new"] = nil }
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
        }
    }

    /// Approvals, questions, workers and queued messages share one region that scrolls past a cap,
    /// so with the keyboard up they cannot push the transcript or the input off screen.
    @State private var cardsHeight: CGFloat = 0
    @State private var expandedQueue: Set<Int> = []
    private var cardsCap: CGFloat { ((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? 800) * 0.28 }
    private var cards: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let b = store.btw, b.from == store.selected { BtwCard(b: b) }
                if let id = store.selected, let review = store.writeApprovals[id], store.running.contains(id) {
                    WriteApprovalCard(chat: id, review: review).id(review.id)
                }
                if let id = store.selected, let open = store.openAsk(id) { AskCard(chat: id, ask: open.ask).id(open.msg.id) }
                if let c = store.current, !c.working, !running, let last = c.messages.last, last.done, let next = last.continuation {
                    Button { store.keepGoing(c.id) } label: {
                        Label("Keep going with " + next.name, systemImage: "infinity")
                            .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(T.accent).background(RoundedRectangle(cornerRadius: 10).fill(T.raised))
                    }
                    .buttonStyle(.plain).padding(.horizontal, 10).padding(.top, 8)
                    .accessibilityIdentifier("keep-going")
                }
                if isLead, let id = store.selected { WorkersStrip(chat: id) }
                if let id = store.selected, let q = store.queue[id], !q.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(Array(q.enumerated()), id: \.offset) { i, t in
                            HStack(spacing: 8) {
                                Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(T.faint)
                                Text(t).font(.system(size: 13)).lineLimit(expandedQueue.contains(i) ? nil : 1).foregroundStyle(T.dim)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    .onTapGesture { if expandedQueue.contains(i) { expandedQueue.remove(i) } else { expandedQueue.insert(i) } }
                                    .accessibilityHint("Tap to show the whole message")
                                Button { expandedQueue.removeAll(); store.unqueue(id, i) } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(T.faint).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).accessibilityLabel("Remove queued message")
                            }.padding(.leading, 10).frame(minHeight: 44).background(RoundedRectangle(cornerRadius: 8).fill(T.raised))
                        }
                    }.padding(.horizontal, 10).padding(.top, 8)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0 }
        }
        .frame(height: min(cardsHeight, cardsCap)).scrollBounceBehavior(.basedOnSize)
    }

    /// True when the words are one line and would still sit between the buttons, so the box can shrink back.
    private func fitsOneRow(_ t: String) -> Bool {
        guard !t.contains("\n") else { return false }
        let room = UIScreen.main.bounds.width - 20 - 12 - (showIncognitoButton ? 3 : 2) * 44 - (finishShown ? 70 : 0) - 3 * 6 - 12
        return (t as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 15)]).width < room
    }

    /// The field grows with the text until it is about 40% of the screen, then scrolls.
    private var maxLines: Int {
        let h = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? 800
        return max(3, Int(h * 0.3 / 20))
    }

    private var isLead: Bool { store.isLeadChat(store.current) }
    /// Same as the Mac's Finish capsule: only while persistent mode was turned on by hand (leads start on).
    private var finishShown: Bool { store.persistentOn(store.selected) }
    private var finishPill: some View {
        Button { if let id = store.selected { store.finishPersistent(id) } } label: {
            Text("Finish").font(.system(size: 13, weight: .semibold)).foregroundStyle(T.text)
                .padding(.horizontal, 12).frame(height: 44).contentShape(Capsule())
        }
        .buttonStyle(.plain).glassShape(Capsule(), tint: T.accent.opacity(0.55), interactive: true, fallback: T.accent)
        .accessibilityLabel("Finish persistent mode").accessibilityIdentifier("finish-persistent")
    }
    /// Same order as the Mac: three dots in a glass circle, model picker, text, send. Send is blue only when there is something to send.
    private var modelButton: some View {
        Button { sheet = .model } label: {
            ProviderIcon(provider: store.model.provider, size: 15).frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).glassShape(Circle(), interactive: true, fallback: T.raised).accessibilityLabel("Model: " + store.model.short).accessibilityIdentifier("model-button")
    }

    /// One standard menu. Each row shows its name and current value; on/off rows switch to a filled symbol.
    private func item(_ icon: String, _ label: String, detail: String? = nil, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let detail { Label { Text(label); Text(detail) } icon: { Image(systemName: icon) } }
            else { Label(label, systemImage: icon) }
        }
            .disabled(!enabled)
    }

    /// Only before the first message: a chat with words in it cannot turn incognito.
    private var showIncognitoButton: Bool { !isLead && (store.current?.messages.isEmpty ?? true) }
    private var incognitoButton: some View {
        let inc = store.current?.incognito == true
        return Button { store.newChat(incognito: !inc) } label: {
            Image(systemName: inc ? "eye.slash.fill" : "eye.slash").font(.system(size: 15, weight: .semibold)).foregroundStyle(T.text)
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain).glassShape(Circle(), tint: inc ? T.accent.opacity(0.55) : nil, interactive: true, fallback: inc ? T.accent : T.raised)
        .accessibilityLabel(inc ? "Incognito, on. Tap to leave" : "Start incognito session").accessibilityIdentifier("incognito-button")
    }

    private var moreMenu: some View {
        Menu {
            Section {
                item("photo", "Add photo", enabled: pictureSlots > 0) { focused = false; addingPicture = true }
            }
            Section {
                item(store.shownPerm.icon, "Permissions: " + store.shownPerm.title) { sheet = .perm }
                if store.model.provider == .ollama && store.levels.isEmpty {
                    let values = store.thinkValues(store.model), fixed = values.count == 1
                    let levels = values.compactMap { v -> String? in if case .level(let l) = v { return l }; return nil }
                    let level = store.thinkRequest(for: store.model) as? String
                    item("brain", fixed ? "Always thinks" : level.map { "Thinking: " + EffortName.label($0) } ?? (think ? "Thinking: on" : "Thinking: off")) {
                        if fixed { store.say("This model cannot stop thinking. Pick another for quick answers.") }
                        else if !levels.isEmpty {
                            let next = levels[((levels.firstIndex(of: level ?? "") ?? -1) + 1) % levels.count]
                            UserDefaults.standard.set(next, forKey: "ollama.thinkLevel." + store.model.id); store.objectWillChange.send()
                            store.say("Thinking: " + EffortName.label(next))
                        } else { think.toggle(); store.say(think ? "Thinking on" : "Thinking off") }
                    }
                } else if !store.levels.isEmpty {
                    item("chart.bar", "Effort: " + EffortName.label(store.effort)) { openEffort() }
                }
                if store.catalog.planMode {
                    Toggle(isOn: Binding(get: { planMode }, set: { planMode = $0; store.say($0 ? "Plan mode on" : "Plan mode off") })) {
                        Label("Plan mode", systemImage: "list.bullet.clipboard")
                    }.disabled(running)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { store.persistentOn(store.selected) }, set: { _ in store.togglePersistent() })) {
                    Label("Persistent mode", systemImage: "infinity")
                }
                if store.model.provider == .ollama {
                    item("slider.horizontal.3", "Local model settings") { focused = false; sheet = .localOptions }
                }
                if !isLead { item("folder", "Working folder: " + folderName) { focused = false; sheet = .folders } }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(T.text)
                .frame(width: 44, height: 44).contentShape(Circle())
                .glassShape(Circle(), interactive: true, fallback: T.raised)
        }
        .tint(T.text)
        .accessibilityLabel("More options").accessibilityIdentifier("more-button")
        .sheet(isPresented: $showingEffort) {
            EffortPopover().presentationDetents([.height(190)]).presentationBackground(T.menu)
        }
    }

    private var folderName: String {
        let f = store.current?.folder.isEmpty == false ? store.current?.folder ?? "" : store.folder
        return f.isEmpty ? "none" : (f.split(separator: "/").last.map(String.init) ?? f)
    }

    private var pictureSlots: Int { max(0, 4 - pictures.count - uploading) }

    private func attachPictures(_ providers: [NSItemProvider]) -> Bool {
        let images = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) || $0.canLoadObject(ofClass: UIImage.self) }
        guard !images.isEmpty else { return false }
        guard pictureSlots > 0 else { store.say("You can attach up to four pictures."); return false }
        let k = key
        let accepted = images.prefix(pictureSlots)
        uploads[k, default: 0] += accepted.count
        Task {
            for provider in accepted {
                defer { uploads[k, default: 1] -= 1 }
                await uploadPicture(from: provider, to: k)
            }
        }
        return true
    }

    private func uploadPicture(from provider: NSItemProvider, to k: String) async {
        let image: UIImage? = await withCheckedContinuation { continuation in
            guard provider.canLoadObject(ofClass: UIImage.self) else { continuation.resume(returning: nil); return }
            _ = provider.loadObject(ofClass: UIImage.self) { image, _ in
                continuation.resume(returning: image as? UIImage)
            }
        }
        if let image {
            await uploadPicture(PictureUpload.prepare(image), to: k)
        } else {
            let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            let bytes: Data? = await withCheckedContinuation { continuation in
                guard let type else { continuation.resume(returning: nil); return }
                _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            await uploadPicture(bytes, to: k)
        }
    }

    private var pictureStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pictures) { p in
                    Image(uiImage: p.thumbnail).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .topTrailing) {
                            Button { attached[key]?.removeAll { $0.id == p.id } } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).frame(width: 18, height: 18)
                                    .background(Circle().fill(.black.opacity(0.7))).frame(width: 44, height: 44, alignment: .topTrailing).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("Remove picture \((pictures.firstIndex { $0.id == p.id }.map { $0 + 1 } ?? 1)) of \(pictures.count)")
                        }
                }
                ForEach(0..<uploading, id: \.self) { _ in
                    ProgressView().frame(width: 56, height: 56).background(RoundedRectangle(cornerRadius: 10).fill(T.raised))
                }
            }.padding(.top, 2)
        }
    }
    private func uploadPicture(_ data: Data?, to k: String) async {
        await uploadPicture(data.flatMap(PictureUpload.prepare), to: k)
    }

    private func uploadPicture(_ prepared: PictureUpload.Prepared?, to k: String) async {
        guard let made = prepared else { store.say("That picture could not be read."); return }
        do { try await store.api.putImage(made.name, made.jpeg) } catch { store.say((error as? APIError)?.errorDescription ?? "The picture could not be sent."); return }
        PictureUpload.cache(made.jpeg, name: made.name)
        if !(attached[k] ?? []).contains(where: { $0.name == made.name }) { attached[k, default: []].append(AttachedPicture(name: made.name, thumbnail: made.thumbnail)) }
    }

    private func openEffort() {
        focused = false
        showingEffort = true
    }

    /// Effort as rising bars: more lit, more effort.
    private var effortBars: some View {
        let levels = store.levels, at = levels.firstIndex(of: store.effort) ?? 0
        return HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule().fill(i <= at ? T.text : T.faint).frame(width: 2, height: 4 + CGFloat(i) * 9 / CGFloat(max(1, levels.count - 1)))
            }
        }
    }

    private var sendButton: some View {
        let stopping = running && !canSend
        let blue = Color(red: 0.04, green: 0.52, blue: 1.0)
        return Button { if stopping { store.stop() } else { submit() } } label: {
            Image(systemName: stopping ? "stop.fill" : "arrow.up").font(.system(size: 15, weight: .bold))
                .foregroundStyle(canSend ? .white : T.text.opacity(stopping ? 0.9 : 0.4)).frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(!stopping && !canSend)
        .glassShape(Circle(), tint: canSend ? blue : nil, interactive: true, fallback: canSend ? blue : T.raised)
        .accessibilityLabel(stopping ? "Stop" : "Send")
    }

    /// Lowers the keyboard, then sends. Dropping focus first lets iOS finish any pending autocorrection,
    /// so it cannot write the old words back into the emptied box.
    private func submit() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if uploading > 0 { store.say("Still sending the picture"); return }
        if pictures.isEmpty, typed == "/btw" || typed.hasPrefix("/btw ") {
            let q = String(typed.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { text = "/btw "; return }
            focused = false; text = ""; fieldID += 1; store.startBtw(q); return
        }
        if typed.hasPrefix("/"), pictures.isEmpty, Self.appCommands.contains(where: { "/" + $0.0 == typed }) {
            runSlash(String(typed.dropFirst()), app: true); return
        }
        // Signed out: keep the words (and pictures) in the box and say why nothing happened.
        guard store.authed else { store.say("Sign in under Settings to send"); return }
        focused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let k = key
        DispatchQueue.main.async {
            guard key == k else { return }  // switched chats meanwhile: leave everything where it is
            let links = (attached[k] ?? []).map { PictureLinks.link($0.name) }.joined(separator: "\n\n")
            let t = links.isEmpty ? text : (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? links : text + "\n\n" + links)
            guard store.send(t) else { return }
            text = ""; attached[k] = nil; fieldID += 1
        }
    }
    private var slashMenu: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(slashItems, id: \.name) { it in
                    Button { runSlash(it.name, app: it.app) } label: {
                        VStack(alignment: .leading, spacing: 2) { Text("/" + it.name).font(.system(size: 14)); Text(it.desc).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1) }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
                    }.buttonStyle(.plain).foregroundStyle(T.text)
                }
            }
        }.frame(maxHeight: 250).background(T.menu, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(T.line)).padding(.horizontal, 10)
    }

    private func runSlash(_ name: String, app: Bool) {
        guard app, name != "btw" else { text = "/" + name + " "; return }
        text = ""
        switch name {
        case "new": store.newChat()
        case "incognito": store.newChat(incognito: true)
        case "model": sheet = .model
        case "thinking": if !store.levels.isEmpty { openEffort() } else if store.model.provider == .ollama { think.toggle() }
        case "permissions":
            sheet = .perm
        case "workspace": sheet = .workspace
        case "notes": sheet = .notes
        case "plan":
            guard store.catalog.planMode else { store.say("Plan mode requires the updated server."); return }
            guard !running else { store.say("Wait for the reply to finish before changing Plan mode."); return }
            planMode.toggle(); store.say(planMode ? "Plan mode on" : "Plan mode off")
        case "web":
            guard store.catalog.webSearch, store.model.provider == .ollama || store.model.provider == .openrouter else {
                store.say("Web search is available for local and cloud models on the updated server."); return
            }
            let defaults = UserDefaults.standard
            let current = defaults.object(forKey: "chat.webSearch") as? Bool ?? (store.model.provider == .ollama)
            defaults.set(!current, forKey: "chat.webSearch")
            store.say(current ? "Web search off" : "Web search on")
        case "finish": if let id = store.selected, store.persistentOn(id) { store.finishPersistent(id) } else { store.say("Persistent mode is not on.") }
        case "stop": store.stop()
        case "settings": sheet = .settings
        case "models": sheet = .cloudModels
        default: break
        }
    }
}

struct WriteApprovalCard: View {
    @EnvironmentObject private var store: Store
    @State private var showingContents = false
    let chat: String
    let review: Store.WriteApproval
    private var file: String { review.path.split(separator: "/").last.map(String.init) ?? review.path }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Review proposed file", systemImage: "doc.badge.ellipsis").font(.system(size: 14, weight: .semibold))
            Text(review.path).font(.system(size: 12, design: .monospaced)).foregroundStyle(T.dim)
            DisclosureGroup("Proposed contents", isExpanded: $showingContents) {
                ScrollView {
                    Text(review.content).font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.frame(maxHeight: 150)
            }.font(.system(size: 13))
            if review.sending { Label("Sending decision…", systemImage: "paperplane").font(.system(size: 12)).foregroundStyle(T.dim) }
            else if review.failed { Label("The decision was not sent. Try again.", systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(T.del) }
            HStack(spacing: 8) {
                Button { Task { await store.answerWriteApproval(chat, approved: false) } } label: {
                    Text("Decline " + file).lineLimit(1).frame(maxWidth: .infinity, minHeight: 44).background(RoundedRectangle(cornerRadius: 10).fill(T.panel)).contentShape(Rectangle())
                }.accessibilityLabel("Decline write to " + file)
                Button { Task { await store.answerWriteApproval(chat, approved: true) } } label: {
                    Text("Approve write").frame(maxWidth: .infinity, minHeight: 44).background(RoundedRectangle(cornerRadius: 10).fill(T.panel)).contentShape(Rectangle())
                }.accessibilityLabel("Approve write to " + file)
            }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)).disabled(review.sending)
        }.padding(10).background(T.raised, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 10)
    }
}

/// A question the model ended its reply with: tap an option, type another answer, or skip it.
struct AskCard: View {
    @EnvironmentObject var store: Store
    let chat: String
    let ask: AskQ
    @State private var other = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "questionmark.bubble").font(.system(size: 13)).foregroundStyle(T.accent)
                Text(ask.question).font(.system(size: 14, weight: .medium)).foregroundStyle(T.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button { store.answerAsk(chat, nil) } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Skip question")
            }
            ForEach(Array(ask.options.enumerated()), id: \.offset) { i, option in
                Button { store.answerAsk(chat, option) } label: {
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim).frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6).fill(T.raised))
                        Text(option).font(.system(size: 14)).foregroundStyle(T.text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("ask.option.\(i)")
            }
            HStack(spacing: 8) {
                TextField(ask.options.isEmpty ? "Your answer" : "Something else", text: $other).font(.system(size: 14)).submitLabel(.send)
                    .onSubmit { store.answerAsk(chat, other) }
                if !other.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { store.answerAsk(chat, other) } label: { Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).background(Circle().fill(T.accent)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Send answer")
                }
            }.padding(.horizontal, 8).frame(minHeight: 44).background(RoundedRectangle(cornerRadius: 8).fill(T.raised))
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(T.panel)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(T.line))
        .padding(.horizontal, 10).padding(.top, 8)
    }
}

/// The answer to a /btw question, shown above the chat box and thrown away when closed.
struct BtwCard: View {
    @EnvironmentObject var store: Store
    let b: Store.Btw
    @State private var fullQuestion = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text("btw").font(.system(size: 11, weight: .semibold)).foregroundStyle(T.accent).padding(.horizontal, 6).frame(height: 18).background(RoundedRectangle(cornerRadius: 5).fill(T.accent.opacity(0.14)))
                Text(b.question).font(.system(size: 14, weight: .medium)).foregroundStyle(T.text).lineLimit(fullQuestion ? nil : 3).onTapGesture { fullQuestion.toggle() }.accessibilityHint("Tap to show the whole question")
                Spacer(minLength: 4)
                Button { store.endBtw() } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close side answer")
            }
            if b.answer.isEmpty { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Answering…").font(.system(size: 13)).foregroundStyle(T.dim) } }
            else { ScrollView { MarkdownView(text: AskQ.strip(b.answer), fading: []).font(.system(size: 14)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.frame(maxHeight: 220) }
            Text("Not added to the chat. Closing this deletes it.").font(.system(size: 11)).foregroundStyle(T.faint)
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(T.panel)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(T.line))
        .padding(.horizontal, 10).padding(.top, 8)
    }
}


/// Uses the native edit menu for both ordinary text and copied images.
private struct MessageInput: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let placeholder: String
    let maxLines: Int
    let pastePictures: ([NSItemProvider]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> InputView {
        let view = InputView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = UIColor(T.text)
        view.font = .systemFont(ofSize: 15)
        view.autocapitalizationType = .sentences
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.showsVerticalScrollIndicator = false
        view.prompt.font = view.font
        view.prompt.textColor = UIColor(T.dim)
        view.prompt.isAccessibilityElement = false
        view.prompt.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(view.prompt)
        NSLayoutConstraint.activate([
            view.prompt.leadingAnchor.constraint(equalTo: view.frameLayoutGuide.leadingAnchor),
            view.prompt.topAnchor.constraint(equalTo: view.frameLayoutGuide.topAnchor),
            view.prompt.trailingAnchor.constraint(lessThanOrEqualTo: view.frameLayoutGuide.trailingAnchor)
        ])
        return view
    }

    func updateUIView(_ view: InputView, context: Context) {
        let coordinator = context.coordinator
        coordinator.input = self
        view.pastePictures = pastePictures
        if view.text != text { view.text = text }
        view.prompt.text = placeholder
        view.prompt.isHidden = !text.isEmpty
        view.accessibilityLabel = placeholder
        if focused != view.isFirstResponder {
            // UIKit calls the focus delegate synchronously, outside SwiftUI's update pass.
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window != nil, coordinator.input.focused != view.isFirstResponder else { return }
                if coordinator.input.focused { view.becomeFirstResponder() }
                else { view.resignFirstResponder() }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InputView, context: Context) -> CGSize? {
        guard let width = proposal.width, let font = uiView.font else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let lineHeight = ceil(font.lineHeight)
        return CGSize(width: width, height: min(max(height, lineHeight), lineHeight * CGFloat(maxLines)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var input: MessageInput
        init(_ input: MessageInput) { self.input = input }

        func textViewDidChange(_ textView: UITextView) { input.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) { input.focused = true }
        func textViewDidEndEditing(_ textView: UITextView) { input.focused = false }
    }

    final class InputView: UITextView {
        let prompt = UILabel()
        var pastePictures: (([NSItemProvider]) -> Void)?

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
            return super.canPerformAction(action, withSender: sender)
        }

        override func paste(_ sender: Any?) {
            let clipboard = UIPasteboard.general
            if clipboard.hasImages {
                pastePictures?(clipboard.itemProviders)
            } else {
                super.paste(sender)
            }
        }
    }
}

/// Controls and text on one row; when `tall`, the text takes the full width on top and the controls drop below it.
struct RowOrStack: Layout {
    var tall: Bool
    var gap: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let width = proposal.width ?? 300
        let c = subviews[0].sizeThatFits(.unspecified), s = subviews[2].sizeThatFits(.unspecified)
        if tall {
            let f = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: f.height + gap + max(c.height, s.height))
        }
        let f = subviews[1].sizeThatFits(ProposedViewSize(width: max(60, width - c.width - s.width - 2 * gap), height: nil))
        return CGSize(width: width, height: max(f.height, c.height, s.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let c = subviews[0].sizeThatFits(.unspecified), s = subviews[2].sizeThatFits(.unspecified)
        if tall {
            let f = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: f.height))
            let rowY = bounds.minY + f.height + gap, rowH = max(c.height, s.height)
            subviews[0].place(at: CGPoint(x: bounds.minX, y: rowY + rowH / 2), anchor: .leading, proposal: .unspecified)
            subviews[2].place(at: CGPoint(x: bounds.maxX, y: rowY + rowH / 2), anchor: .trailing, proposal: .unspecified)
            return
        }
        let fw = max(60, bounds.width - c.width - s.width - 2 * gap)
        let f = subviews[1].sizeThatFits(ProposedViewSize(width: fw, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.minX + c.width + gap, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: fw, height: f.height))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}
