import AppKit
import CoreGraphics
// usage: swift icon.swift out.png [ios]
// Default: Mac icon (rounded square on transparent). "ios": full-bleed square, no transparency (iOS rounds it itself).
// Design from the original sketch: three solid layers.
//   1. white rounded square (lowest)
//   2. black diagonal half (bottom-right)
let size = 1024
let isIOS = CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "ios"
let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }

let tile = isIOS ? CGRect(x: 0, y: 0, width: 1024, height: 1024) : CGRect(x: 48, y: 48, width: 928, height: 928)
let black = color(0.02, 0.02, 0.025)

// Everything is clipped to the tile.
ctx.saveGState()
if !isIOS { ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 210, cornerHeight: 210, transform: nil)); ctx.clip() }

// Layer 1: white.
ctx.setFillColor(color(1, 1, 1))
ctx.fill(tile)

// Layer 2: black diagonal half, bottom-right, from the top-right corner to the bottom-left corner.
ctx.setFillColor(black)
ctx.move(to: CGPoint(x: tile.maxX, y: tile.maxY))
ctx.addLine(to: CGPoint(x: tile.maxX, y: tile.minY))
ctx.addLine(to: CGPoint(x: tile.minX, y: tile.minY))
ctx.closePath()
ctx.fillPath()

// Layer 3: the blob (outline from the original sketch), centered so the diagonal splits it evenly.
func blobPath() -> CGPath {
    let sk: [(CGFloat, CGFloat)] = [(150,300),(150,250),(175,190),(235,160),(300,170),(335,215),(352,250),(390,285),(440,300),(500,280),(560,250),(630,205),(700,230),(735,290),(730,360),(700,420),(655,455),(630,500),(650,545),(690,600),(720,660),(690,730),(630,760),(570,730),(520,670),(470,610),(420,570),(370,570),(320,600),(260,630),(200,640),(150,600),(140,530),(165,470),(200,430),(215,395),(190,355)]
    let xs = sk.map { $0.0 }, ys = sk.map { $0.1 }
    let cx = (xs.min()! + xs.max()!) / 2, cy = (ys.min()! + ys.max()!) / 2
    let pts = sk.map { CGPoint(x: tile.midX + ($0.0 - cx) * tile.width / 860, y: tile.midY - ($0.1 - cy) * tile.height / 880) }
    let n = pts.count
    // Closed Catmull-Rom spline through the points, as cubic Beziers.
    let path = CGMutablePath()
    path.move(to: pts[0])
    for i in 0..<n {
        let p0 = pts[(i + n - 1) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
        let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 8, y: p1.y + (p2.y - p0.y) / 8)
        let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 8, y: p2.y - (p3.y - p1.y) / 8)
        path.addCurve(to: p2, control1: c1, control2: c2)
    }
    path.closeSubpath()
    return path
}
let blob = blobPath()
let border: CGFloat = 20   // black border thickness around the blob
ctx.setStrokeColor(black); ctx.setLineJoin(.round); ctx.setLineWidth(border * 2)
ctx.addPath(blob); ctx.strokePath()
ctx.setFillColor(color(1, 1, 1))
ctx.addPath(blob); ctx.fillPath()
ctx.restoreGState()

// Faint edge so the white tile reads on light backgrounds.
if !isIOS {
    ctx.setStrokeColor(color(0, 0, 0, 0.18))
    ctx.setLineWidth(3)
    ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 208, cornerHeight: 208, transform: nil))
    ctx.strokePath()
}

let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
