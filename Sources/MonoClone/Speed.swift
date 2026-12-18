import Foundation

/// Tokens per second of local models on this Mac, measured from real replies and kept in ~/.monoclone/tps.json.
/// The blue figure is an estimate for running the model fully offline on the iPhone.
enum Speed {
    static var file: URL { URL(fileURLWithPath: NSHomeDirectory() + "/.monoclone/tps.json") }

    static func load() -> [String: Double] {
        guard let data = try? Data(contentsOf: file), let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
        return json.compactMapValues { ($0["tps"] as? NSNumber)?.doubleValue }
    }

    static func record(_ model: String, tps: Double, tokens: Int) {
        guard tokens >= 24, tps > 0 else { return }
        var book = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String: Any]] } ?? [:]
        book[model] = ["tps": (tps * 10).rounded() / 10, "at": Int(Date().timeIntervalSince1970)]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: book, options: [.prettyPrinted]) { try? data.write(to: file, options: .atomic) }
    }

    /// Fully offline on an iPhone with 12 GB of RAM: about half of it minus 1 GB for the app, and roughly 38 GB/s of usable memory speed
    /// (A20 Pro leaks ~100 GB/s at the 0.37 efficiency measured on this Mac). nil when the model would not fit.
    static func phoneEstimate(bytes: Int64) -> Double? {
        let gb = Double(bytes) / 1e9
        guard gb > 0, gb <= 5 else { return nil }
        return 38 / gb
    }
}
