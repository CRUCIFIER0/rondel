// Builds Rondel's app icon from the logo artwork.
//   swift scripts/make_icon.swift Resources/Icon/logo-source.png Resources/Icon
// Writes AppIcon-1024.png (full macOS icon) and logo-roundel.png (just the roundel, transparent).
import AppKit

let args = CommandLine.arguments
let src = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let outDir = URL(fileURLWithPath: args[2])
let S = 1024

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func context() -> CGContext {
    CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func save(_ img: CGImage, _ name: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent(name))
}

// 1. Find the roundel: scan the middle row/column for where the pixels stop matching the backdrop.
let srcCtx = context()
srcCtx.draw(src, in: CGRect(x: 0, y: 0, width: S, height: S))
let px = srcCtx.data!.assumingMemoryBound(to: UInt8.self)
let stride = srcCtx.bytesPerRow
func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
    let o = y * stride + x * 4
    return (Int(px[o]), Int(px[o + 1]), Int(px[o + 2]))
}
let bg = pixel(20, 512)
// The roundel is saturated orange; the backdrop and its shadow are near-grey. Use saturation, not brightness.
func isBackdrop(_ x: Int, _ y: Int) -> Bool {
    let p = pixel(x, y)
    return max(p.0, p.1, p.2) - min(p.0, p.1, p.2) < 70
}
let left = (0..<512).first { !isBackdrop($0, 512) }!
let right = (512..<S).reversed().first { !isBackdrop($0, 512) }!
let top = (0..<512).first { !isBackdrop(512, $0) }!
let bottom = (512..<S).reversed().first { !isBackdrop(512, $0) }!
let center = CGPoint(x: CGFloat(left + right) / 2, y: CGFloat(top + bottom) / 2)
let radius = CGFloat(max(right - left, bottom - top)) / 2
print("roundel: center \(center), radius \(radius), backdrop rgb\(bg)")

// 2. Cut out just the roundel (soft 2px edge), dropping the backdrop and the watermark in the corner.
func roundel() -> CGImage {
    let ctx = context()
    let r = radius + 2
    ctx.addEllipse(in: CGRect(x: center.x - r, y: CGFloat(S) - center.y - r, width: r * 2, height: r * 2))
    ctx.clip()
    ctx.draw(src, in: CGRect(x: 0, y: 0, width: S, height: S))
    return ctx.makeImage()!
}
let cut = roundel()

// 3. Transparent, centred roundel for other uses (onboarding, README).
do {
    let ctx = context()
    let scale = 470 / radius
    let w = CGFloat(S) * scale
    ctx.draw(cut, in: CGRect(x: 512 - center.x * scale, y: 512 - (CGFloat(S) - center.y) * scale, width: w, height: w))
    save(ctx.makeImage()!, "logo-roundel.png")
}

// 4. The macOS icon: 824pt squircle on a 1024 canvas, warm paper backdrop, roundel with a soft shadow.
func squircle(_ r: CGRect) -> CGPath {
    let p = CGMutablePath(), n = 5.0
    for i in 0...720 {
        let t = Double(i) / 720 * 2 * .pi, c = cos(t), s = sin(t)
        let pt = CGPoint(x: r.midX + r.width / 2 * CGFloat(copysign(pow(abs(c), 2 / n), c)),
                         y: r.midY + r.height / 2 * CGFloat(copysign(pow(abs(s), 2 / n), s)))
        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
    }
    p.closeSubpath()
    return p
}
let ctx = context()
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = squircle(body)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0x000000, 0.28))
ctx.addPath(shape); ctx.setFillColor(rgb(0xF7F5F0)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                   colors: [rgb(0xFFFEFB), rgb(0xF4F1EA), rgb(0xE9E5DC)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
// roundel ≈ 76% of the squircle, nudged up a touch so the shadow sits visually centred
let target: CGFloat = 312            // radius in the final icon
let scale = target / radius
let cx: CGFloat = 512, cy: CGFloat = 524
let rect = CGRect(x: cx - center.x * scale, y: cy - (CGFloat(S) - center.y) * scale, width: CGFloat(S) * scale, height: CGFloat(S) * scale)
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: rgb(0x7C2D12, 0.30))
ctx.draw(cut, in: rect)
ctx.restoreGState()
ctx.addPath(shape); ctx.setStrokeColor(rgb(0xFFFFFF, 0.6)); ctx.setLineWidth(2.5); ctx.strokePath()
save(ctx.makeImage()!, "AppIcon-1024.png")
print("wrote AppIcon-1024.png and logo-roundel.png")
