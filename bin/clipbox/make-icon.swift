// ClipBox のアプリアイコン (.iconset) を描き出す。build.sh から呼ぶ。
//   使い方: swift make-icon.swift <出力先.iconset>
// 重ねた履歴のカードの上に、クリップの付いたボードを置いた絵。
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func withShadow(_ alpha: CGFloat, offset: CGFloat, blur: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    s.shadowColor = NSColor.black.withAlphaComponent(alpha)
    s.shadowOffset = NSSize(width: 0, height: -offset)
    s.shadowBlurRadius = blur
    s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// 中心 (cx, cy) を軸に回して描く
func rotated(_ degrees: CGFloat, around center: NSPoint, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform()
    t.translateX(by: center.x, yBy: center.y)
    t.rotate(byDegrees: degrees)
    t.translateX(by: -center.x, yBy: -center.y)
    t.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// 1024x1024 の座標で描く
func drawIcon() {
    // macOS のアイコングリッドに合わせ、外周に余白を取った角丸の板
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let plate = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    withShadow(0.35, offset: 12, blur: 24) {
        NSColor.black.setFill()
        plate.fill()
    }
    NSGraphicsContext.saveGraphicsState()
    plate.addClip()
    NSGradient(colors: [
        NSColor(red: 0.13, green: 0.78, blue: 0.70, alpha: 1),
        NSColor(red: 0.12, green: 0.45, blue: 0.85, alpha: 1),
    ])!.draw(in: body, angle: -90)

    let center = NSPoint(x: 512, y: 480)
    let board = NSRect(x: 292, y: 200, width: 440, height: 560)

    // 後ろに重なった履歴のカード
    for (angle, alpha) in [(CGFloat(-14), CGFloat(0.45)), (CGFloat(-7), CGFloat(0.7))] {
        rotated(angle, around: center) {
            withShadow(0.18, offset: 8, blur: 18) {
                NSColor.white.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: board, xRadius: 48, yRadius: 48).fill()
            }
        }
    }

    // 手前のボード
    withShadow(0.28, offset: 14, blur: 28) {
        NSColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1).setFill()
        NSBezierPath(roundedRect: board, xRadius: 48, yRadius: 48).fill()
    }

    // 文字の行。2 行目だけ選んだ色にする
    let lineX = board.minX + 70
    let widths: [CGFloat] = [300, 250, 280, 190]
    for (i, w) in widths.enumerated() {
        let y = board.maxY - 210 - CGFloat(i) * 92
        if i == 1 {
            NSColor(red: 0.12, green: 0.45, blue: 0.85, alpha: 0.16).setFill()
            NSBezierPath(roundedRect: NSRect(x: board.minX + 36, y: y - 26, width: board.width - 72, height: 82),
                         xRadius: 22, yRadius: 22).fill()
            NSColor(red: 0.12, green: 0.45, blue: 0.85, alpha: 1).setFill()
        } else {
            NSColor(white: 0.80, alpha: 1).setFill()
        }
        NSBezierPath(roundedRect: NSRect(x: lineX, y: y, width: w, height: 30), xRadius: 15, yRadius: 15).fill()
    }

    // 上のクリップ
    let clip = NSRect(x: 402, y: board.maxY - 70, width: 220, height: 120)
    withShadow(0.3, offset: 6, blur: 12) {
        NSGradient(colors: [NSColor(white: 0.36, alpha: 1), NSColor(white: 0.22, alpha: 1)])!
            .draw(in: NSBezierPath(roundedRect: clip, xRadius: 36, yRadius: 36), angle: -90)
    }
    NSColor(red: 0.13, green: 0.62, blue: 0.78, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 512 - 26, y: clip.maxY - 72, width: 52, height: 52)).fill()

    NSGraphicsContext.restoreGraphicsState()
}

let sizes: [(name: String, px: Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
    ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
    ("512x512", 512), ("512x512@2x", 1024),
]
for (name, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let scale = CGFloat(px) / 1024
    let t = NSAffineTransform()
    t.scale(by: scale)
    t.concat()
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(name).png"))
}
