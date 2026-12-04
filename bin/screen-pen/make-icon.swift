// ScreenPen のアプリアイコン (.iconset) を描き出す。build.sh から呼ぶ。
//   使い方: swift make-icon.swift <出力先.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

/// 1024x1024 の座標で描く
func drawIcon() {
    // macOS のアイコングリッドに合わせ、外周に余白を取った角丸の板
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let plate = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 24
    shadow.set()
    NSColor.black.setFill()
    plate.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    plate.addClip()
    NSGradient(colors: [
        NSColor(red: 0.30, green: 0.42, blue: 1.00, alpha: 1),
        NSColor(red: 0.50, green: 0.25, blue: 0.95, alpha: 1),
    ])!.draw(in: body, angle: -90)

    // 赤いペンの書き込み
    let scribble = NSBezierPath()
    scribble.move(to: NSPoint(x: 180, y: 330))
    scribble.curve(to: NSPoint(x: 370, y: 300), controlPoint1: NSPoint(x: 225, y: 420), controlPoint2: NSPoint(x: 315, y: 230))
    scribble.curve(to: NSPoint(x: 530, y: 330), controlPoint1: NSPoint(x: 425, y: 370), controlPoint2: NSPoint(x: 475, y: 380))
    scribble.lineWidth = 46
    scribble.lineCapStyle = .round
    scribble.lineJoinStyle = .round
    NSColor(red: 1.0, green: 0.32, blue: 0.32, alpha: 1).setStroke()
    scribble.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // 鉛筆。先端を書き込みの終わりに置き、右上へ伸ばす (ローカル座標では先端が原点、軸が +y)
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform()
    t.translateX(by: 530, yBy: 330)
    t.rotate(byDegrees: -42)
    t.concat()
    let s = NSShadow()
    s.shadowColor = NSColor.black.withAlphaComponent(0.3)
    s.shadowOffset = NSSize(width: 10, height: -10)
    s.shadowBlurRadius = 20
    s.set()

    let w: CGFloat = 120
    let tipLength: CGFloat = 120
    let bodyLength: CGFloat = 240
    // 先端の木の部分
    let wood = NSBezierPath()
    wood.move(to: .zero)
    wood.line(to: NSPoint(x: -w / 2, y: tipLength))
    wood.line(to: NSPoint(x: w / 2, y: tipLength))
    wood.close()
    NSColor(red: 1.0, green: 0.86, blue: 0.66, alpha: 1).setFill()
    wood.fill()
    NSGraphicsContext.current?.saveGraphicsState()
    NSShadow().set()
    // 芯 (書き込みと同じ赤)
    let lead = NSBezierPath()
    lead.move(to: .zero)
    lead.line(to: NSPoint(x: -w / 2 * 0.36, y: tipLength * 0.36))
    lead.line(to: NSPoint(x: w / 2 * 0.36, y: tipLength * 0.36))
    lead.close()
    NSColor(red: 1.0, green: 0.32, blue: 0.32, alpha: 1).setFill()
    lead.fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    // 軸
    let shaft = NSBezierPath(rect: NSRect(x: -w / 2, y: tipLength, width: w, height: bodyLength))
    NSColor.white.setFill()
    shaft.fill()
    NSGraphicsContext.current?.saveGraphicsState()
    NSShadow().set()
    // 軸の陰影
    NSColor(white: 0.86, alpha: 1).setFill()
    NSRect(x: w / 6, y: tipLength, width: w / 3, height: bodyLength).fill()
    // 消しゴム側の金具と消しゴム
    NSColor(white: 0.75, alpha: 1).setFill()
    NSRect(x: -w / 2, y: tipLength + bodyLength, width: w, height: 40).fill()
    NSColor(red: 1.0, green: 0.62, blue: 0.70, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: -w / 2, y: tipLength + bodyLength + 30, width: w, height: 80), xRadius: 24, yRadius: 24).fill()
    NSColor(white: 0.75, alpha: 1).setFill()
    NSRect(x: -w / 2, y: tipLength + bodyLength, width: w, height: 40).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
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
