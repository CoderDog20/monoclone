import SwiftUI
import AppKit

/// Repositories for the composer's folder menu and sidebar groups.
enum HomeRepos {
    static var root: String { NSHomeDirectory() + "/GitHub" }
    struct Repo: Identifiable, Equatable { let name: String; let path: String; let modified: Date; var id: String { path } }

    /// Newest first. A repo's time is the latest of its .git/HEAD, .git/index and the folder itself.
    static func recent(limit: Int = 6, root: String = HomeRepos.root) -> [Repo] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: root)) ?? []
        var repos: [Repo] = []
        for name in names where !name.hasPrefix(".") {
            let path = root + "/" + name
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path + "/.git", isDirectory: &isDir) else { continue }
            let dates = [path, path + "/.git/HEAD", path + "/.git/index"].compactMap {
                (try? fm.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
            }
            repos.append(Repo(name: name, path: path, modified: dates.max() ?? .distantPast))
        }
        return Array(repos.sorted { $0.modified > $1.modified }.prefix(limit))
    }

    /// Sidebar section: the repo folder name for anything under ~/GitHub, otherwise "Scratch".
    static func group(for folder: String, root: String = HomeRepos.root) -> String {
        let prefix = root + "/"
        guard folder.hasPrefix(prefix) else { return "Scratch" }
        let name = folder.dropFirst(prefix.count).split(separator: "/").first.map(String.init) ?? ""
        return name.isEmpty ? "Scratch" : name
    }
}

/// Neutral glass notice shown while something is dragged over the chat area.
struct DropVeil: View {
    let text: String
    let icon: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.12)
            Label(text, systemImage: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(T.text)
                .padding(.horizontal, 28).padding(.vertical, 22)
                .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        }
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}
