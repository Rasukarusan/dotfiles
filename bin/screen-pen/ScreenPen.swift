// ScreenPen: メニューバー常駐の画面ペン。
//   Option を押して離す: ペンモードの ON/OFF。ON の間はドラッグで描け、描いてクリックを離すと OFF になる。
//   Shift+Option を押して離す: スクショ付きのペンモード。もう一度 Option で OFF にすると、描いた画面のスクショを保存し、クリップボードにも入れる。
//   Option を 2 回: 描き終えても OFF にならず、Option か Esc を押すまで線が残る。
//   Esc: スクショを撮らずに OFF。
import AppKit
import ScreenCaptureKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - 設定

enum Settings {
    static let colors: [(name: String, color: NSColor)] = [
        ("赤", .systemRed), ("青", .systemBlue), ("緑", .systemGreen),
        ("黄", .systemYellow), ("白", .white), ("黒", .black),
    ]
    static let widths: [(name: String, width: CGFloat)] = [("細", 3), ("中", 6), ("太", 12)]

    private static let d = UserDefaults.standard

    static var colorIndex: Int {
        get { min(d.integer(forKey: "colorIndex"), colors.count - 1) }
        set { d.set(newValue, forKey: "colorIndex") }
    }
    static var widthIndex: Int {
        get { d.object(forKey: "widthIndex") == nil ? 1 : min(d.integer(forKey: "widthIndex"), widths.count - 1) }
        set { d.set(newValue, forKey: "widthIndex") }
    }
    static var clearOnRelease: Bool {
        get { d.object(forKey: "clearOnRelease") == nil ? true : d.bool(forKey: "clearOnRelease") }
        set { d.set(newValue, forKey: "clearOnRelease") }
    }
    static var enabled: Bool {
        get { d.object(forKey: "enabled") == nil ? true : d.bool(forKey: "enabled") }
        set { d.set(newValue, forKey: "enabled") }
    }
    static var color: NSColor { colors[colorIndex].color }
    static var width: CGFloat { widths[widthIndex].width }

    /// macOS のスクショの保存先 (未設定ならデスクトップ)
    static var saveDirectory: URL {
        if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let url = URL(fileURLWithPath: (loc as NSString).expandingTildeInPath, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { return url }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
}

// MARK: - 線

struct Stroke {
    var points: [CGPoint]
    var color: NSColor
    var width: CGFloat
}

func strokePath(_ pts: [CGPoint]) -> CGPath {
    let p = CGMutablePath()
    guard let first = pts.first else { return p }
    p.move(to: first)
    if pts.count < 3 {
        p.addLine(to: pts.last!)
        return p
    }
    for i in 1..<(pts.count - 1) {
        let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
        p.addQuadCurve(to: mid, control: pts[i])
    }
    p.addLine(to: pts.last!)
    return p
}

func render(_ strokes: [Stroke], in ctx: CGContext) {
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for s in strokes {
        ctx.setStrokeColor(s.color.cgColor)
        ctx.setLineWidth(s.width)
        ctx.addPath(strokePath(s.points))
        ctx.strokePath()
    }
}

// MARK: - 描画面

final class CanvasView: NSView {
    var strokes: [Stroke] = [] { didSet { needsDisplay = true } }
    private var current: Stroke?
    var indicator: NSColor? { didSet { needsDisplay = true } }
    /// ペンモード中にカーソルの先に出す点 (ビュー座標)
    var cursorDot: CGPoint? {
        didSet {
            guard oldValue != cursorDot else { return }
            if let p = oldValue { setNeedsDisplay(Self.dotRect(p)) }
            if let p = cursorDot { setNeedsDisplay(Self.dotRect(p)) }
        }
    }

    private static let dotRadius: CGFloat = 4
    private static func dotRect(_ p: CGPoint) -> NSRect {
        let r = dotRadius + 2
        return NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
    }

    var allStrokes: [Stroke] { strokes + (current.map { [$0] } ?? []) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        render(allStrokes, in: ctx)
        if let ind = indicator {
            ctx.setStrokeColor(ind.cgColor)
            ctx.setLineWidth(6)
            ctx.stroke(bounds.insetBy(dx: 3, dy: 3))
        }
        if let p = cursorDot {
            let r = Self.dotRadius
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(Settings.color.cgColor)
            ctx.fillEllipse(in: rect)
            // どの背景でも見えるよう白い縁を付ける
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: rect)
        }
    }

    override func mouseDown(with event: NSEvent) {
        current = Stroke(points: [convert(event.locationInWindow, from: nil)], color: Settings.color, width: Settings.width)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current?.points.append(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    /// 1 本描き終えたら (クリックを離したら) 呼ぶ
    var onStrokeEnd: (() -> Void)?

    override func mouseUp(with event: NSEvent) {
        commitCurrent()
        onStrokeEnd?()
    }

    func commitCurrent() {
        if let c = current { strokes.append(c) }
        current = nil
    }
}

final class OverlayWindow: NSPanel {
    let canvas: CanvasView
    let displayID: CGDirectDisplayID

    init(screen: NSScreen, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        canvas = CanvasView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = canvas
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - 撮れたときのエフェクト

/// 撮った画面を白く光らせ、右下にサムネイルを数秒出す。サムネイルをクリックすると保存した画像を開く。
enum CaptureEffect {
    static func show(image: CGImage, savedAt url: URL, on screenFrame: CGRect) {
        flash(screenFrame)
        thumbnail(image, url: url, screenFrame: screenFrame)
    }

    private static func effectPanel(_ frame: CGRect) -> NSPanel {
        let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        return w
    }

    private static func flash(_ frame: CGRect) {
        let w = effectPanel(frame)
        w.backgroundColor = .white
        w.ignoresMouseEvents = true
        w.alphaValue = 0
        w.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.06
            w.animator().alphaValue = 0.7
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                w.animator().alphaValue = 0
            }, completionHandler: { w.close() })
        })
    }

    private static var thumbnails: [NSPanel] = []

    private static func thumbnail(_ image: CGImage, url: URL, screenFrame: CGRect) {
        let width: CGFloat = 220
        let height = width * CGFloat(image.height) / CGFloat(image.width)
        let margin: CGFloat = 20
        let end = CGRect(x: screenFrame.maxX - width - margin, y: screenFrame.minY + margin + 40, width: width, height: height)
        let start = end.offsetBy(dx: width + margin, dy: 0)

        let w = effectPanel(start)
        w.hasShadow = true
        let view = ThumbnailView(frame: CGRect(origin: .zero, size: end.size))
        view.image = NSImage(cgImage: image, size: end.size)
        view.onClick = { NSWorkspace.shared.open(url); dismiss(w) }
        w.contentView = view
        w.orderFrontRegardless()
        thumbnails.append(w)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            w.animator().setFrame(end, display: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { dismiss(w) }
    }

    private static func dismiss(_ w: NSPanel) {
        guard thumbnails.contains(w) else { return }
        thumbnails.removeAll { $0 == w }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            w.animator().alphaValue = 0
        }, completionHandler: { w.close() })
    }
}

final class ThumbnailView: NSImageView {
    var onClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageScaling = .scaleAxesIndependently
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 2
        layer?.borderColor = NSColor.white.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

// MARK: - アプリ本体

enum Mode { case idle, draw, capture }

final class AppController: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var overlays: [OverlayWindow] = []
    private var mode: Mode = .idle
    private var fadeGeneration = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let symbol = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "ScreenPen")
        statusItem.button?.image = symbol?.withSymbolConfiguration(.init(pointSize: 16, weight: .heavy))
        rebuildMenu()
        rebuildOverlays()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // 修飾キーの状態は権限なしで読めるので、イベント監視ではなくポーリングで見る
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func screensChanged() {
        if mode != .idle { end(capture: false) }
        rebuildOverlays()
    }

    private func rebuildOverlays() {
        overlays.forEach { $0.close() }
        overlays = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let w = OverlayWindow(screen: screen, displayID: id)
            // 描いてクリックを離したら、そのまま OFF にする
            w.canvas.onStrokeEnd = { [weak self] in
                guard let self, self.mode != .idle, !self.sticky else { return }
                self.end(capture: self.mode == .capture)
            }
            w.orderFrontRegardless()
            return w
        }
    }

    // MARK: キー

    // Option を単独で短く押して離したら「タップ」とみなし、モードを切り替える。
    // 押している間に他のキー・Cmd/Ctrl・クリックがあれば、Option を使う別の操作なのでタップにしない。
    private var optionDown = false
    private var optionDownAt = Date()
    private var tapCandidate = false
    private var shiftDuringTap = false
    private var escapeDown = false

    private static let escapeKey: CGKeyCode = 53
    /// 修飾キー (54...63) を除いた通常キー
    private static let ordinaryKeys: [CGKeyCode] = (0..<128).map(CGKeyCode.init).filter { !(54...63).contains($0) }

    private func poll() {
        let f = CGEventSource.flagsState(.combinedSessionState)
        let option = f.contains(.maskAlternate)
        let shift = f.contains(.maskShift)
        let others = f.contains(.maskCommand) || f.contains(.maskControl)

        if option && !optionDown {
            optionDownAt = Date()
            tapCandidate = !others
            shiftDuringTap = shift
        } else if option && tapCandidate {
            shiftDuringTap = shiftDuringTap || shift
            if others || Self.anyOrdinaryKeyDown() || Self.anyMouseButtonDown() { tapCandidate = false }
        } else if !option && optionDown {
            if tapCandidate && Date().timeIntervalSince(optionDownAt) < 0.5 { optionTapped(shift: shiftDuringTap) }
            tapCandidate = false
        }
        optionDown = option

        // Esc はスクショを撮らずに抜ける
        let escape = CGEventSource.keyState(.combinedSessionState, key: Self.escapeKey)
        if escape && !escapeDown && mode != .idle { end(capture: false) }
        escapeDown = escape

        if mode != .idle { updateCursorDot() }
    }

    private static func anyOrdinaryKeyDown() -> Bool {
        ordinaryKeys.contains { CGEventSource.keyState(.combinedSessionState, key: $0) }
    }

    private static func anyMouseButtonDown() -> Bool {
        [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
    }

    /// Option 2 回で ON にしたとき。描き終えても OFF にせず、Option か Esc で OFF にするまで線を残す
    private var sticky = false
    private var beganAt = Date.distantPast

    private func optionTapped(shift: Bool) {
        if mode == .idle {
            if Settings.enabled { begin(shift ? .capture : .draw) }
        } else if !sticky && Date().timeIntervalSince(beganAt) < 0.4 {
            sticky = true
            showIndicator()
        } else {
            end(capture: mode == .capture)
        }
    }

    private func updateCursorDot() {
        let mouse = NSEvent.mouseLocation
        for w in overlays {
            w.canvas.cursorDot = w.frame.contains(mouse)
                ? CGPoint(x: mouse.x - w.frame.minX, y: mouse.y - w.frame.minY)
                : nil
        }
    }

    private func begin(_ m: Mode) {
        mode = m
        sticky = false
        beganAt = Date()
        // 消えかけている線があれば、そのまま描き足せるよう戻す
        fadeGeneration += 1
        for w in overlays {
            w.alphaValue = 1
            w.ignoresMouseEvents = false
            w.orderFrontRegardless()
        }
        showIndicator()
        updateCursorDot()
    }

    /// 枠の色: 描く = 青 / スクショ = オレンジ。Option 2 回で ON にしたときは濃くする
    private func showIndicator() {
        let base: NSColor = mode == .capture ? .systemOrange : .systemBlue
        let alpha: CGFloat = sticky ? 0.95 : (mode == .capture ? 0.7 : 0.5)
        overlays.forEach { $0.canvas.indicator = base.withAlphaComponent(alpha) }
    }

    private func end(capture wasCapture: Bool) {
        let wasSticky = sticky
        mode = .idle
        sticky = false
        for w in overlays {
            w.canvas.commitCurrent()
            w.canvas.indicator = nil
            w.canvas.cursorDot = nil
            w.ignoresMouseEvents = true
        }

        let drawn = overlays.filter { !$0.canvas.strokes.isEmpty }
        if wasCapture && !drawn.isEmpty {
            let targets = drawn.map { (id: $0.displayID, frame: $0.frame, scale: $0.backingScaleFactor, strokes: $0.canvas.strokes) }
            Task { @MainActor in await self.capture(targets) }
            fadeOut(delay: 0.3)
        } else if wasSticky {
            fadeOut(delay: 0)
        } else if Settings.clearOnRelease {
            fadeOut(delay: 0.8)
        }
    }

    private func fadeOut(delay: TimeInterval) {
        fadeGeneration += 1
        let gen = fadeGeneration
        let windows = overlays
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, gen == self.fadeGeneration else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.4
                windows.forEach { $0.animator().alphaValue = 0 }
            }, completionHandler: { [weak self] in
                guard let self, gen == self.fadeGeneration else { return }
                windows.forEach { $0.canvas.strokes = []; $0.alphaValue = 1 }
            })
        }
    }

    @objc private func clearAll() {
        fadeGeneration += 1
        overlays.forEach { $0.canvas.strokes = []; $0.alphaValue = 1 }
    }

    // MARK: スクショ

    @MainActor
    private func capture(_ targets: [(id: CGDirectDisplayID, frame: CGRect, scale: CGFloat, strokes: [Stroke])]) async {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            showPermissionAlert()
            return
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            // 自分の描画ウィンドウは外して撮り、線は自前で重ねる (枠や消えかけの線が写らないように)
            let mine = content.windows.filter { $0.owningApplication?.processID == getpid() }
            let stamp = Self.timestamp()
            var lastImage: CGImage?
            for (i, t) in targets.enumerated() {
                guard let display = content.displays.first(where: { $0.displayID == t.id }) else { continue }
                let config = SCStreamConfiguration()
                config.width = Int(t.frame.width * t.scale)
                config.height = Int(t.frame.height * t.scale)
                config.showsCursor = false
                config.captureResolution = .best
                let filter = SCContentFilter(display: display, excludingWindows: mine)
                let shot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard let image = Self.composite(shot, strokes: t.strokes, pointSize: t.frame.size) else { continue }
                let suffix = targets.count > 1 ? " (\(i + 1))" : ""
                let url = Settings.saveDirectory.appendingPathComponent("ScreenPen \(stamp)\(suffix).png")
                try Self.writePNG(image, to: url)
                CaptureEffect.show(image: image, savedAt: url, on: t.frame)
                lastImage = image
            }
            if let img = lastImage {
                let rep = NSBitmapImageRep(cgImage: img)
                if let png = rep.representation(using: .png, properties: [:]) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setData(png, forType: .png)
                }
                Self.playShutter()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "スクリーンショットに失敗しました"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private static func composite(_ shot: CGImage, strokes: [Stroke], pointSize: CGSize) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: shot.width, height: shot.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: shot.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.draw(shot, in: CGRect(x: 0, y: 0, width: shot.width, height: shot.height))
        ctx.scaleBy(x: CGFloat(shot.width) / pointSize.width, y: CGFloat(shot.height) / pointSize.height)
        render(strokes, in: ctx)
        return ctx.makeImage()
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        if !CGImageDestinationFinalize(dest) { throw CocoaError(.fileWriteUnknown) }
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: Date())
    }

    private static func playShutter() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        (NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: "Tink"))?.play()
    }

    private func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "画面収録の許可が必要です"
        alert.informativeText = "システム設定 > プライバシーとセキュリティ > 画面とシステムオーディオの収録 で ScreenPen を許可してください。許可後、ScreenPen の再起動が必要な場合があります。"
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "閉じる")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: メニュー

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Option: ペンの ON/OFF", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(withTitle: "Shift+Option: ON → OFF 時にスクショ", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(withTitle: "Option 2 回: Option か Esc まで描き続ける", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())

        menu.addItem(item("有効", #selector(toggleEnabled), checked: Settings.enabled))

        let colorItem = NSMenuItem(title: "色", action: nil, keyEquivalent: "")
        let colorMenu = NSMenu()
        for (i, c) in Settings.colors.enumerated() {
            let it = item(c.name, #selector(selectColor(_:)), checked: i == Settings.colorIndex)
            it.tag = i
            it.image = Self.swatch(c.color)
            colorMenu.addItem(it)
        }
        colorItem.submenu = colorMenu
        menu.addItem(colorItem)

        let widthItem = NSMenuItem(title: "太さ", action: nil, keyEquivalent: "")
        let widthMenu = NSMenu()
        for (i, w) in Settings.widths.enumerated() {
            let it = item(w.name, #selector(selectWidth(_:)), checked: i == Settings.widthIndex)
            it.tag = i
            widthMenu.addItem(it)
        }
        widthItem.submenu = widthMenu
        menu.addItem(widthItem)

        menu.addItem(item("離したら消す", #selector(toggleClearOnRelease), checked: Settings.clearOnRelease))
        menu.addItem(item("すべて消す", #selector(clearAll)))
        menu.addItem(.separator())
        menu.addItem(item("保存先を開く", #selector(openSaveDirectory)))
        menu.addItem(item("ログイン時に起動", #selector(toggleLoginItem), checked: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())
        menu.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, checked: Bool = false) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        it.state = checked ? .on : .off
        return it
    }

    private static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSColor.gray.setStroke()
            let p = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            p.fill()
            p.stroke()
            return true
        }
    }

    @objc private func toggleEnabled() { Settings.enabled.toggle(); rebuildMenu() }
    @objc private func toggleClearOnRelease() { Settings.clearOnRelease.toggle(); rebuildMenu() }
    @objc private func selectColor(_ sender: NSMenuItem) { Settings.colorIndex = sender.tag; rebuildMenu() }
    @objc private func selectWidth(_ sender: NSMenuItem) { Settings.widthIndex = sender.tag; rebuildMenu() }
    @objc private func openSaveDirectory() { NSWorkspace.shared.open(Settings.saveDirectory) }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        rebuildMenu()
    }
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
