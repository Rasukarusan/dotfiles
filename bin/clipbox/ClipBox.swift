// ClipBox: Clipy 風のクリップボード履歴アプリ。メニューバーに常駐する。
// ホットキーでマウスの位置にメニューを出す。開いた時点で上の検索欄に入力でき、打つと中身を絞り込む
// (画像の中の文字も対象。日本語入力は効かないので英数字で打つ。⌘V で貼って検索もできる)。
// 矢印キーとエンターはメニューの選択に、⌫ は 1 文字消すのに使う。Esc はメニューを閉じる。
// Space で項目に印を付けると、エンターで印の付いた項目をまとめてクリップボードに入れる
// (文字だけなら改行でつなぐ。ファイルや画像を含むなら複数の項目として入れ、画像はファイルとしても入れる。
//  文字と画像・ファイルが混ざるときは、文字を貼ってから画像・ファイルを貼る。まとめたものは履歴に残さない)。
// ホットキー (初期値。メニューの「設定…」の画面で変えられる):
//   ⌘⇧V: 履歴・スニペット・最近のファイル
//   ⌘⌃V: 履歴と最近のファイル
//   ⌘⇧B: スニペットだけ
// 選んだ項目はクリップボードに入れる。設定で「選んだら貼り付ける」をオンにすると、前面のアプリに ⌘V も送る (アクセシビリティの許可が要る)。
// 最近のファイルは、設定したフォルダ (初期値はダウンロードとデスクトップ) のファイルを新しい順に出し、ファイルそのものを貼り付ける。
// スニペットは ~/.config/clipbox/snippets.json に書く。メニューを開くたびに読み直す。
import AppKit
import Carbon.HIToolbox
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import Vision

// MARK: - 設定

enum Settings {
    static let historyLimits = [10, 30, 50, 100, 200]
    static let itemsPerFolder = 10
    static let titleLength = 40

    private static let d = UserDefaults.standard

    /// 選んだあと前面のアプリに ⌘V を送るか
    static var pasteAfterSelect: Bool {
        get { d.bool(forKey: "pasteAfterSelect") }
        set { d.set(newValue, forKey: "pasteAfterSelect") }
    }

    static var maxHistory: Int {
        get { d.object(forKey: "maxHistory") as? Int ?? 30 }
        set { d.set(newValue, forKey: "maxHistory") }
    }

    static let recentFileLimits = [5, 10, 20, 30, 50]

    /// 「最近のファイル」に出す件数
    static var recentFileLimit: Int {
        get { d.object(forKey: "recentFileLimit") as? Int ?? 10 }
        set { d.set(newValue, forKey: "recentFileLimit") }
    }

    /// 「最近のファイル」に出すフォルダ
    static var fileFolders: [URL] {
        get {
            let paths = d.stringArray(forKey: "fileFolders") ?? ["~/Downloads", "~/Desktop"]
            return paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        }
        set { d.set(newValue.map { ($0.path as NSString).abbreviatingWithTildeInPath }, forKey: "fileFolders") }
    }

    /// 未設定なら初期値。「なし」に消したものは nil
    static func hotKey(for action: HotKeyAction) -> HotKey? {
        guard let data = d.data(forKey: "hotKey.\(action.rawValue)") else { return action.defaultHotKey }
        return try? JSONDecoder().decode(HotKey.self, from: data)
    }

    static func setHotKey(_ hotKey: HotKey?, for action: HotKeyAction) {
        let data = hotKey.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        d.set(data, forKey: "hotKey.\(action.rawValue)")
    }

    static func resetHotKeys() {
        HotKeyAction.allCases.forEach { d.removeObject(forKey: "hotKey.\($0.rawValue)") }
    }
}

enum Paths {
    static let support: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipBox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url.appendingPathComponent("images"), withIntermediateDirectories: true)
        return url
    }()
    static var history: URL { support.appendingPathComponent("history.json") }
    static var images: URL { support.appendingPathComponent("images", isDirectory: true) }
    static let snippets = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/clipbox/snippets.json")
}

// MARK: - 履歴

struct Clip: Codable {
    enum Kind: String, Codable { case text, image }
    var id: UUID
    var kind: Kind
    var text: String?
    /// 画像の重複を見分けるための、保存した PNG のハッシュ (元の形式が PNG でも TIFF でも同じ画像なら同じ値)
    var imageHash: String?
    var date: Date
    /// 画像から読み取った文字 (検索用)。読み取る前は nil、文字が無ければ空
    var ocrText: String?

    var imageURL: URL { Paths.images.appendingPathComponent("\(id.uuidString).png") }
}

final class HistoryStore {
    private(set) var clips: [Clip] = []

    init() {
        if let data = try? Data(contentsOf: Paths.history),
           let loaded = try? JSONDecoder().decode([Clip].self, from: data) {
            clips = loaded
        }
        removeDuplicateImages()
        clips.filter { $0.kind == .image && $0.ocrText == nil }.forEach(recognizeText)
    }

    func add(text: String) {
        if let i = clips.firstIndex(where: { $0.kind == .text && $0.text == text }) {
            moveToTop(i)
        } else {
            clips.insert(Clip(id: UUID(), kind: .text, text: text, imageHash: nil, date: Date()), at: 0)
        }
        trim()
        save()
    }

    func add(imageData raw: Data) {
        guard let png = NSBitmapImageRep(data: raw)?.representation(using: .png, properties: [:]) else { return }
        let hash = Self.hash(png)
        if let i = clips.firstIndex(where: { $0.imageHash == hash }) {
            moveToTop(i)
        } else {
            let clip = Clip(id: UUID(), kind: .image, text: nil, imageHash: hash, date: Date())
            guard (try? png.write(to: clip.imageURL)) != nil else { return }
            clips.insert(clip, at: 0)
            recognizeText(clip)
        }
        trim()
        save()
    }

    /// 画像の中の文字を Mac の中で読み取り、検索に使えるよう残す
    private func recognizeText(_ clip: Clip) {
        let url = clip.imageURL
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var text = ""
            if let image = NSImage(contentsOf: url),
               let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["ja-JP", "en-US"]
                try? VNImageRequestHandler(cgImage: cg).perform([request])
                text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }
            DispatchQueue.main.async {
                guard let self, let i = self.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                self.clips[i].ocrText = text
                self.save()
            }
        }
    }

    func clip(id: UUID) -> Clip? { clips.first { $0.id == id } }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 保存した PNG から比べ直し、同じ画像は新しい方 (先頭に近い方) だけ残す
    private func removeDuplicateImages() {
        var seen = Set<String>()
        var kept: [Clip] = []
        for var clip in clips {
            if clip.kind == .image {
                guard let png = try? Data(contentsOf: clip.imageURL) else { continue }
                let hash = Self.hash(png)
                guard seen.insert(hash).inserted else { removeFile(clip); continue }
                clip.imageHash = hash
            }
            kept.append(clip)
        }
        if kept.count != clips.count || zip(kept, clips).contains(where: { $0.imageHash != $1.imageHash }) {
            clips = kept
            save()
        }
    }

    func clear() {
        clips.forEach(removeFile)
        clips = []
        save()
    }

    func trim() {
        while clips.count > Settings.maxHistory { removeFile(clips.removeLast()) }
        save()
    }

    private func moveToTop(_ index: Int) {
        var clip = clips.remove(at: index)
        clip.date = Date()
        clips.insert(clip, at: 0)
    }

    private func removeFile(_ clip: Clip) {
        if clip.kind == .image { try? FileManager.default.removeItem(at: clip.imageURL) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(clips) else { return }
        try? data.write(to: Paths.history, options: .atomic)
    }
}

// MARK: - クリップボードの監視

final class PasteboardWatcher {
    /// パスワード管理アプリなどが「履歴に残さないで」と付ける型
    private static let ignoredTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
    ]
    private static let maxImageBytes = 20 * 1024 * 1024

    private let pasteboard = NSPasteboard.general
    private var lastChangeCount: Int
    private let store: HistoryStore

    init(store: HistoryStore) {
        self.store = store
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        let types = (pasteboard.types ?? []).map(\.rawValue)
        if types.contains(where: Self.ignoredTypes.contains) { return }
        // ファイルのコピーは履歴に残さない (最近のファイルとして別に出す)
        if types.contains(NSPasteboard.PasteboardType.fileURL.rawValue) { return }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.add(text: text)
        } else if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
                  data.count <= Self.maxImageBytes {
            store.add(imageData: data)
        }
    }

    static func write(_ clip: Clip) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch clip.kind {
        case .text:
            pb.setString(clip.text ?? "", forType: .string)
        case .image:
            guard let png = try? Data(contentsOf: clip.imageURL) else { return }
            pb.setData(png, forType: .png)
            if let tiff = NSImage(data: png)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        }
    }

    /// 複数の項目を入れる。文字だけなら改行でつないだ 1 つの文字にする (多くのアプリは最初の項目しか読まないため)。
    /// 履歴の画像 (imagePNGs) は、ファイルとしても入れる。画像のデータは最初の 1 枚しか読まないアプリが多いが、
    /// ファイルなら Slack・Finder・メールなどがまとめて受け取れる。画像のデータも同じ項目に入れ、画像しか受けないアプリにも貼れるようにする
    /// まとめたものは履歴に残さない (一時的なものの印を付ける)
    static func write(texts: [String], fileURLs: [URL], imagePNGs: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if fileURLs.isEmpty && imagePNGs.isEmpty {
            pb.setString(texts.joined(separator: "\n"), forType: .string)
            pb.setString("", forType: transientType)
            return
        }
        var items: [NSPasteboardWriting] = texts.map { $0 as NSString }
        items += fileURLs.map { $0 as NSURL }
        for (i, png) in pasteCopies(of: imagePNGs).enumerated() {
            let item = NSPasteboardItem()
            item.setString(png.absoluteString, forType: .fileURL)
            if let data = try? Data(contentsOf: imagePNGs[i]) { item.setData(data, forType: .png) }
            items.append(item)
        }
        let marker = NSPasteboardItem()
        marker.setString("", forType: transientType)
        pb.writeObjects(items + [marker])
    }

    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// 履歴の画像は UUID の名前なので、貼り先で読める名前 (画像1.png …) にした写しを一時フォルダに作る。前回の写しは消す
    private static func pasteCopies(of pngs: [URL]) -> [URL] {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ClipBox-paste", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return pngs.enumerated().map { i, png in
            let copy = dir.appendingPathComponent("画像\(i + 1).png")
            return (try? fm.copyItem(at: png, to: copy)) != nil ? copy : png
        }
    }

    static func write(fileURL: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([fileURL as NSURL])
    }

    static func write(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}

// MARK: - スニペット

struct SnippetFolder: Codable {
    var folder: String
    var snippets: [Snippet]
}

struct Snippet: Codable {
    var title: String
    var content: String
}

enum SnippetStore {
    static let sample: [SnippetFolder] = [
        SnippetFolder(folder: "あいさつ", snippets: [
            Snippet(title: "お疲れさまです", content: "お疲れさまです。"),
            Snippet(title: "よろしくお願いします", content: "よろしくお願いいたします。"),
        ]),
    ]

    static func load() -> [SnippetFolder] {
        guard let data = try? Data(contentsOf: Paths.snippets) else { return [] }
        return (try? JSONDecoder().decode([SnippetFolder].self, from: data)) ?? []
    }

    /// 無ければ見本を書き出してから開く
    static func openInEditor() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: Paths.snippets.path) {
            try? fm.createDirectory(at: Paths.snippets.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try? encoder.encode(sample).write(to: Paths.snippets)
        }
        NSWorkspace.shared.open(Paths.snippets)
    }
}

// MARK: - 最近のファイル

struct RecentFile {
    var url: URL
    var date: Date

    var isImage: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false }
}

enum RecentFiles {
    /// 設定したフォルダの直下のファイルを、フォルダに入った (なければ更新した) 日時の新しい順に返す
    static func load(limit: Int) -> [RecentFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .addedToDirectoryDateKey, .contentModificationDateKey]
        var files: [RecentFile] = []
        for folder in Settings.fileFolders {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            for url in urls {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                files.append(RecentFile(url: url, date: values.addedToDirectoryDate ?? values.contentModificationDate ?? .distantPast))
            }
        }
        return Array(files.sorted { $0.date > $1.date }.prefix(limit))
    }
}

// MARK: - グローバルホットキー (Carbon。アクセシビリティの許可なしで使える)

/// キーと Carbon の修飾キーの組。key は表示用の文字
struct HotKey: Codable, Equatable {
    var keyCode: Int
    var modifiers: Int
    var key: String

    var display: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + key
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
    ]

    /// 押されたキーからホットキーを作る。⌘・⌃・⌥ のどれも無いもの (ファンクションキーを除く) は文字入力とぶつかるので nil
    init?(event: NSEvent) {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.shift) { mods |= shiftKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        guard mods & (cmdKey | controlKey | optionKey) != 0 || Self.functionKeys.contains(code) else { return nil }
        guard let key = Self.specialKeys[code] ?? event.characters(byApplyingModifiers: [])?.uppercased(),
              !key.isEmpty else { return nil }
        self.init(keyCode: code, modifiers: mods, key: key)
    }

    init(keyCode: Int, modifiers: Int, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }
}

enum HotKeyAction: String, CaseIterable {
    case main, history, snippets

    var title: String {
        switch self {
        case .main: return "メインメニュー"
        case .history: return "履歴"
        case .snippets: return "スニペット"
        }
    }

    var defaultHotKey: HotKey {
        switch self {
        case .main: return HotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | shiftKey, key: "V")
        case .history: return HotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | controlKey, key: "V")
        case .snippets: return HotKey(keyCode: kVK_ANSI_B, modifiers: cmdKey | shiftKey, key: "B")
        }
    }

    var id: UInt32 { UInt32(Self.allCases.firstIndex(of: self)! + 1) }

    var menuKind: MenuKind {
        switch self {
        case .main: return .main
        case .history: return .history
        case .snippets: return .snippets
        }
    }
}

final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var onPress: ((HotKeyAction) -> Void)?
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    /// 設定どおりに登録し直す。他のアプリが使っていて登録できなかったものを返す
    @discardableResult
    func apply() -> [HotKeyAction] {
        installHandlerIfNeeded()
        unregisterAll()
        var failed: [HotKeyAction] = []
        for action in HotKeyAction.allCases {
            guard let hotKey = Settings.hotKey(for: action) else { continue }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x434C_4258), id: action.id) // "CLBX"
            let status = RegisterEventHotKey(UInt32(hotKey.keyCode), UInt32(hotKey.modifiers), hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { failed.append(action) }
        }
        return failed
    }

    /// 設定画面でキーを記録している間は、登録済みのキーに奪われないよう外す
    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard let action = HotKeyAction.allCases.first(where: { $0.id == hotKeyID.id }) else { return noErr }
            // メニューの表示はイベント処理の外で行う (ハンドラの中で入れ子のループに入らないように)
            DispatchQueue.main.async { HotKeyCenter.shared.onPress?(action) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: - 設定画面

/// クリックしてからキーを押すと記録するボタン。Esc で取り消し、⌫ で「なし」にする
final class HotKeyRecorder: NSButton {
    let action_: HotKeyAction
    var onRecord: ((HotKey?) -> Void)?
    private var monitor: Any?

    init(action: HotKeyAction) {
        action_ = action
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        self.action = #selector(startRecording)
        widthAnchor.constraint(equalToConstant: 180).isActive = true
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    var isRecording: Bool { monitor != nil }

    func refresh() {
        title = Settings.hotKey(for: action_)?.display ?? "なし"
    }

    @objc private func startRecording() {
        guard !isRecording else { return }
        title = "キーを押す… (Esc で取消)"
        HotKeyCenter.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil
        }
    }

    func stopRecording() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        refresh()
    }

    private func handle(_ event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        switch Int(event.keyCode) {
        case kVK_Escape where plain:
            stopRecording()
            onRecord?(Settings.hotKey(for: action_)) // 変えずに登録し直す
        case kVK_Delete where plain, kVK_ForwardDelete where plain:
            stopRecording()
            onRecord?(nil)
        default:
            guard let hotKey = HotKey(event: event) else { NSSound.beep(); return }
            stopRecording()
            onRecord?(hotKey)
        }
    }
}

/// 設定画面。上のツールバーで「一般」と「ホットキー」のタブを切り替える
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private var recorders: [HotKeyRecorder] = []
    private var warnings: [HotKeyAction: NSTextField] = [:]
    private let limitPopUp = NSPopUpButton()
    private let fileLimitPopUp = NSPopUpButton()
    private let loginCheckbox = NSButton(checkboxWithTitle: "ログイン時に起動", target: nil, action: nil)
    private let pasteCheckbox = NSButton(checkboxWithTitle: "選んだら前面のアプリに貼り付ける", target: nil, action: nil)
    private let accessibilityLabel = NSTextField(labelWithString: "")
    private let accessibilityButton = NSButton(title: "許可する…", target: nil, action: nil)
    private let onHistoryLimitChange: () -> Void
    private let folderTable = NSTableView()
    private var folders: [URL] = Settings.fileFolders

    init(onHistoryLimitChange: @escaping () -> Void) {
        self.onHistoryLimitChange = onHistoryLimitChange
        let tabs = SettingsTabViewController()
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        limitPopUp.addItems(withTitles: Settings.historyLimits.map { "\($0) 件" })
        limitPopUp.target = self
        limitPopUp.action = #selector(changeHistoryLimit)
        fileLimitPopUp.addItems(withTitles: Settings.recentFileLimits.map { "\($0) 件" })
        fileLimitPopUp.target = self
        fileLimitPopUp.action = #selector(changeRecentFileLimit)
        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLaunchAtLogin)
        pasteCheckbox.target = self
        pasteCheckbox.action = #selector(togglePasteAfterSelect)
        accessibilityButton.target = self
        accessibilityButton.action = #selector(openAccessibilitySettings)

        let general = NSGridView(views: [
            [NSTextField(labelWithString: "保存する件数"), limitPopUp],
            [NSGridCell.emptyContentView, loginCheckbox],
            [NSTextField(labelWithString: "貼り付け"), pasteOptions()],
        ])
        general.rowSpacing = 10
        general.columnSpacing = 12
        general.column(at: 0).xPlacement = .trailing
        general.rowAlignment = .firstBaseline
        general.addRow(with: [NSTextField(labelWithString: "最近のファイル"), folderEditor()])
        general.cell(atColumnIndex: 0, rowIndex: 3).yPlacement = .top

        var rows: [[NSView]] = []
        for action in HotKeyAction.allCases {
            let recorder = HotKeyRecorder(action: action)
            recorder.onRecord = { [weak self] hotKey in self?.record(hotKey, for: action) }
            recorders.append(recorder)
            let warning = NSTextField(labelWithString: "")
            warning.textColor = .systemRed
            warning.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            warnings[action] = warning
            rows.append([NSTextField(labelWithString: action.title), recorder, warning])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline

        let note = NSTextField(wrappingLabelWithString: "ボタンを押してからキーを押すと登録します。⌘・⌃・⌥ のどれかが要ります (F1〜F12 は単独でも可)。⌫ で「なし」、Esc で取り消し。")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 380

        let reset = NSButton(title: "初期値に戻す", target: self, action: #selector(resetToDefaults))

        tabs.add(Self.page([general]), label: "一般", symbol: "gearshape")
        tabs.add(Self.page([grid, note, reset]), label: "ホットキー", symbol: "keyboard")
        tabs.onSwitch = { [weak self] in self?.stopRecording() }
        showWarnings(HotKeyCenter.shared.apply())
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 最近のファイルに出すフォルダの一覧と、足す・取り除くボタン
    private func folderEditor() -> NSView {
        folderTable.addTableColumn(NSTableColumn(identifier: .init("folder")))
        folderTable.headerView = nil
        folderTable.dataSource = self
        folderTable.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = folderTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: 280).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 90).isActive = true
        let buttons = NSSegmentedControl(images: [
            NSImage(systemSymbolName: "plus", accessibilityDescription: "追加")!,
            NSImage(systemSymbolName: "minus", accessibilityDescription: "取り除く")!,
        ], trackingMode: .momentary, target: self, action: #selector(editFolders(_:)))
        let count = NSStackView(views: [NSTextField(labelWithString: "表示する件数"), fileLimitPopUp])
        let stack = NSStackView(views: [count, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        return stack
    }

    @objc private func editFolders(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            let open = NSOpenPanel()
            open.canChooseDirectories = true
            open.canChooseFiles = false
            open.allowsMultipleSelection = true
            guard open.runModal() == .OK else { return }
            folders += open.urls.filter { !folders.contains($0) }
        } else if folderTable.selectedRow >= 0 {
            folders.remove(at: folderTable.selectedRow)
        }
        Settings.fileFolders = folders
        folderTable.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { folders.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: (folders[row].path as NSString).abbreviatingWithTildeInPath)
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }

    private static func page(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 440).isActive = true
        return stack
    }

    /// 記録の途中でタブを替えたり閉じたりしたら、取り消して元のホットキーを登録し直す
    private func stopRecording() {
        guard recorders.contains(where: \.isRecording) else { return }
        recorders.forEach { $0.stopRecording() }
        HotKeyCenter.shared.apply()
    }

    /// 開くたびに今の状態を映す (システム設定でアクセシビリティを許可して戻ってきたときなど)
    private func refreshGeneral() {
        limitPopUp.selectItem(at: Settings.historyLimits.firstIndex(of: Settings.maxHistory) ?? 1)
        fileLimitPopUp.selectItem(at: Settings.recentFileLimits.firstIndex(of: Settings.recentFileLimit) ?? 1)
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let trusted = Paster.isTrusted
        pasteCheckbox.state = Settings.pasteAfterSelect ? .on : .off
        // 貼り付けにはアクセシビリティの許可が要る。貼り付けないなら状態も出さない
        accessibilityLabel.stringValue = trusted ? "アクセシビリティ: 許可済み" : "アクセシビリティが未許可のため、貼り付けられません"
        accessibilityLabel.textColor = trusted ? .secondaryLabelColor : .systemRed
        accessibilityLabel.isHidden = !Settings.pasteAfterSelect
        accessibilityButton.isHidden = trusted || !Settings.pasteAfterSelect
    }

    @objc private func changeHistoryLimit() {
        Settings.maxHistory = Settings.historyLimits[limitPopUp.indexOfSelectedItem]
        onHistoryLimitChange()
    }

    @objc private func changeRecentFileLimit() {
        Settings.recentFileLimit = Settings.recentFileLimits[fileLimitPopUp.indexOfSelectedItem]
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("ClipBox: launch at login: \(error)")
        }
        refreshGeneral()
    }

    private func pasteOptions() -> NSView {
        let stack = NSStackView(views: [pasteCheckbox, NSStackView(views: [accessibilityLabel, accessibilityButton])])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    @objc private func togglePasteAfterSelect() {
        Settings.pasteAfterSelect = pasteCheckbox.state == .on
        if Settings.pasteAfterSelect && !Paster.isTrusted { Paster.promptIfNeeded() }
        refreshGeneral()
    }

    @objc private func openAccessibilitySettings() {
        Paster.promptIfNeeded()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshGeneral() }

    func show() {
        refreshGeneral()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func record(_ hotKey: HotKey?, for action: HotKeyAction) {
        // 別の操作に割り当て済みのキーなら、そちらを「なし」にして付け替える
        if let hotKey {
            for other in HotKeyAction.allCases where other != action && Settings.hotKey(for: other) == hotKey {
                Settings.setHotKey(nil, for: other)
            }
        }
        Settings.setHotKey(hotKey, for: action)
        recorders.forEach { $0.refresh() }
        showWarnings(HotKeyCenter.shared.apply())
    }

    private func showWarnings(_ failed: [HotKeyAction]) {
        for (action, label) in warnings {
            label.stringValue = failed.contains(action) ? "他のアプリが使っています" : ""
        }
    }

    @objc private func resetToDefaults() {
        recorders.forEach { $0.stopRecording() }
        Settings.resetHotKeys()
        recorders.forEach { $0.refresh() }
        showWarnings(HotKeyCenter.shared.apply())
    }

    func windowWillClose(_ notification: Notification) { stopRecording() }
}

/// ツールバー型のタブ。選んだタブの中身に合わせてウィンドウの高さを変える (左上は動かさない)
final class SettingsTabViewController: NSTabViewController {
    var onSwitch: (() -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
    }

    required init?(coder: NSCoder) { fatalError() }

    func add(_ content: NSView, label: String, symbol: String) {
        let page = NSViewController()
        page.view = content
        page.title = label
        page.preferredContentSize = content.fittingSize
        let item = NSTabViewItem(viewController: page)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        addTabViewItem(item)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSwitch?()
        guard let window = view.window, let content = tabViewItem?.viewController?.view else { return }
        let size = content.fittingSize
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top - frame.height, width: frame.width, height: frame.height),
                        display: true, animate: true)
    }
}

// MARK: - メニューの検索欄

enum MenuKind { case main, history, snippets }

/// メニューで選べる項目。Space で印を付けた項目もこれで覚える
enum Pick: Equatable {
    case clip(UUID)
    case snippet(String)
    case file(URL)
}

/// NSMenuItem.representedObject に入れるための箱
final class PickBox: NSObject {
    let pick: Pick
    init(_ pick: Pick) { self.pick = pick }
}

/// メニューの一番上に置く検索欄。メニューを開いている間のキー入力は NSApp のイベントモニターを通らず、
/// メニューのウィンドウの受け手に届くので、このビューが受け手になる。
/// 文字は onKey で検索に使い、矢印・エンターなどはそのままメニューに渡す (Esc はメニューが先に受けて閉じる)
final class MenuSearchView: NSView {
    let field = NSSearchField()
    var onKey: ((NSEvent) -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    /// メニューのウィンドウでキーの受け手になる
    func takeKeys() {
        guard let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 34))
        field.placeholderString = "検索"
        field.isEditable = false
        field.isSelectable = false
        field.focusRingType = .none
        field.frame = NSRect(x: 12, y: 5, width: 276, height: 24)
        field.autoresizingMask = [.width]
        addSubview(field)
        caret.wantsLayer = true
        caret.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        caret.isHidden = true
        addSubview(caret)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: 点滅するカーソル
    // メニューのウィンドウはアクティブにならず macOS がカーソルを描かないので、入力位置に自分で描く

    private let caret = NSView()
    private static let blinkInterval: TimeInterval = 0.53
    private var blinkTimer: Timer?
    /// 日本語入力では文字が遅れて入り、変化の通知も当てにならないので、画面の書き換えと同じ間隔で入力位置を見る
    private var trackTimer: Timer?

    func startCaret() {
        stopCaret()
        // メニューを開いている間も動くよう、イベント追跡中のモードにも載せる
        let blink = Timer(timeInterval: Self.blinkInterval, repeats: true) { [weak self] _ in
            self?.caret.isHidden.toggle()
        }
        let track = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.moveCaret() }
        RunLoop.main.add(blink, forMode: .common)
        RunLoop.main.add(track, forMode: .common)
        blinkTimer = blink
        trackTimer = track
        caret.isHidden = false
        moveCaret()
    }

    func stopCaret() {
        blinkTimer?.invalidate()
        trackTimer?.invalidate()
        blinkTimer = nil
        trackTimer = nil
        caret.isHidden = true
    }

    func updateCaret() { moveCaret() }

    /// 入力位置が変わったら移し、動いた直後は点滅を止めて見せておく (本物のカーソルと同じ)
    private func moveCaret() {
        guard let cell = field.cell as? NSSearchFieldCell else { return }
        let textRect = cell.searchTextRect(forBounds: field.bounds)
        let editor = field.currentEditor() as? NSTextView
        let text = (editor?.string ?? field.stringValue) as NSString
        let location = min(editor?.selectedRange().location ?? text.length, text.length)
        let font = field.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let width = text.substring(to: location).size(withAttributes: [.font: font]).width
        let x = min(textRect.minX + 2 + width, textRect.maxX - 1)
        let height = font.ascender - font.descender + 2
        let inField = NSRect(x: x, y: textRect.midY - height / 2, width: 1.5, height: height)
        let frame = convert(inField, from: field)
        guard frame != caret.frame else { return }
        caret.frame = frame
        guard let blinkTimer else { return }
        caret.isHidden = false
        blinkTimer.fireDate = Date().addingTimeInterval(Self.blinkInterval)
    }
}

// MARK: - 貼り付け

enum Paster {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func promptIfNeeded() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func sendCommandV() {
        guard isTrusted else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

// MARK: - アプリ

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let searchLimit = 30

    private let store = HistoryStore()
    private var watcher: PasteboardWatcher?
    private var statusItem: NSStatusItem!
    private var settingsWindow: SettingsWindowController?

    /// ホットキーでメニューを出す前に前面にいたアプリ。選んだあとここへ戻して貼り付ける
    private var previousApp: NSRunningApplication?
    private var isPopUpOpen = false
    private var pendingPaste = false

    /// 開いているメニューと、その種類・検索欄・打った文字
    private var openMenu: NSMenu?
    private var openKind: MenuKind = .main
    private let searchView = MenuSearchView()
    private var recentFiles: [RecentFile] = []
    /// Space で印を付けた項目 (付けた順)
    private var picks: [Pick] = []
    private var query = "" {
        didSet {
            if let openMenu { fill(openMenu, kind: openKind) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        watcher = PasteboardWatcher(store: store)
        searchView.onKey = { [weak self] event in self?.handleKey(event) ?? false }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipBox")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        HotKeyCenter.shared.onPress = { [weak self] action in self?.popUp(action.menuKind) }
        let failed = HotKeyCenter.shared.apply()
        if !failed.isEmpty { openSettings() }

        if Settings.pasteAfterSelect && !Paster.isTrusted { Paster.promptIfNeeded() }

        // 初回だけログイン時の起動をオンにする (あとは設定画面で切り替える)
        if !UserDefaults.standard.bool(forKey: "didSetUpLoginItem") {
            UserDefaults.standard.set(true, forKey: "didSetUpLoginItem")
            try? SMAppService.mainApp.register()
        }
    }

    // MARK: メニューを開く・閉じる

    private func popUp(_ kind: MenuKind) {
        guard !isPopUpOpen else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        let menu = NSMenu()
        menu.delegate = self
        openKind = kind
        prepare(menu)

        // 前面にしないと矢印キーやエンターがメニューに届かない
        NSApp.activate(ignoringOtherApps: true)
        isPopUpOpen = true
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        isPopUpOpen = false

        DispatchQueue.main.async { [self] in
            if pendingPaste {
                paste()
            } else if let app = previousApp {
                previousApp = nil
                app.activate()
            }
        }
    }

    // ステータスバーのメニューは開くたびに作り直す
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        openKind = .main
        prepare(menu)
    }

    private func prepare(_ menu: NSMenu) {
        openMenu = menu
        recentFiles = openKind == .snippets ? [] : RecentFiles.load(limit: Settings.recentFileLimit)
        searchView.field.stringValue = ""
        picks = []
        query = ""
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === openMenu else { return }
        searchView.startCaret()
        // メニューのウィンドウができてから、キーの受け手になる
        searchView.takeKeys()
        DispatchQueue.main.async { [weak self] in self?.searchView.takeKeys() }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === openMenu else { return }
        openMenu = nil
        searchView.stopCaret()
        // 検索欄は次に開くメニューで使い回すので、このメニューから外しておく
        if menu.items.first?.view === searchView { menu.removeItem(at: 0) }
    }

    /// 文字は検索欄に入れ、矢印・エンターなどはメニューの選択に任せる (false を返す)
    private func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods == .command, event.charactersIgnoringModifiers == "v",
           let pasted = NSPasteboard.general.string(forType: .string) {
            setQuery(query + pasted.components(separatedBy: .newlines).joined(separator: " "))
            return true
        }
        guard mods.isEmpty else { return false }
        switch Int(event.keyCode) {
        case kVK_Delete:
            guard !query.isEmpty else { return false }
            setQuery(String(query.dropLast()))
            return true
        case kVK_Space:
            // 項目を選んでいれば印を付け外しする。選んでいなければ検索の語の区切りとして入れる
            guard let menu = openMenu, let item = Self.highlightedLeaf(of: menu),
                  let box = item.representedObject as? PickBox else { break }
            togglePick(box.pick, item: item)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape, kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow:
            return false
        default:
            break
        }
        guard let chars = event.characters, !chars.isEmpty,
              chars.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0xF700 && $0.value != 0x7F })
        else { return false }
        setQuery(query + chars)
        return true
    }

    private func togglePick(_ pick: Pick, item: NSMenuItem) {
        if let i = picks.firstIndex(of: pick) { picks.remove(at: i) } else { picks.append(pick) }
        item.state = picks.contains(pick) ? .on : .off
        item.menu?.itemChanged(item)
    }

    /// 開いているサブメニューまでたどって、いま選ばれている項目を返す
    private static func highlightedLeaf(of menu: NSMenu) -> NSMenuItem? {
        guard let item = menu.highlightedItem else { return nil }
        if let submenu = item.submenu, let deeper = highlightedLeaf(of: submenu) { return deeper }
        return item
    }

    private func setQuery(_ text: String) {
        searchView.field.stringValue = text
        query = text
        searchView.updateCaret()
    }


    // MARK: メニューの中身

    private func fill(_ menu: NSMenu, kind: MenuKind) {
        // 検索欄の項目は残す (作り直すと入力中のカーソルが外れる)
        if menu.items.first?.view !== searchView {
            menu.removeAllItems()
            let searchItem = NSMenuItem()
            searchItem.view = searchView
            menu.addItem(searchItem)
        }
        while menu.items.count > 1 { menu.removeItem(at: 1) }

        if query.isEmpty {
            if kind != .snippets { addHistory(to: menu) }
            if kind != .history { addSnippets(to: menu) }
            if kind != .snippets { addRecentFiles(to: menu) }
        } else {
            addSearchResults(to: menu, kind: kind)
        }
        if kind == .main { addCommands(to: menu) }
    }

    private func addHistory(to menu: NSMenu) {
        menu.addItem(header("履歴"))
        let clips = store.clips
        if clips.isEmpty {
            menu.addItem(disabled("(履歴なし)"))
            return
        }
        let per = Settings.itemsPerFolder
        for start in stride(from: 0, to: clips.count, by: per) {
            let end = min(start + per, clips.count)
            let sub = NSMenu()
            clips[start..<end].forEach { sub.addItem(item(for: $0)) }
            menu.addItem(folder("\(start + 1) - \(end)", sub))
        }
    }

    private func addSnippets(to menu: NSMenu) {
        menu.addItem(.separator())
        menu.addItem(header("スニペット"))
        let folders = SnippetStore.load()
        if folders.isEmpty {
            menu.addItem(disabled("(スニペットなし)"))
            return
        }
        for snippetFolder in folders {
            let sub = NSMenu()
            snippetFolder.snippets.forEach { sub.addItem(item(for: $0)) }
            menu.addItem(folder(snippetFolder.folder, sub))
        }
    }

    /// 「最近のファイル」というフォルダ 1 つにまとめる
    private func addRecentFiles(to menu: NSMenu) {
        guard !recentFiles.isEmpty else { return }
        menu.addItem(.separator())
        let sub = NSMenu()
        recentFiles.forEach { sub.addItem(item(for: $0)) }
        menu.addItem(folder("最近のファイル", sub))
    }

    /// 空白で区切った語をすべて含むものを、履歴・スニペット・ファイルの順に平らに並べる
    private func addSearchResults(to menu: NSMenu, kind: MenuKind) {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        func matches(_ fields: [String?]) -> Bool {
            let haystack = fields.compactMap { $0 }.joined(separator: "\n").lowercased()
            return terms.allSatisfy(haystack.contains)
        }
        var items: [NSMenuItem] = []
        if kind != .snippets {
            items += store.clips.filter { matches([$0.text, $0.ocrText]) }.map(item(for:))
        }
        if kind != .history {
            for folder in SnippetStore.load() {
                items += folder.snippets.filter { matches([$0.title, $0.content, folder.folder]) }.map(item(for:))
            }
        }
        items += recentFiles.filter { matches([$0.url.lastPathComponent]) }.map(item(for:))

        if items.isEmpty {
            menu.addItem(disabled("見つかりません"))
            return
        }
        items.prefix(Self.searchLimit).forEach(menu.addItem)
        // 1 件目を選んだ状態にして、そのままエンターで貼れるようにする
        let highlight = NSSelectorFromString("highlightItem:")
        if menu.responds(to: highlight) { menu.perform(highlight, with: items[0]) }
    }

    private func addCommands(to menu: NSMenu) {
        menu.addItem(.separator())
        menu.addItem(command("履歴をクリア", #selector(clearHistory)))
        menu.addItem(command("スニペットを編集…", #selector(editSnippets)))
        menu.addItem(command("設定…", #selector(openSettings)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "ClipBox を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    // MARK: 項目

    private func item(for clip: Clip) -> NSMenuItem {
        let item = selectable(.clip(clip.id))
        switch clip.kind {
        case .text:
            let text = clip.text ?? ""
            item.title = Self.menuTitle(text)
            item.toolTip = String(text.prefix(1000))
        case .image:
            let image = NSImage(contentsOf: clip.imageURL)
            let size = image.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? ""
            item.title = "画像 \(size)"
            item.image = image.map { Self.thumbnail($0, height: 32) }
        }
        return item
    }

    private func item(for snippet: Snippet) -> NSMenuItem {
        let item = selectable(.snippet(snippet.content))
        item.title = snippet.title
        item.toolTip = String(snippet.content.prefix(1000))
        return item
    }

    private func item(for file: RecentFile) -> NSMenuItem {
        let item = selectable(.file(file.url))
        item.title = Self.menuTitle(file.url.lastPathComponent)
        item.toolTip = (file.url.path as NSString).abbreviatingWithTildeInPath
        let icon: NSImage = file.isImage ? (NSImage(contentsOf: file.url) ?? NSWorkspace.shared.icon(forFile: file.url.path))
                                         : NSWorkspace.shared.icon(forFile: file.url.path)
        item.image = Self.thumbnail(icon, height: file.isImage ? 32 : 16)
        return item
    }

    private func selectable(_ pick: Pick) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: #selector(select(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = PickBox(pick)
        item.state = picks.contains(pick) ? .on : .off
        return item
    }

    // MARK: 選んだとき

    /// 印が無ければ選んだ項目を、印があれば印の付いた項目 (と選んだ項目) をまとめてクリップボードに入れる
    @objc private func select(_ sender: NSMenuItem) {
        guard let chosen = (sender.representedObject as? PickBox)?.pick else { return }
        let all = picks.contains(chosen) || picks.isEmpty ? (picks.isEmpty ? [chosen] : picks) : picks + [chosen]
        if all.count == 1 {
            switch chosen {
            case .clip(let id): store.clip(id: id).map(PasteboardWatcher.write)
            case .snippet(let content): PasteboardWatcher.write(content)
            case .file(let url): PasteboardWatcher.write(fileURL: url)
            }
        } else {
            var texts: [String] = [], files: [URL] = [], images: [URL] = []
            for pick in all {
                switch pick {
                case .clip(let id):
                    guard let clip = store.clip(id: id) else { continue }
                    if clip.kind == .image { images.append(clip.imageURL) }
                    else { texts.append(clip.text ?? "") }
                case .snippet(let content): texts.append(content)
                case .file(let url): files.append(url)
                }
            }
            picks = []
            // 文字と画像・ファイルを 1 回で貼ると、多くのアプリは文字を読まない。文字を貼ってから画像・ファイルを貼る
            let mixed = !texts.isEmpty && !(files.isEmpty && images.isEmpty)
            if mixed && Paster.isTrusted {
                requestPaste([
                    { PasteboardWatcher.write(texts: texts, fileURLs: [], imagePNGs: []) },
                    { PasteboardWatcher.write(texts: [], fileURLs: files, imagePNGs: images) },
                ], force: true)
                return
            }
            if mixed { Paster.promptIfNeeded() }
            PasteboardWatcher.write(texts: texts, fileURLs: files, imagePNGs: images)
        }
        picks = []
        requestPaste()
    }

    /// 貼り付けの手順。手順ごとにクリップボードに入れてから ⌘V を送る。空ならクリップボードに入れ済みのものを 1 回貼る
    private var pasteSteps: [() -> Void] = []

    /// 貼り付けがオン (または force) のときだけ、ポップアップの最中なら閉じてから、ステータスバーのメニューならすぐに貼り付ける。
    /// オフなら何もしない (ポップアップを閉じると元のアプリに戻る)
    private func requestPaste(_ steps: [() -> Void] = [], force: Bool = false) {
        guard force || Settings.pasteAfterSelect else { return }
        pasteSteps = steps
        pendingPaste = true
        if !isPopUpOpen { paste() }
    }

    private func paste() {
        pendingPaste = false
        let app = previousApp
        previousApp = nil
        app?.activate()
        let steps = pasteSteps.isEmpty ? [{}] : pasteSteps
        pasteSteps = []
        runPasteSteps(steps[...], after: app == nil ? 0.05 : 0.15)
    }

    /// 貼り先がクリップボードを読み終える前に次を入れないよう、手順の間を空ける
    private func runPasteSteps(_ steps: ArraySlice<() -> Void>, after delay: TimeInterval) {
        guard let step = steps.first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            step()
            Paster.sendCommandV()
            self?.runPasteSteps(steps.dropFirst(), after: 0.4)
        }
    }

    // MARK: コマンド

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "履歴をすべて消しますか？"
        alert.addButton(withTitle: "消す")
        alert.addButton(withTitle: "キャンセル")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { store.clear() }
    }

    @objc private func editSnippets() { SnippetStore.openInEditor() }

    @objc private func openSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController { [weak self] in self?.store.trim() }
        }
        settingsWindow?.show()
    }

    // MARK: 部品

    private func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        item.isEnabled = false
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func command(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func folder(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        item.submenu = submenu
        return item
    }

    static func menuTitle(_ text: String) -> String {
        let flat = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return flat.count > Settings.titleLength ? String(flat.prefix(Settings.titleLength)) + "…" : flat
    }

    static func thumbnail(_ image: NSImage, height: CGFloat) -> NSImage {
        let ratio = image.size.height > 0 ? image.size.width / image.size.height : 1
        let size = NSSize(width: min(height * ratio, height * 4), height: height)
        return NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
