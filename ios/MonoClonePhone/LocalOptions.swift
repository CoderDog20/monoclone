import SwiftUI

/// Settings for local models, kept on this phone. A setting that is not stored is "Default": nothing is sent for it.
/// The server checks and clamps them again (OPTION_LIMITS in server.py).
enum LocalOptions {
    static let key = "ollama.options"

    struct Setting: Identifiable {
        let id: String
        let title: String
        let help: String
        /// The slider stops, lowest first.
        let values: [Double]
        /// Where the slider starts when you switch away from Default.
        let start: Double
        let whole: Bool
        // Repeat penalty is shown as 0 to 1; what is stored and sent is Ollama's scale, where 1 is off.
        func text(_ v: Double) -> String { whole ? Int(v).formatted() : String(format: "%.2f", id == "repeat_penalty" ? v - 1 : v) }
    }

    private static func steps(_ low: Int, _ high: Int, per: Double) -> [Double] { (low...high).map { Double($0) / per } }

    static let all: [Setting] = [
        Setting(id: "keep_loaded_minutes", title: "Keep loaded (minutes)", help: "Time to keep the model in memory after a reply. 0 unloads it.", values: [0, 1, 5, 10, 15, 30, 45, 60], start: 30, whole: true),
        Setting(id: "temperature", title: "Temperature", help: "Higher is more varied, lower is more predictable.", values: steps(0, 40, per: 20), start: 0.8, whole: false),
        Setting(id: "top_p", title: "Top P", help: "Picks only from the likeliest words adding up to this share.", values: steps(1, 20, per: 20), start: 0.9, whole: false),
        Setting(id: "top_k", title: "Top K", help: "Picks only from this many of the likeliest words.", values: steps(1, 200, per: 1), start: 40, whole: true),
        Setting(id: "min_p", title: "Min P", help: "Drops words far less likely than the best one.", values: steps(0, 50, per: 100), start: 0.05, whole: false),
        Setting(id: "num_predict", title: "Max response length", help: "Most tokens in one reply, thinking included.", values: [128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768], start: 2048, whole: true),
        Setting(id: "num_ctx", title: "Context length", help: "Tokens of chat it can see. More uses more memory.", values: [2048, 4096, 8192, 16384, 32768, 65536, 131072], start: 8192, whole: true),
        Setting(id: "think_budget", title: "Thinking limit", help: "Where thinking starts to be punished. The longer it goes past this, the more likely it is stopped and made to answer. 0 is off.", values: [0, 250, 500, 1000, 1500, 2000, 3000, 4000, 8000], start: 1000, whole: true),
        Setting(id: "answer_limit", title: "Answer limit", help: "Where long replies start to be punished. The longer it goes past this, the more likely it is cut off with a note. 0 is off.", values: [0, 200, 400, 700, 1000, 1500, 2000, 3000, 4000], start: 700, whole: true),
        Setting(id: "repeat_penalty", title: "Repeat penalty", help: "Higher punishes repeating harder. 0 is off.", values: steps(20, 40, per: 20), start: 1.1, whole: false),
    ]

    static func decode(_ data: Data) -> [String: Double] { (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:] }
    static func encode(_ values: [String: Double]) -> Data { (try? JSONEncoder().encode(values)) ?? Data() }

    /// The "options" object for a chat request. Empty when everything is Default.
    static func request() -> [String: Any] {
        let saved = decode(UserDefaults.standard.data(forKey: key) ?? Data())
        var out: [String: Any] = [:]
        for s in all { if let v = saved[s.id] { out[s.id] = s.whole ? Int(v) as Any : v as Any } }
        return out
    }
}

/// A page inside Settings (with Back), or its own sheet from the composer (with Done).
struct LocalOptionsPage: View {
    var back: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage(LocalOptions.key) private var data = Data()
    private var values: [String: Double] { LocalOptions.decode(data) }

    private func set(_ id: String, _ v: Double?) { var all = values; all[id] = v; data = LocalOptions.encode(all) }

    var body: some View {
        SheetFrame(title: "Local model settings", trailing: back == nil ? AnyView(Button("Done") { dismiss() }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent)) : nil,
                   leading: back.map { back in AnyView(Button { back() } label: { HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)); Text("Back") }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).backTarget() }.buttonStyle(.plain)) }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("For local models only, in chats sent from this phone. Default leaves the choice to your server and the model.")
                        .font(.system(size: 12)).foregroundStyle(T.dim)
                    ForEach(LocalOptions.all) { row($0) }
                    Button { data = Data() } label: {
                        Text("Reset all").font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                            .glassShape(Capsule(), interactive: true, fallback: T.raised).foregroundStyle(values.isEmpty ? T.faint : T.text)
                    }.buttonStyle(.plain).disabled(values.isEmpty)
                }.padding(16)
            }
        }
    }

    private func row(_ s: LocalOptions.Setting) -> some View {
        let value = values[s.id]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(s.title).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let value { Text(s.text(value)).font(.system(size: 13).monospacedDigit()).foregroundStyle(T.accent) }
                else { Text("Default").font(.system(size: 13)).foregroundStyle(T.faint) }
            }
            Text(s.help).font(.system(size: 12)).foregroundStyle(T.faint).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 2) {
                segment("Default", on: value == nil) { set(s.id, nil) }
                segment("Custom", on: value != nil) { if value == nil { set(s.id, s.start) } }
            }.padding(2).glassWell(10)
            if let value {
                // The slider moves over the list of stops, so the long ones (context length) stay easy to hit.
                let index = s.values.indices.min { abs(s.values[$0] - value) < abs(s.values[$1] - value) } ?? 0
                Slider(value: Binding(get: { Double(index) }, set: { set(s.id, s.values[Int($0.rounded())]) }), in: 0...Double(s.values.count - 1), step: 1) { Text(s.title) }
                    .tint(T.toggle).accessibilityValue(s.text(value))
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }

    private func segment(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity).frame(minHeight: 44)
                .foregroundStyle(on ? T.text : T.dim).background(RoundedRectangle(cornerRadius: 6).fill(on ? T.selected : .clear))
        }.buttonStyle(.plain).contentShape(Rectangle()).accessibilityAddTraits(on ? .isSelected : [])
    }
}
