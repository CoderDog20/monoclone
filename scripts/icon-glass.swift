import AppKit

// Run from the repository root: swift scripts/icon-glass.swift
// Use the same 824-unit artwork inside the Mac margin and edge-to-edge on iOS.
for platform in ["mac", "ios"] {
    let mac = platform == "mac"
    let base = "icon-\(platform)"
    let transform = mac ? "translate(100 100)" : "scale(1.2427184466)"
    let radius = mac ? 185 : 0
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
      <defs>
        <linearGradient id="slate" x2="0%" y2="100%">
          <stop stop-color="#283343"/><stop offset="1" stop-color="#10151f"/>
        </linearGradient>
        <radialGradient id="light" cx="23%" cy="0%" r="81%">
          <stop stop-color="#c4ddff" stop-opacity=".13"/><stop offset="1" stop-color="#b2ceff" stop-opacity="0"/>
        </radialGradient>
        <linearGradient id="rim" x2="15%" y2="100%">
          <stop stop-color="#ffffff" stop-opacity=".42"/><stop offset=".55" stop-color="#b2d3ff" stop-opacity=".04"/>
          <stop offset="1" stop-color="#b2d3ff" stop-opacity=".15"/>
        </linearGradient>
        <linearGradient id="pearl" x2="25%" y2="100%">
          <stop stop-color="#ffffff"/><stop offset="1" stop-color="#c4e5ff"/>
        </linearGradient>
        <linearGradient id="fold" x1="0%" y1="0%" x2="100%" y2="45%">
          <stop stop-color="#d5edff"/><stop offset="1" stop-color="#779bc4"/>
        </linearGradient>
      </defs>
      <g transform="\(transform)">
        <rect width="824" height="824" rx="\(radius)" fill="url(#slate)"/>
        <rect width="824" height="824" rx="\(radius)" fill="url(#light)"/>
        \(mac ? #"<rect x="2" y="2" width="820" height="820" rx="183" fill="none" stroke="url(#rim)" stroke-width="4"/>"# : "")
        <g fill="none" stroke-width="112" stroke-linecap="round" stroke-linejoin="round">
          <path d="M162 578 L290 258 L412 492 L534 258 L662 578" stroke="#050b15" stroke-opacity=".34" transform="translate(0 10)"/>
          <path d="M534 258 L662 578" stroke="url(#fold)"/>
          <path d="M290 258 L412 492" stroke="url(#fold)"/>
          <path d="M162 578 L290 258 M412 492 L534 258" stroke="url(#pearl)"/>
        </g>
      </g>
    </svg>
    """
    let data = Data(svg.utf8)
    try data.write(to: URL(fileURLWithPath: "scripts/icon-src/\(base).svg"))
    let image = NSImage(data: data)!
    let alpha: CGImageAlphaInfo = mac ? .premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
        bytesPerRow: 4096, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
    NSGraphicsContext.restoreGraphicsState()
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "scripts/\(base)-1024.png"))
}
