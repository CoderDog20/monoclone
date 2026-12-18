import SwiftUI

@main
struct MonoClonePhoneApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store).preferredColorScheme(.dark)
                .task {
                    #if DEBUG
                    // Test hook for the simulator only: connect to a throwaway local server.
                    if let t = ProcessInfo.processInfo.environment["MC_TOKEN"], let u = ProcessInfo.processInfo.environment["MC_URL"] { _ = await store.connect(url: u, token: t) }
                    #endif
                    store.resume(); await store.loadMeta(); await store.sync()
                    #if DEBUG
                    if let id = ProcessInfo.processInfo.environment["MC_SELECT"] {
                        store.open(id)
                        #if targetEnvironment(simulator)
                        if ProcessInfo.processInfo.environment["MC_WORKING"] != nil { store.running.insert(id) }
                        if ProcessInfo.processInfo.environment["MC_NEW_DRAFT"] != nil { store.newChat() }
                        if ProcessInfo.processInfo.environment["MC_PREFS_TEST"] != nil {
                            store.prefs.prompts = Prompts(subscription: "STALE MUST NOT UPLOAD", local: "stale", cloud: "STALE MUST NOT UPLOAD")
                            store.toggleFav(store.model)
                        }
                        #endif
                    }
                    #endif
                }
                .task(id: phase) {
                    while phase == .active && !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if !Task.isCancelled { await store.refreshPrefs(); await store.sync() }
                    }
                }
                .onChange(of: phase) { _, p in
                    if p == .active {
                        store.resume()
                        Task { await store.sync(); await store.loadMeta() }
                    } else {
                        store.persist()
                        if p == .background { store.keepRepliesConnectedInBackground() }
                    }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Group { if store.authed { MainView() } else { LoginView() } }
            .background(T.bg.ignoresSafeArea()).foregroundStyle(T.text).tint(T.accent)
    }
}

struct LoginView: View {
    @EnvironmentObject var store: Store
    @State private var url = UserDefaults.standard.string(forKey: "serverURL") ?? API.defaultBase
    @State private var token = ""
    @State private var busy = false
    @State private var failed = false
    var body: some View {
        GeometryReader { geo in
        ZStack {
            T.bg.ignoresSafeArea()
            ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Spacer(minLength: 0)
                HStack(spacing: 10) { ProviderBadge(provider: .claude, size: 28); Text("MonoClone").font(.system(size: 26, weight: .semibold)) }
                if let why = store.signedOutReason {
                    Label(why, systemImage: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(Color.yellow).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isStaticText)
                }
                Text("Connect to your server. Tailscale must be on.").font(.system(size: 14)).foregroundStyle(T.dim)
                TextField("Server address", text: $url).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).font(.system(size: 15))
                    .padding(12).frame(minHeight: 44).background(RoundedRectangle(cornerRadius: 10).fill(T.panel)).overlay(RoundedRectangle(cornerRadius: 10).stroke(T.line))
                SecureField("Access token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(size: 15))
                    .padding(12).frame(minHeight: 44).background(RoundedRectangle(cornerRadius: 10).fill(T.panel)).overlay(RoundedRectangle(cornerRadius: 10).stroke(T.line))
                if failed { Text("Could not connect. Check Tailscale, the address and the token.").font(.system(size: 12)).foregroundStyle(T.del) }
                Button {
                    busy = true; failed = false
                    Task { failed = !(await store.connect(url: url, token: token)); busy = false }
                } label: { Text(busy ? "Connecting..." : "Connect").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44).background(RoundedRectangle(cornerRadius: 10).fill(T.accent)).foregroundStyle(Color.black) }
                    .buttonStyle(.plain).disabled(busy || token.isEmpty).opacity(token.isEmpty ? 0.5 : 1)
                Spacer(minLength: 0)
            }.padding(24).foregroundStyle(T.text).frame(minHeight: geo.size.height)
            }.scrollDismissesKeyboard(.interactively)
        }
        }
    }
}
