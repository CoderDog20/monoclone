import SwiftUI

/// The OpenRouter list: tick the cloud models you want in the model picker. Claude, Codex and
/// local models are always listed, so only cloud models need choosing.
struct CloudModelChooser: View {
    @EnvironmentObject var store: Store
    @State private var search = ""
    @State private var selectedOnly = false
    @State private var freeOnly = false
    @State private var customID = ""

    /// Every word must appear in the name or id, in any order.
    static func matches(_ model: ModelOption, _ search: String) -> Bool {
        let text = (model.name + " " + model.id).lowercased()
        return search.lowercased().split(separator: " ").allSatisfy { text.contains($0) }
    }
    static func list(_ models: [ModelOption], search: String, only: ((ModelOption) -> Bool)? = nil) -> [ModelOption] {
        models.filter { $0.provider == .openrouter && matches($0, search) && (only?($0) ?? true) }
    }

    private var validID: Bool {
        let id = customID.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count >= 2 && !parts.contains(where: { $0.isEmpty }) && !id.contains(where: { $0.isWhitespace })
    }
    var body: some View {
        let shown = Self.list(store.models, search: search, only: { m in (!selectedOnly || store.isEnabled(m)) && (!freeOnly || (store.prices[m.id].map { $0.input <= 0 && $0.output <= 0 } ?? false)) })
        let ticked = Self.list(store.models, search: "", only: { store.isEnabled($0) }).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(T.faint)
                TextField("Search cloud models", text: $search).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(T.text)
            }.padding(.horizontal, 10).frame(height: 32).background(RoundedRectangle(cornerRadius: 7).fill(T.raised))
            HStack(spacing: 8) {
                Text("\(ticked) in your list. Prices are US dollars per 1M tokens, in / out.").font(.system(size: 11)).foregroundStyle(T.dim)
                Spacer()
                button(selectedOnly ? "checkmark.square.fill" : "square", "Selected only") { selectedOnly.toggle() }
                button(freeOnly ? "checkmark.square.fill" : "square", "Free only") { freeOnly.toggle() }
                button("arrow.clockwise", "Refresh list") { Task { await store.refreshModels(.openrouter) } }
            }
            LazyVStack(spacing: 2) {
                ForEach(shown) { model in row(model) }
            }
            if shown.isEmpty {
                Text(selectedOnly ? "Nothing ticked yet." : "No matching cloud models. Refresh the list, or add one by its exact ID below.")
                    .font(.system(size: 12)).foregroundStyle(T.dim).padding(.vertical, 8)
            }
            HStack(spacing: 8) {
                TextField("Add by exact ID, like openai/gpt-5", text: $customID).textFieldStyle(.plain)
                    .font(.system(size: 12)).foregroundStyle(T.text).padding(.horizontal, 9).frame(height: 30).background(RoundedRectangle(cornerRadius: 7).fill(T.raised))
                button("plus", "Add") {
                    let id = customID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard validID else { return }
                    store.addCustomModel(ModelOption(id: id, name: id, provider: .openrouter)); customID = ""
                }.disabled(!validID)
            }
            if !customID.isEmpty && !validID {
                Text("Enter a model ID in provider/model format.").font(.caption).foregroundStyle(T.dim)
            }
        }
    }

    private func button(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 10)); Text(title).font(.system(size: 11, weight: .medium)) }
                .foregroundStyle(T.text).padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(T.raised))
        }.buttonStyle(.plain)
    }

    private func row(_ model: ModelOption) -> some View {
        let on = store.isEnabled(model)
        return Button { store.setEnabled(model, !on) } label: {
            HStack(spacing: 9) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(on ? T.cloud : T.faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).font(.system(size: 12.5)).foregroundStyle(T.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    let f = store.facts(model)
                    Text([f.size(model.id), f.quant, (f.ctx ?? 0) > 0 ? ModelFacts.ctxText(f.ctx!) + " ctx" : nil, model.id].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.system(size: 10)).foregroundStyle(T.faint).lineLimit(1)
                }
                Spacer(minLength: 6)
                CapabilityTags(model: model)
                if let price = store.prices[model.id] {
                    Text("\(price.inText) / \(price.outText)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(T.cloud.opacity(0.9))
                }
            }.padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 42)
                .background(RoundedRectangle(cornerRadius: 7).fill(T.cloud.opacity(on ? 0.1 : 0.04))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// The chooser as a popup over whatever you were doing.
struct CloudChooserSheet: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose cloud models").font(.system(size: 17, weight: .semibold)).foregroundStyle(T.text)
                Spacer()
                Button("Done") { store.showCloudChooser = false }.keyboardShortcut(.defaultAction)
            }
            ScrollView { CloudModelChooser() }
        }.padding(18).sheetSize(width: 640, height: 560).background(T.panel).preferredColorScheme(.dark)
    }
}
