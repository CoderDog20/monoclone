import SwiftUI

/// First-run welcome: three skippable steps that each open the matching Settings page.
/// Shown once; the flag lives in UserDefaults. Hook: `.monoCloneOnboarding(store)` on the root view.
enum Onboarding {
    static let seenKey = "monoclone.onboarding.seen.v2"
    static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool { !defaults.bool(forKey: seenKey) }
    static func markSeen(_ defaults: UserDefaults = .standard) { defaults.set(true, forKey: seenKey) }

    struct Step: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let icon: String
        let page: String
    }

    static let steps: [Step] = [
        Step(id: 1, title: "Choose a look", detail: "Pick a preset for glass, colours and text size. You can change every part later.", icon: "paintpalette", page: "Appearance"),
        Step(id: 2, title: "Add accounts and providers", detail: "Sign in to as many subscriptions as you like, or add a local or cloud model provider.", icon: "person.crop.circle", page: "Accounts"),
        Step(id: 3, title: "Pick a menu layout", detail: "Decide which items appear in each menu. Presets and exports are in Customize.", icon: "list.bullet.rectangle", page: "Customize")
    ]
}

struct OnboardingSheet: View {
    @EnvironmentObject var store: Store
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Welcome to MonoClone").font(.title2.weight(.semibold))
            Text("Three optional steps to make it yours. Each opens its Settings page, and you can skip all of them.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Onboarding.steps) { step in
                HStack(spacing: 12) {
                    Image(systemName: step.icon).font(.title3).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(step.id). \(step.title)").font(.headline)
                        Text(step.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Open") { open(step.page) }
                }
            }
            HStack {
                Spacer()
                Button("Skip") { finish() }.keyboardShortcut(.cancelAction)
                Button("Done") { finish() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func open(_ page: String) {
        finish()
        store.openSettings(page)
    }

    private func finish() {
        Onboarding.markSeen()
        isPresented = false
    }
}

private struct OnboardingModifier: ViewModifier {
    let store: Store
    @State private var show = Onboarding.shouldShow()
    func body(content: Content) -> some View {
        content.sheet(isPresented: $show) { OnboardingSheet(isPresented: $show).environmentObject(store) }
    }
}

extension View {
    /// One-line hook for the root view: shows the first-run sheet once.
    func monoCloneOnboarding(_ store: Store) -> some View { modifier(OnboardingModifier(store: store)) }
}
