import SwiftUI

/// Pixel mascots drawn from string bitmaps ("#" = filled). Own designs.
/// `body` is the top rows; `legsA` / `legsB` are the two running frames (bottom rows).
struct Mascot: Identifiable {
    let id: Int
    let name: String
    let body: [String]
    let legsA: [String]
    let legsB: [String]

    func rows(_ frame: Int) -> [String] { body + (frame == 0 ? legsA : legsB) }

    static let all: [Mascot] = [
        Mascot(id: 0, name: "Dino",
               body: ["......####", "......#.##", "......####", "#....#####", "##########", ".########."],
               legsA: [".##....##.", ".#.....#.."], legsB: ["..##.##...", "..#...#..."]),
        Mascot(id: 1, name: "Invader",
               body: ["..#....#..", "...#..#...", "..######..", ".##.##.##.", "##########", "#.######.#"],
               legsA: ["#.#....#.#", "...##.##.."], legsB: ["..#....#..", ".#.#..#.#."]),
        Mascot(id: 2, name: "Cat",
               body: ["#.#....#.#", "#######.#.", "#.###.#.#.", "#######.#.", "..#######.", "..#######."],
               legsA: ["..##...##.", "..#....#.."], legsB: ["...##.##..", "...#...#.."]),
        Mascot(id: 3, name: "Ghost",
               body: ["...####...", "..######..", ".##.##.##.", ".########.", ".########.", ".########."],
               legsA: [".#.##.##.#", ".#..#..#.."], legsB: ["..##.##.#.", "..#..#..#."]),
        Mascot(id: 4, name: "Robot",
               body: ["....##....", "..######..", "..##.#.#..", "..######..", ".########.", ".#.####.#."],
               legsA: ["...#..#...", "..##..##.."], legsB: ["...#..#...", "...##.##.."]),
        Mascot(id: 5, name: "Bunny",
               body: ["..#...#...", "..#...#...", "..#####...", "..#.#.#...", "#########.", ".########."],
               legsA: ["..##..##..", "..#....#.."], legsB: ["...##.##..", "...#...#.."]),
        Mascot(id: 6, name: "Bird",
               body: ["....###...", "...#.###..", "...#####>.", "#.#####...", "########..", ".######..."],
               legsA: ["..#..#....", "..##.##..."], legsB: ["...#.#....", "...##.#..."]),
        Mascot(id: 7, name: "Alien",
               body: [".########.", "##########", "##.####.##", "##########", "..#.##.#..", ".#..##..#."],
               legsA: ["#........#", ".#......#."], legsB: [".#......#.", "#........#"]),
        Mascot(id: 8, name: "Skull",
               body: [".########.", "##########", "##..##..##", "##########", "..#.##.#..", "..######.."],
               legsA: ["..#.##.#..", "...#..#..."], legsB: ["..#.##.#..", "..#....#.."]),
        Mascot(id: 9, name: "Crab",
               body: ["#........#", ".#..##..#.", "..######..", ".##.##.##.", "##########", "#.######.#"],
               legsA: ["#.#....#.#", ".#......#."], legsB: ["..#....#..", "#........#"]),
    ]
    static func at(_ i: Int) -> Mascot { all[min(max(i, 0), all.count - 1)] }
}

let logoColors: [Color] = [
    Color(red: 0.91, green: 0.45, blue: 0.27), Color(red: 0.93, green: 0.35, blue: 0.35),
    Color(red: 0.93, green: 0.62, blue: 0.2), Color(red: 0.9, green: 0.8, blue: 0.3),
    Color(red: 0.35, green: 0.8, blue: 0.5), Color(red: 0.25, green: 0.75, blue: 0.75),
    Color(red: 0.35, green: 0.6, blue: 0.95), Color(red: 0.5, green: 0.45, blue: 0.95),
    Color(red: 0.8, green: 0.45, blue: 0.9), Color(white: 0.85),
]

struct MascotView: View {
    let mascot: Mascot
    var color: Color
    var size: CGFloat = 20          // rendered height
    var frame = 0
    /// Settings previews show the mascot even when the user has hidden it elsewhere.
    var always = false
    var body: some View {
        if always || AppearanceStore.shared.config.showMascot { sprite }
    }
    private var sprite: some View {
        let rows = mascot.rows(frame)
        let cols = rows.map(\.count).max() ?? 10
        let cell = size / CGFloat(rows.count)
        return Canvas { ctx, _ in
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch != "." {
                    ctx.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell + 0.2, height: cell + 0.2)),
                             with: .color(color))
                }
            }
        }
        .frame(width: cell * CGFloat(cols), height: size)
    }
}

/// The ten-column sprite uses two-point pixels. Both walking frames end at row eight.
struct MascotStep {
    static let width: CGFloat = 20
    let x: CGFloat
    let right: Bool
    let frame: Int

    init(seconds: Double, width: CGFloat) {
        let distance = max(0, width - Self.width)
        let duration = distance / 60
        let leg = duration + 0.35
        let phase = max(0, seconds).truncatingRemainder(dividingBy: 2 * leg)
        right = phase < leg
        let time = right ? phase : phase - leg
        let offset = min(distance, time * 60)
        x = right ? offset : distance - offset
        frame = time < duration ? Int(time * 7) % 2 : 0
    }
}

struct RunningMascot: View {
    @EnvironmentObject var store: Store
    @Environment(\.workspaceLiveResize) private var liveResizing
    @ObservedObject private var activity = AppActivity.shared
    @State private var start = Date()
    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= MascotStep.width {
                TimelineView(.animation(minimumInterval: Ticking.mascotInterval, paused: liveResizing || !activity.awake)) { tick in
                    let step = MascotStep(seconds: tick.date.timeIntervalSince(start), width: geo.size.width)
                    let mascot = Mascot.at(store.mascot)
                    MascotView(mascot: mascot, color: store.logoColor, size: 16, frame: step.frame)
                        .scaleEffect(x: step.right == (mascot.id != 2) ? 1 : -1, y: 1)
                        .offset(x: step.x)
                }
            }
        }
        .frame(maxWidth: .infinity).frame(height: 16).clipped()
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
