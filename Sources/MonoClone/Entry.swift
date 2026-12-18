import SwiftUI
import AppKit

@main
enum Entry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--verify-cloud-workspace"), args.count > index + 1 {
            NSApplication.shared.setActivationPolicy(.prohibited)
            SecKeychainSetUserInteractionAllowed(false)
            let model = ModelOption(id: args[index + 1], name: args[index + 1], provider: .openrouter)
            Task { @MainActor in
                do {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("monoclone-cloud-check-" + UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                    let store = Store(load: false)
                    store.model = model
                    store.folder = folder.path
                    let mode = store.permission
                    guard mode == .full else { throw ConnectionError.message("Select Full access to run the cloud check.") }
                    store.sessions = [Session(folder: folder.path, model: model)]
                    store.selected = store.sessions[0].id
                    store.send("Use the write_file tool to create check.txt containing exactly mono-cloud-file. Then use run_command to run exactly: printf mono-cloud-shell > shell-check.txt Use the actual tools and report their results.", attachments: [])
                    let deadline = Date().addingTimeInterval(90)
                    while store.current?.working == true && Date() < deadline {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    let reply = store.current?.messages.last
                    let file = try? String(contentsOf: folder.appendingPathComponent("check.txt"), encoding: .utf8)
                    let commands = reply?.activities ?? []
                    for activity in commands { print(activity.title + " · " + activity.status + " · " + activity.detail) }
                    if let capability = reply?.capability { print(capability) }
                    if let stats = reply?.stats { print(stats) }
                    print(reply?.text ?? "")
                    print("Throwaway workspace:", folder.path)
                    let shell = try? String(contentsOf: folder.appendingPathComponent("shell-check.txt"), encoding: .utf8)
                    let ran = shell == "mono-cloud-shell" && commands.contains { $0.title == "Run command" && $0.status == "completed" }
                    exit(file == "mono-cloud-file" && ran ? 0 : 1)
                } catch {
                    print(error.localizedDescription)
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        }
        if args.contains("--verify-project") {
            // Headless live check: a throwaway project, one real lead turn, real workers. No window, throwaway folder.
            NSApplication.shared.setActivationPolicy(.prohibited)
            SecKeychainSetUserInteractionAllowed(false)
            Task { @MainActor in
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("monoclone-project-check-" + UUID().uuidString)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let store = Store(load: false)
                store.folder = folder.path
                store.permission = .full
                let p = store.addProject(name: "Project check", folder: folder.path)
                guard let lead = store.sessions.first(where: { SyncCodec.id($0.id) == p.leadChat }) else { print("no lead chat"); exit(1) }
                store.selected = lead.id
                store.send("Split this into two independent jobs and delegate each to a separate worker: worker 1 creates a.txt containing exactly alpha, worker 2 creates b.txt containing exactly beta. When both report back, tell me what you verified.", attachments: [])
                let deadline = Date().addingTimeInterval(420)
                var sawWorkers = false
                while Date() < deadline {
                    try? await Task.sleep(for: .seconds(1))
                    if !(store.workerRuns[lead.id] ?? []).isEmpty { sawWorkers = true }
                    let s = store.sessions.first { $0.id == lead.id }
                    if sawWorkers, s?.working != true, store.workerTasks[lead.id] == nil, (s?.messages.last?.done ?? false) { break }
                }
                for r in store.workerRuns[lead.id] ?? [] { print("WORKER", r.brief.worker.rawValue, r.state.rawValue, "|", r.output.prefix(120)) }
                for m in store.sessions.first(where: { $0.id == lead.id })?.messages ?? [] { print("--", m.role, m.text.prefix(300)) }
                let a = try? String(contentsOf: folder.appendingPathComponent("a.txt"), encoding: .utf8)
                let b = try? String(contentsOf: folder.appendingPathComponent("b.txt"), encoding: .utf8)
                print("a.txt:", a ?? "missing", "b.txt:", b ?? "missing", "folder:", folder.path)
                exit(sawWorkers && a?.trimmingCharacters(in: .whitespacesAndNewlines) == "alpha" && b?.trimmingCharacters(in: .whitespacesAndNewlines) == "beta" ? 0 : 1)
            }
            RunLoop.main.run()
            return
        }
        if args.contains("--usage-history") {
            let workspace = UsageHistoryReader.savedWorkspace()
            let history = UsageHistoryReader().read(accounts: workspace?.accounts ?? [], sessions: workspace?.sessions ?? [])
            print("Coverage:", history.days().first?.date.formatted(date: .abbreviated, time: .omitted) ?? "None",
                  "through", history.days().last?.date.formatted(date: .abbreviated, time: .omitted) ?? "None")
            print("Total:", history.tokens.total, "| input:", history.tokens.input, "| output:", history.tokens.output,
                  "| cached input:", history.tokens.cached)
            for group in [UsageHistoryView.Breakdown.account, .mode, .effort] {
                print(group.rawValue)
                for row in history.breakdown(group.label) { print(" ", row.tokens.total, row.label) }
            }
            print("Sources")
            for row in history.breakdown({ $0.provider.rawValue }) { print(" ", row.tokens.total, row.label) }
            print("Busiest days")
            for day in history.days().sorted(by: { $0.tokens.total > $1.tokens.total }).prefix(5) {
                print(" ", day.tokens.total, day.date.formatted(date: .abbreviated, time: .omitted))
            }
            print("Output-only records:", history.records.filter(\.outputOnly).count, "| unreadable files:", history.unreadableFiles)
            return
        }
        if args.contains("--import-dry-run") {
            // Reads a copy of Monocode's database and prints a summary. Writes nothing.
            do {
                let sessions = try MonocodeImport.read()
                print("sessions:", sessions.count, "messages:", sessions.reduce(0) { $0 + $1.messages.count },
                      "activities:", sessions.reduce(0) { $0 + $1.messages.reduce(0) { $0 + ($1.activities?.count ?? 0) } }, "archived:", sessions.filter { $0.archived == true }.count)
                for s in sessions.suffix(6) { print(" ", s.model.provider.rawValue, s.model.id, "|", s.title, "|", s.messages.count, "msgs |", s.accountID ?? "-") }
            } catch { print("error:", error.localizedDescription) }
            return
        }
        if let index = args.firstIndex(of: "--render-preview"), args.count > index + 1 {
            // Offscreen render only: no visible window, screen capture or activation.
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            let store = Store(load: false)
            // Keep preview initialization free of preference mutations.
            store.folder = NSHomeDirectory() + "/Projects"
            if args.contains("--model-picker") {
                // Demo data only, for the preview render.
                store.models += [ModelOption(id: "deepseek/deepseek-v4.1-flash-1017", name: "DeepSeek V4.1 Flash", provider: .openrouter),
                                 ModelOption(id: "gemma4:e4b", name: "gemma4:e4b", provider: .ollama),
                                 ModelOption(id: "nvidia/nemotron", name: "NVIDIA: Nemotron 3.5 Ultra Content Safety Reasoning 550B (free)", provider: .openrouter)]
                store.prices["deepseek/deepseek-v4.1-flash-1017"] = ModelPrice(input: 0.02, output: 0.20)
                store.enabledKeys = Set(store.models.map { Store.modelKey($0) })
                store.models.reverse()  // shows the cloud and local rows first
                store.model = ModelOption.fallback
            }
            let sample = "## Models\n\n| Model | Price in | Price out | Notes |\n|:--|--:|--:|:-:|\n| DeepSeek V4.1 Flash | $0.02 | $0.20 | cheap, **1M context** |\n| Qwen3.7 Flash | $0.03 | $0.13 | fast |\n\n- first point with `code`\n  - nested point\n- second point\n\n1. one\n2. two\n\n> A quoted note\n\n---\n\nPlain paragraph after the rule.\n\n````markdown\n  ```swift\n    let value = 42\n  ```\n````\n\n~~~python\n    print(\"indentation preserved\")\n~~~\n\nA closing paragraph with **bold**, *italics*, a [link](https://example.com) and enough words to wrap onto a second line so the new line spacing can be judged properly."
            let content = args.contains("--usage-dashboard") ? AnyView(UsageHistoryView(previewHistory: {
                let workspace = UsageHistoryReader.savedWorkspace()
                return UsageHistoryReader().read(accounts: workspace?.accounts ?? [], sessions: workspace?.sessions ?? [])
            }()).environmentObject(store))
                : args.contains("--markdown") ? AnyView(Markdown(text: sample).padding(24).frame(width: 640).background(T.bg))
                : args.contains("--model-picker") ? AnyView(DropdownSurface { ModelPicker(close: {}) }.environmentObject(store).padding(20).background(T.bg))
                : args.contains("--cloud-chooser") ? AnyView(CloudChooserSheet().environmentObject(store))
                : args.contains("--ask") ? AnyView(VStack(alignment: .leading, spacing: 12) { AskDock(request: AskRequest(sessionID: nil, title: "Subscriptions used up", question: "Claude (both logins) and Codex are all used up. Continue this chat on Qwen: Qwen4 Max in the cloud? It costs $1.425 in / $4.275 out per 1M tokens, and never more than Qwen4 Max's $1.425 / $4.275.", options: ["Yes", "No"]) { _ in }); Text("Ask, build, or describe a change…").font(.system(size: 14)).foregroundStyle(T.faint) }.padding(9).background(RoundedRectangle(cornerRadius: 12).fill(T.panel)).padding(24).frame(width: 640).environmentObject(store).background(T.bg))
                : args.contains("--connections") ? AnyView(ConnectionSettings().environmentObject(store)) : AnyView(RootView().environmentObject(store))
            if let tab = args.firstIndex(of: "--side").flatMap({ args.count > $0 + 1 ? args[$0 + 1] : nil }) {
                store.rightTab = tab
                store.showRight = true
                if tab == "agents" {
                    TeamStore.persists = false
                    TeamStore.shared.createDefault(ModelOption.fallback)
                    let ids = TeamStore.shared.members.map(\.id)
                    TeamStore.shared.progress = [ids[0]: TeamProgress(state: .done), ids[1]: TeamProgress(state: .working, action: "Edit file index.html"), ids[2]: TeamProgress(state: .waiting), ids[3]: TeamProgress(state: .waiting)]
                }
            }
            // Settings is now a full-window page, so both previews use the window size.
            if args.contains("--cloud-chooser") {
                store.models += [ModelOption(id: "deepseek/deepseek-v4.1-flash", name: "DeepSeek: DeepSeek V4.1 Flash", provider: .openrouter),
                                 ModelOption(id: "nvidia/nemotron", name: "NVIDIA: Nemotron 3.5 Ultra Content Safety Reasoning 550B (free)", provider: .openrouter)]
                store.prices["deepseek/deepseek-v4.1-flash"] = ModelPrice(input: 0.02, output: 0.20)
                store.enabledKeys = [Store.modelKey(ModelOption(id: "deepseek/deepseek-v4.1-flash", name: "", provider: .openrouter))]
            }
            // "--size 940x640" checks the layout in a small window.
            let asked = args.firstIndex(of: "--size").flatMap { args.count > $0 + 1 ? args[$0 + 1].split(separator: "x").compactMap { Double($0) } : nil }
            let width: CGFloat = args.contains("--model-picker") ? 560 : CGFloat(asked?.first ?? 1280)
            let height: CGFloat = args.contains("--model-picker") ? 560 : CGFloat(asked?.last ?? 800)
            if asked != nil {
                // Demo rows and usage so the sidebar and bottom bar are filled.
                store.folder = NSHomeDirectory()
                store.sessions = ["Hi", "Go through my GitHub folders", "in java: Fill in the blanks"].enumerated().map { i, title in
                    Session(title: title, project: "demo", folder: "/home/user", model: ModelOption(id: "gemma4:26b", name: "gemma4:26b", provider: i == 0 ? .ollama : .openrouter))
                }
                store.credits = (left: 24.1, total: 25)
                // "--split 4" shows that many chats side by side.
                if let count = args.firstIndex(of: "--split").flatMap({ args.count > $0 + 1 ? Int(args[$0 + 1]) : nil }) {
                    let models = [ModelOption.fallback, ModelOption(id: "default", name: "Codex", provider: .codex), ModelOption(id: "gemma4:26b", name: "gemma4:26b", provider: .ollama),
                                  ModelOption(id: "qwen/qwen4-max", name: "Qwen: Qwen4 Max", provider: .openrouter), ModelOption(id: "claude-opus-5-5", name: "Claude Opus 5.5", provider: .claude), ModelOption.fallback]
                    store.sessions = (0..<count).map { n in
                        var s = Session(title: ["Fix the sidebar", "Plan the trip", "Typing game", "Review the diff", "Eagle pantry", "Photo cull"][n % 6], project: "p", folder: NSHomeDirectory(), model: models[n % 6])
                        s.messages = [Message(role: .user, text: "Question \(n + 1)"), Message(role: .agent, text: "Answer \(n + 1) from \(models[n % 6].name). Each pane has its own transcript and model.", by: models[n % 6])]
                        return s
                    }
                    store.panes = store.sessions.map(\.id)
                    store.selected = store.sessions[0].id
                }
                if args.contains("--projects") {
                    // Demo projects, so the sidebar's Projects block can be inspected. Opening one shows its lead chat.
                    let p = store.addProject(name: "MonoClone", folder: NSHomeDirectory() + "/GitHub/monocodeClone", instructions: "Use Swift. Keep answers short.")
                    _ = store.addProject(name: "Eagle pantry", folder: NSHomeDirectory() + "/Projects")
                    if let k = store.sessions.firstIndex(where: { SyncCodec.id($0.id) == p.leadChat }) {
                        store.sessions[k].messages = [Message(role: .user, text: "Add dark mode to the settings page."), Message(role: .agent, text: "I'll split this: one worker builds it, another reviews.")]
                        store.selected = store.sessions[k].id
                        store.workerRuns[store.sessions[k].id] = [WorkerRun(brief: Brief(worker: WorkerKind(id: "existing"), name: "Build", objective: "Add dark mode", output: "", tools: "", boundaries: ""), action: "Edit file Settings.swift"),
                                                                   WorkerRun(brief: Brief(worker: .codex, name: "Review", objective: "Review the change", output: "", tools: "", boundaries: ""), state: .done)]
                    }
                }
                if args.contains("--chat") {
                    var done = Message(role: .agent, text: "Done. The page is at https://example.com/typing-game and the file is `index.html`.\n\n```bash\nopen index.html\n```")
                    done.thinking = "The user wants a typing game, so one HTML file is enough."
                    done.activities = [AgentActivity(id: "1", title: "Search files", detail: "typing", status: "completed"), AgentActivity(id: "2", title: "Edit file", detail: "index.html", status: "completed")]
                    done.stats = "qwen/qwen4 · 900 in · 120 out · $0.0004"
                    store.sessions[0].messages = [Message(role: .user, text: "make me a typing game"), done, Message(role: .user, text: "add a timer"), Message(role: .agent, text: "", done: false)]
                    store.sessions[0].working = true
                    if args.contains("--side") { store.sessions[0].folder = FileManager.default.currentDirectoryPath }
                    store.selected = store.sessions[0].id
                }
            }
            if args.contains("--delivery") {
                var session = Session(title: "Prompt delivery", project: "tmp", folder: NSHomeDirectory(), model: ModelOption.fallback)
                var request = Message(role: .user, text: "Run a command and tell me the output")
                request.systemPrompt = PromptPolicy.quietStart
                var reply = Message(role: .agent, text: "Ran `pwd`. It returned `/tmp`.\n\nNo files changed. Nothing pending.")
                reply.activities = [AgentActivity(id: "compact-preview", title: "Context compacted", detail: "The CLI rebuilt the context with the system prompt.", status: "completed")]
                session.messages = [Message(role: .user, text: "Earlier message"), Message(role: .agent, text: "Earlier reply"), request, reply]
                store.sessions = [session]; store.selected = session.id
            }
            // "--photos <file>" shows how a picture you attach and one in a reply look.
            let photo = args.firstIndex(of: "--photos").flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }
            if let photo {
                let url = URL(fileURLWithPath: photo)
                var session = Session(title: "Pictures", project: "tmp", folder: url.deletingLastPathComponent().path, model: ModelOption.fallback)
                var reply = Message(role: .agent, text: "Here is the phone app after the change:\n\n![iPhone app](\(photo))\n\nThe bottom bar is **symbols only**, and usage shows as rings.")
                reply.activities = [AgentActivity(id: "1", title: "Bash", detail: "xcrun simctl io booted screenshot", status: "completed")]
                session.messages = [Message(role: .user, text: "How does it look on my phone?", attachments: [url]), reply]
                store.sessions = [session]; store.selected = session.id
            }
            // "--order" shows tool calls between the words around them.
            if args.contains("--order") {
                var session = Session(title: "Order", project: "tmp", folder: NSHomeDirectory(), model: ModelOption.fallback)
                session.messages = [Message(role: .user, text: "Do a call, say something, do another. 3 calls."), Message(role: .agent, text: "")]
                for (n, command) in ["date", "uptime", "df -h /"].enumerated() {
                    session.record(AgentActivity(id: "\(n)", title: "Bash", detail: command, status: "completed"))
                    session.messages[1].text += (n == 0 ? "" : "\n\n") + "Call \(n + 1) of 3 is done."
                }
                store.sessions = [session]; store.selected = session.id
            }
            // "--long" opens a long chat, to check that it starts at its end.
            if args.contains("--long") {
                var session = Session(title: "Long chat", project: "tmp", folder: NSHomeDirectory(), model: ModelOption.fallback)
                for n in 1...30 {
                    session.messages.append(Message(role: .user, text: "Question \(n)"))
                    session.messages.append(Message(role: .agent, text: "## Answer \(n)\n\n" + String(repeating: "A line of words that takes some room in the chat. ", count: n % 5 + 3) + "\n\n- one\n- two\n\n```\ncode \(n)\n```" + (n == 30 ? "\n\nTHE END OF THE CHAT" : "")))
                }
                store.sessions = [session]; store.selected = session.id
            }
            let view = NSHostingView(rootView: content.frame(width: width, height: height).preferredColorScheme(.dark))
            view.frame = NSRect(x: 0, y: 0, width: width, height: height)
            // Scrolling only happens inside a window. This one is never put on screen.
            let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            holder.isReleasedWhenClosed = false
            if args.contains("--long") || args.contains("--delivery") || args.contains("--usage-dashboard") { holder.contentView = view }
            view.layoutSubtreeIfNeeded()
            // Pictures load just after the first draw.
            if photo != nil || args.contains("--long") || args.contains("--delivery") { RunLoop.main.run(until: Date().addingTimeInterval(2)); view.layoutSubtreeIfNeeded() }
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Could not allocate offscreen image") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Could not encode preview") }
            do { try png.write(to: URL(fileURLWithPath: args[index + 1])); print("Rendered preview without opening a window.") }
            catch { print(error.localizedDescription) }
            return
        }
        // Any remaining system UI (alerts, sheets, the menu bar) matches the dark app.
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        MonoCloneApp.main()
    }
}
