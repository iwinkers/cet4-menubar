import Cocoa
import AVFoundation
import WebKit

let siteURLString = "https://4kqhmdv8xdwku.doubao.link/app/app_17g16v66kct"
let apiURLString = siteURLString + "/api/english/today"
let launchAgentID = "com.youngmister.cet4menubar"
let appVersion = "2.9.6"

// MARK: - 数据模型

struct Word: Codable {
    let w: String
    let us: String
    let uk: String
    let m: String
    let p: String?
    let pc: String?
    let e: String?
    let ec: String?

    init(w: String, us: String = "", uk: String = "", m: String = "",
         p: String? = nil, pc: String? = nil, e: String? = nil, ec: String? = nil) {
        self.w = w
        self.us = us
        self.uk = uk
        self.m = m
        self.p = p
        self.pc = pc
        self.e = e
        self.ec = ec
    }
}

struct SyncError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

struct SyncDay: Codable {
    var date: String
    var words: [Word]
    var fetchedAt: String
}

func dayKey(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: date)
}

func dayIndex(_ date: Date = Date()) -> Int {
    let cal = Calendar(identifier: .gregorian)
    let start = cal.startOfDay(for: date)
    let ref = cal.date(from: DateComponents(year: 2026, month: 1, day: 1)) ?? start
    return cal.dateComponents([.day], from: ref, to: start).day ?? 0
}

func clockText(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f.string(from: date)
}

// MARK: - 背景

/// 不透明背景：避免毛玻璃材质在窗口激活/失活时改变文字渲染（字重、明暗跳变）
final class CardBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

// MARK: - 气泡内容



func dlog(_ msg: String) {
    let line = "[\(Date())] \(msg)\n"
    let url = URL(fileURLWithPath: "/tmp/cet4.log")
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        try? h.close()
    } else {
        try? line.data(using: .utf8)?.write(to: url)
    }
}

final class GlassRimView: NSView {
    private let radius: CGFloat
    init(cornerRadius: CGFloat) {
        radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = cornerRadius
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let inset = bounds.insetBy(dx: 0.75, dy: 0.75)
        let path = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let cgPath = CGPath(roundedRect: inset, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 镜面高光：从左上方的强反光渐变到右下方的微弱冷光
        ctx.saveGState()
        ctx.addPath(cgPath)
        ctx.setLineWidth(1.6)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let edgeGradient = NSGradient(colors: [
            NSColor.white.withAlphaComponent(dark ? 0.55 : 0.75),
            NSColor.white.withAlphaComponent(dark ? 0.06 : 0.12)
        ])
        edgeGradient?.draw(in: bounds, angle: -55)
        ctx.restoreGState()

        // 顶部液体高光
        ctx.saveGState()
        ctx.addPath(cgPath)
        ctx.clip()
        let topHeight = min(bounds.height, 110)
        let sheen = NSGradient(colors: [
            NSColor.white.withAlphaComponent(dark ? 0.20 : 0.30),
            NSColor.white.withAlphaComponent(0.02),
            NSColor.white.withAlphaComponent(0.0)
        ])
        sheen?.draw(in: NSRect(x: 0, y: bounds.height - topHeight, width: bounds.width, height: topHeight), angle: -90)

        // 底部内阴影，制造厚度
        let bottomHeight = min(bounds.height * 0.45, 90)
        let innerShadow = NSGradient(colors: [
            NSColor.black.withAlphaComponent(dark ? 0.22 : 0.10),
            NSColor.black.withAlphaComponent(0.0)
        ])
        innerShadow?.draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: bottomHeight), angle: 90)
        ctx.restoreGState()

        // 左上角弧光
        ctx.saveGState()
        ctx.addPath(cgPath)
        ctx.clip()
        let glow = NSGradient(colors: [
            NSColor.white.withAlphaComponent(dark ? 0.22 : 0.32),
            NSColor.white.withAlphaComponent(0.0)
        ])
        glow?.draw(in: NSRect(x: -40, y: bounds.height - 120, width: 170, height: 120), angle: -35)
        ctx.restoreGState()

        NSColor.black.withAlphaComponent(0.001).setFill()
        path.fill()
    }
}

enum GlassSetting {
    static let key = "glassStrength"
    static let fallback: Double = 0.2
    static var value: Double {
        if let v = UserDefaults.standard.object(forKey: key) as? Double { return min(max(v, 0), 1) }
        return fallback
    }
    static func set(_ v: Double) { UserDefaults.standard.set(min(max(v, 0), 1), forKey: key) }
}

final class CardController: NSViewController {
    private let wordLabel = NSTextField(labelWithString: "")
    private let usLabel = NSTextField(labelWithString: "")
    private let ukLabel = NSTextField(labelWithString: "")
    private let meaningLabel = NSTextField(wrappingLabelWithString: "")
    private let exampleEnLabel = NSTextField(wrappingLabelWithString: "")
    private let exampleCnLabel = NSTextField(wrappingLabelWithString: "")
    private let cnRow = NSView()
    private let phraseLabel = NSTextField(wrappingLabelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let speakButton = NSButton()
    private let nextButton = NSButton()
    private let openButton = NSButton()

    var onSpeak: (() -> Void)?
    var onNext: (() -> Void)?
    var onOpen: (() -> Void)?

    private let width: CGFloat = 384
    private var glassViewRef: Any?
    private var infoStack: NSStackView!
    private let infoDivider = NSBox()

    func applyGlassStrength(_ v: Double) {
        guard #available(macOS 26.0, *), let g = glassViewRef as? NSGlassEffectView else { return }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let alpha = 0.02 + 0.16 * min(max(v, 0), 1)
        g.tintColor = dark ? NSColor.black.withAlphaComponent(alpha) : NSColor.white.withAlphaComponent(alpha)
    }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        let glassHost: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = 22
            if #available(macOS 27.0, *) { glass.effectIsInteractive = false }
            glassViewRef = glass
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            glass.tintColor = dark ? NSColor.black.withAlphaComponent(0.04) : NSColor.white.withAlphaComponent(0.05)
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView = root
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
                root.topAnchor.constraint(equalTo: glass.topAnchor),
                root.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
            ])
            glassHost = glass
        } else {
            let fx = NSVisualEffectView()
            fx.material = .hudWindow
            fx.blendingMode = .behindWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = 18
            fx.layer?.masksToBounds = true
            fx.translatesAutoresizingMaskIntoConstraints = false
            fx.addSubview(root)
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                root.topAnchor.constraint(equalTo: fx.topAnchor),
                root.bottomAnchor.constraint(equalTo: fx.bottomAnchor)
            ])
            glassHost = fx
        }

        wordLabel.font = .systemFont(ofSize: 30, weight: .semibold)
        wordLabel.textColor = .labelColor
        wordLabel.lineBreakMode = .byTruncatingTail

        usLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        usLabel.textColor = .secondaryLabelColor
        usLabel.lineBreakMode = .byTruncatingTail

        ukLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        ukLabel.textColor = .tertiaryLabelColor
        ukLabel.lineBreakMode = .byTruncatingTail

        meaningLabel.font = .systemFont(ofSize: 15, weight: .regular)
        meaningLabel.textColor = .labelColor
        meaningLabel.maximumNumberOfLines = 0
        meaningLabel.preferredMaxLayoutWidth = width - 36

        exampleEnLabel.font = .systemFont(ofSize: 14, weight: .regular)
        exampleEnLabel.textColor = .labelColor
        exampleEnLabel.maximumNumberOfLines = 0
        exampleEnLabel.preferredMaxLayoutWidth = width - 36

        exampleCnLabel.font = .systemFont(ofSize: 13, weight: .regular)
        exampleCnLabel.textColor = .secondaryLabelColor
        exampleCnLabel.maximumNumberOfLines = 0
        exampleCnLabel.lineBreakMode = .byWordWrapping
        exampleCnLabel.cell?.wraps = true
        exampleCnLabel.cell?.isScrollable = false
        exampleCnLabel.preferredMaxLayoutWidth = width - 36

        phraseLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        phraseLabel.textColor = .secondaryLabelColor
        phraseLabel.maximumNumberOfLines = 0
        phraseLabel.preferredMaxLayoutWidth = width - 36

        footerLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        footerLabel.textColor = .tertiaryLabelColor

        for l in [wordLabel, usLabel, ukLabel, meaningLabel, exampleEnLabel, exampleCnLabel, phraseLabel, footerLabel] {
            l.isSelectable = false
            l.isEditable = false
            l.refusesFirstResponder = true
        }

        infoDivider.boxType = .separator
        infoDivider.translatesAutoresizingMaskIntoConstraints = false

        exampleCnLabel.translatesAutoresizingMaskIntoConstraints = false
        cnRow.addSubview(exampleCnLabel)
        NSLayoutConstraint.activate([
            exampleCnLabel.leadingAnchor.constraint(equalTo: cnRow.leadingAnchor, constant: 12),
            exampleCnLabel.trailingAnchor.constraint(equalTo: cnRow.trailingAnchor),
            exampleCnLabel.topAnchor.constraint(equalTo: cnRow.topAnchor),
            exampleCnLabel.bottomAnchor.constraint(equalTo: cnRow.bottomAnchor)
        ])

        infoStack = NSStackView(views: [phraseLabel, infoDivider, exampleEnLabel, cnRow])
        infoStack.orientation = .vertical
        infoStack.alignment = .width
        infoStack.spacing = 7
        infoStack.detachesHiddenViews = true
        for l in [exampleEnLabel, cnRow, phraseLabel, infoDivider] {
            l.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true
        }

        speakButton.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "发音")
        speakButton.focusRingType = .none
        speakButton.isBordered = false
        speakButton.imagePosition = .imageOnly
        speakButton.contentTintColor = .controlAccentColor
        speakButton.target = self
        speakButton.action = #selector(speakTapped)
        speakButton.toolTip = "播放发音"
        speakButton.translatesAutoresizingMaskIntoConstraints = false

        nextButton.title = "换一个"
        nextButton.bezelStyle = .rounded
        nextButton.controlSize = .regular
        nextButton.font = .systemFont(ofSize: 13, weight: .medium)
        nextButton.focusRingType = .none
        nextButton.target = self
        nextButton.action = #selector(nextTapped)

        openButton.title = "在网站中打开"
        openButton.bezelStyle = .rounded
        openButton.controlSize = .regular
        openButton.font = .systemFont(ofSize: 13, weight: .medium)
        openButton.focusRingType = .none
        openButton.target = self
        openButton.action = #selector(openTapped)

        let ipaRow = NSStackView(views: [usLabel, ukLabel])
        ipaRow.orientation = .horizontal
        ipaRow.spacing = 10
        ipaRow.alignment = .firstBaseline

        let titleRow = NSStackView(views: [wordLabel, speakButton])
        titleRow.orientation = .horizontal
        titleRow.spacing = 8
        titleRow.alignment = .centerY
        titleRow.setHuggingPriority(.defaultLow, for: .horizontal)
        wordLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        speakButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        speakButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        let divider = NSBox()
        divider.boxType = .separator

        let buttonRow = NSStackView(views: [nextButton, openButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8
        buttonRow.distribution = .fillEqually

        let stack = NSStackView(views: [titleRow, ipaRow, meaningLabel, infoStack, divider, footerLabel, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.setCustomSpacing(3, after: titleRow)
        stack.setCustomSpacing(12, after: meaningLabel)
        stack.setCustomSpacing(12, after: infoStack)
        stack.setCustomSpacing(10, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false

        titleRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        meaningLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        infoStack.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            root.widthAnchor.constraint(equalToConstant: width)
        ])

        self.view = glassHost
    }

    func render(_ word: Word, footer: String, nextTitle: String = "换一个") {
        wordLabel.stringValue = word.w
        usLabel.stringValue = word.us.isEmpty ? "" : "美 \(word.us)"
        ukLabel.stringValue = word.uk.isEmpty ? "" : "英 \(word.uk)"
        meaningLabel.stringValue = word.m

        if let en = word.e, !en.isEmpty {
            let isSentence = en.hasSuffix(".") || en.hasSuffix("!") || en.hasSuffix("?")
            exampleEnLabel.stringValue = isSentence ? "“" + en + "”" : en
            exampleEnLabel.isHidden = false
        } else {
            exampleEnLabel.stringValue = ""
            exampleEnLabel.isHidden = true
        }
        if let cn = word.ec, !cn.isEmpty {
            exampleCnLabel.attributedStringValue = CardController.translationText(cn)
            exampleCnLabel.invalidateIntrinsicContentSize()
            cnRow.isHidden = false
        } else {
            exampleCnLabel.stringValue = ""
            cnRow.isHidden = true
        }
        let hasPhrase = !(word.p ?? "").isEmpty
        let hasExample = !(word.e ?? "").isEmpty
        infoDivider.isHidden = !(hasPhrase && hasExample)

        if let ph = word.p, !ph.isEmpty {
            let cnPart = (word.pc ?? "")
            phraseLabel.attributedStringValue = CardController.phraseText(ph, cnPart)
            phraseLabel.isHidden = false
        } else {
            phraseLabel.stringValue = ""
            phraseLabel.isHidden = true
        }

        footerLabel.stringValue = footer
        nextButton.title = nextTitle
        nextButton.attributedTitle = NSAttributedString(string: nextTitle, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium)
        ])
        view.layoutSubtreeIfNeeded()
    }

    var fittingSize: NSSize {
        view.layoutSubtreeIfNeeded()
        return view.fittingSize
    }

    @objc private func speakTapped() { onSpeak?() }
    @objc private func nextTapped() { onNext?() }
    @objc private func openTapped() { onOpen?() }

    // MARK: 文案样式

    /// 例句中文翻译：小一号、更浅、整段缩进，视觉上从属于上面那句英文
    static func translationText(_ cn: String) -> NSAttributedString {
        return NSAttributedString(string: cn, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ])
    }

    /// 短语：标签 + 加粗英文 + 浅色中文，和例句翻译明显区分
    static func phraseText(_ en: String, _ cn: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: "短语", attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .kern: 0.6
        ]))
        out.append(NSAttributedString(string: "  ", attributes: [
            .font: NSFont.systemFont(ofSize: 11)
        ]))
        out.append(NSAttributedString(string: en, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]))
        if !cn.isEmpty {
            out.append(NSAttributedString(string: "  " + cn, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ]))
        }
        return out
    }
}

// MARK: - 账号同步（WKWebView 内 SSO 登录 + 页面上下文取数）

final class SyncManager: NSObject, WKNavigationDelegate {
    static let shared = SyncManager()

    private var webView: WKWebView?
    private var window: NSWindow?
    private var pollTimer: Timer?
    private var attempts = 0
    private var maxAttempts = 1
    private var finished = false
    private var completion: ((Result<[Word], SyncError>) -> Void)?

    var isBusy: Bool { completion != nil }

    func start(interactive: Bool, completion: @escaping (Result<[Word], SyncError>) -> Void) {
        if isBusy {
            completion(.failure(SyncError("同步正在进行中")))
            return
        }
        self.completion = completion
        self.finished = false
        self.attempts = 0
        self.maxAttempts = interactive ? 120 : 90  // 交互等 2 分钟；静默也给足 70 秒以上，避免冷启动必然超时

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 660), configuration: cfg)
        wv.navigationDelegate = self
        webView = wv

        if interactive {
            let win = NSWindow(contentRect: wv.frame,
                               styleMask: [.titled, .closable],
                               backing: .buffered,
                               defer: false)
            win.title = "登录后自动同步（关闭窗口即取消）"
            win.contentView = wv
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            win.level = .floating
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            window = win
        }

        wv.load(URLRequest(url: URL(string: siteURLString)!))
        startPolling(interval: interactive ? 1.5 : 1.0)
    }

    private func startPolling(interval: TimeInterval) {
        pollTimer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        pollTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func tick() {
        guard !finished else { return }
        attempts += 1
        if attempts > maxAttempts {
            finish(.failure(SyncError("超时：请确认已在弹出的窗口里完成登录")))
            return
        }
        probe()
    }

    private func probe() {
        guard let wv = webView, !finished else { return }
        let js = """
        const m = document.cookie.match(/(?:^|; )suda-csrf-token=([^;]+)/);
        const headers = {};
        if (m) { headers['x-suda-csrf-token'] = decodeURIComponent(m[1]); }
        try {
            const res = await fetch(API, {credentials: 'include', headers: headers});
            if (!res.ok) { return {ok: false, status: res.status}; }
            const j = await res.json();
            return {ok: true, data: j};
        } catch (e) {
            return {ok: false, error: String(e)};
        }
        """
        wv.callAsyncJavaScript(js, arguments: ["API": apiURLString], in: nil, in: .page) { [weak self] result in
            guard let self, !self.finished else { return }
            switch result {
            case .success(let value):
                guard let dict = value as? [String: Any], let ok = dict["ok"] as? Bool else { return }
                guard ok else { return }
                guard let data = dict["data"] as? [String: Any],
                      let arr = data["words"] as? [[String: Any]] else { return }
                let words: [Word] = arr.compactMap { d in
                    guard let w = d["w"] as? String else { return nil }
                    return Word(w: w,
                                us: (d["ph"] as? String) ?? "",
                                uk: "",
                                m: (d["m"] as? String) ?? "",
                                p: (d["phraseEn"] as? String),
                                pc: (d["phraseCn"] as? String),
                                e: (d["en"] as? String),
                                ec: (d["cn"] as? String))
                }
                if words.isEmpty {
                    return
                }
                self.finish(.success(words))
            case .failure:
                return
            }
        }
    }

    private func finish(_ result: Result<[Word], SyncError>) {
        guard !finished else { return }
        finished = true
        pollTimer?.invalidate()
        pollTimer = nil
        let cb = completion
        completion = nil
        window?.orderOut(nil)
        window?.delegate = nil
        window = nil
        webView?.navigationDelegate = nil
        webView = nil
        cb?(result)
    }
}

extension SyncManager: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if !finished && completion != nil {
            finish(.failure(SyncError("已取消登录")))
        }
    }
}

// MARK: - 本地同步缓存

enum SyncStore {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let dir = base.appendingPathComponent("CET4MenuBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sync.json")
    }

    static func load() -> SyncDay? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(SyncDay.self, from: data)
    }

    static func save(_ day: SyncDay) {
        if let data = try? JSONEncoder().encode(day) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - 内置更新检查

struct RemoteRelease {
    let version: String
    let dmg: String
    let notes: String?
}

func versionParts(_ s: String) -> [Int] {
    s.split(separator: ".").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
}

func versionNewer(_ remote: String, than local: String) -> Bool {
    let a = versionParts(remote)
    let b = versionParts(local)
    for i in 0..<max(a.count, b.count) {
        let x = i < a.count ? a[i] : 0
        let y = i < b.count ? b[i] : 0
        if x != y { return x > y }
    }
    return false
}

let releasePageURLString = "https://4kqhmdv8xdwku.doubao.link/app/app_17kzhm7n2pm/"

/// 自动更新开关：开启后启动、唤醒和每 6 小时各比对一次远端版本，
/// 发现新版直接下载覆盖，不再弹窗询问。
enum AutoUpdateSetting {
    static let key = "autoUpdateEnabled"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static func toggle() { isOn = !isOn }
}

final class UpdateChecker {
    static let shared = UpdateChecker()

    private var running = false
    var isBusy: Bool { running }

    func check(completion: @escaping (Result<RemoteRelease, SyncError>) -> Void) {
        if running {
            completion(.failure(SyncError("正在检查更新…")))
            return
        }
        guard let url = URL(string: releasePageURLString) else {
            completion(.failure(SyncError("版本清单地址无效")))
            return
        }
        running = true
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] data, _, error in
            DispatchQueue.main.async {
                self?.running = false
                if let error {
                    completion(.failure(SyncError("连不上服务器：\(error.localizedDescription)")))
                    return
                }
                guard let data, let html = String(data: data, encoding: .utf8), !html.isEmpty else {
                    completion(.failure(SyncError("版本清单返回为空")))
                    return
                }
                guard let ver = UpdateChecker.field("version", in: html),
                      let dmg = UpdateChecker.field("dmg", in: html) else {
                    completion(.failure(SyncError("版本清单解析失败")))
                    return
                }
                let notes = UpdateChecker.field("notes", in: html)
                completion(.success(RemoteRelease(version: ver, dmg: dmg, notes: notes)))
            }
        }.resume()
    }

    static func field(_ key: String, in text: String) -> String? {
        let pattern = "\"\(key)\"\\s*:\\s*\"([^\"]*)\""
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

// MARK: - 一键下载覆盖

final class UpdateInstaller: NSObject, URLSessionDownloadDelegate {
    static let shared = UpdateInstaller()

    private var session: URLSession?
    private var release: RemoteRelease?
    private var loadingWindow: NSWindow?
    private var loadingLabel: NSTextField?
    private var bar: NSProgressIndicator?
    private var cancelButton: NSButton?
    private var running = false

    var isRunning: Bool { running }

    /// 调试用：进度窗上是否挂上了取消按钮
    var hasCancelButton: Bool { cancelButton != nil }
    func debugCancel() { cancelPressed() }

    func begin(_ rel: RemoteRelease) {
        if running { return }
        running = true
        release = rel
        showLoading("正在下载 v\(rel.version)…")
        guard let url = URL(string: rel.dmg) else {
            fail("下载地址无效")
            return
        }
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
        session = s
        s.downloadTask(with: url).resume()
    }

    // MARK: 进度窗

    private func showLoading(_ text: String) {
        if loadingWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 138),
                             styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            w.level = .modalPanel
            w.isReleasedWhenClosed = false

            let effect = NSVisualEffectView(frame: w.contentView?.bounds ?? .zero)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 16
            effect.layer?.masksToBounds = true
            effect.autoresizingMask = [.width, .height]

            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .labelColor
            label.frame = NSRect(x: 22, y: 96, width: 276, height: 20)
            label.autoresizingMask = [.width]

            let b = NSProgressIndicator(frame: NSRect(x: 22, y: 68, width: 276, height: 8))
            b.style = .bar
            b.isIndeterminate = false
            b.minValue = 0
            b.maxValue = 1
            b.doubleValue = 0
            b.controlSize = .small

            let cancel = NSButton(title: "取消", target: self, action: #selector(cancelPressed))
            cancel.bezelStyle = .rounded
            cancel.controlSize = .regular
            cancel.font = .systemFont(ofSize: 12)
            cancel.frame = NSRect(x: 226, y: 20, width: 72, height: 26)
            cancel.autoresizingMask = [.minXMargin, .maxYMargin]

            effect.addSubview(label)
            effect.addSubview(b)
            effect.addSubview(cancel)
            w.contentView = effect
            w.center()
            loadingWindow = w
            loadingLabel = label
            bar = b
            cancelButton = cancel
        }
        loadingLabel?.stringValue = text
        loadingWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func cancelPressed() {
        // 只在下载阶段可取消；解压/替换已经交给脚本，此时按钮已禁用
        session?.invalidateAndCancel()
        session = nil
        release = nil
        running = false
        closeLoading()
    }

    private func closeLoading() {
        loadingWindow?.orderOut(nil)
        loadingWindow = nil
        loadingLabel = nil
        bar = nil
        cancelButton = nil
    }

    private func setProgress(_ v: Double) {
        bar?.doubleValue = max(0, min(1, v))
    }

    private func fail(_ message: String) {
        running = false
        session = nil
        closeLoading()
        let a = NSAlert()
        a.messageText = "更新失败"
        a.informativeText = message
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: URLSession

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard running, totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        setProgress(p)
        if let rel = release {
            loadingLabel?.stringValue = "正在下载 v\(rel.version)…  \(Int(p * 100))%"
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard running else { return }
        let dmgPath = NSTemporaryDirectory() + "cet4-update.dmg"
        try? FileManager.default.removeItem(atPath: dmgPath)
        do {
            try FileManager.default.moveItem(at: location, to: URL(fileURLWithPath: dmgPath))
        } catch {
            fail("保存安装包失败：\(error.localizedDescription)")
            return
        }
        loadingLabel?.stringValue = "正在校验安装包…"
        setProgress(1)
        install(dmgPath: dmgPath)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, running {
            fail("下载中断：\(error.localizedDescription)")
        }
    }

    // MARK: 覆盖安装

    @discardableResult
    private func runTool(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func install(dmgPath: String) {
        guard let rel = release else { return }
        let mountPoint = NSTemporaryDirectory() + "cet4-update-mount"
        let stage = NSTemporaryDirectory() + "cet4-update-app"

        try? FileManager.default.removeItem(atPath: mountPoint)
        try? FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: stage)
        try? FileManager.default.createDirectory(atPath: stage, withIntermediateDirectories: true)

        loadingLabel?.stringValue = "正在解压安装包…"
        // 包已下载完，从这一步开始不再允许取消
        cancelButton?.isEnabled = false
        let st = runTool("/usr/bin/hdiutil", ["attach", "-nobrowse", "-quiet", "-mountpoint", mountPoint, dmgPath])
        guard st == 0 else {
            fail("无法挂载安装包（hdiutil \(st)）")
            return
        }

        let items = (try? FileManager.default.contentsOfDirectory(atPath: mountPoint)) ?? []
        guard let appName = items.first(where: { $0.hasSuffix(".app") }) else {
            runTool("/usr/bin/hdiutil", ["detach", mountPoint, "-quiet"])
            fail("安装包里没有找到 App")
            return
        }

        let srcApp = mountPoint + "/" + appName
        let stagedApp = stage + "/" + appName
        let copyStatus = runTool("/usr/bin/ditto", [srcApp, stagedApp])
        runTool("/usr/bin/hdiutil", ["detach", mountPoint, "-quiet"])
        guard copyStatus == 0 else {
            fail("复制安装包内容失败")
            return
        }

        // 校验解出来的版本号确实比当前新
        let plistPath = stagedApp + "/Contents/Info.plist"
        let stagedVersion = (NSDictionary(contentsOfFile: plistPath)?["CFBundleShortVersionString"] as? String) ?? ""
        guard !stagedVersion.isEmpty, !versionNewer(appVersion, than: stagedVersion) else {
            fail("安装包版本校验未通过（包内 v\(stagedVersion.isEmpty ? "未知" : stagedVersion)）")
            return
        }

        loadingLabel?.stringValue = "正在替换并重启…"
        let scriptPath = NSTemporaryDirectory() + "cet4-update.sh"
        let script = """
        #!/bin/sh
        exec >>/tmp/cet4-update.log 2>&1
        echo "=== 更新 $(date) ==="
        i=0
        while [ $i -lt 80 ]; do
          pgrep -f "/Applications/四级单词.app/Contents/MacOS/CET4MenuBar" >/dev/null || break
          sleep 0.25
          i=$((i+1))
        done
        rm -rf "/Applications/四级单词.app.new"
        /usr/bin/ditto "\(stagedApp)" "/Applications/四级单词.app.new" || { echo "复制失败"; exit 1; }
        rm -rf "/Applications/四级单词.app"
        mv "/Applications/四级单词.app.new" "/Applications/四级单词.app" || exit 1
        /usr/bin/xattr -dr com.apple.quarantine "/Applications/四级单词.app" 2>/dev/null
        /usr/bin/open -a "/Applications/四级单词.app"
        rm -rf "\(stage)" "\(dmgPath)" "$0"
        exit 0
        """
        do {
            try script.write(to: URL(fileURLWithPath: scriptPath), atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)
        } catch {
            fail("写入更新脚本失败：\(error.localizedDescription)")
            return
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [scriptPath]
        do {
            try p.run()
        } catch {
            fail("启动更新脚本失败：\(error.localizedDescription)")
            return
        }

        UserDefaults.standard.set(rel.version, forKey: "skippedUpdateVersion")
        // 让脚本接手：退出当前进程
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.terminate(nil)
        }
    }
}

// MARK: - 主逻辑

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: NSPanel?
    private var outsideMonitor: Any?
    private var card: CardController!
    private var words: [Word] = []
    private var synth = AVSpeechSynthesizer()
    private var timer: Timer?
    private var currentDay = ""
    private var synced: SyncDay?
    private var lastSyncStatus = "未同步"
    private var silentRetryCount = 0
    private var retryTimer: Timer?
    private var updateTimer: Timer?
    private var settingsWindow: NSWindow?
    private var glassSlider: NSSlider?
    private var glassValueLabel: NSTextField?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 调试钩子：--auto-update status|on|off
        if let idx = CommandLine.arguments.firstIndex(of: "--auto-update") {
            let arg = CommandLine.arguments.count > idx + 1 ? CommandLine.arguments[idx + 1] : "status"
            if arg == "on" { AutoUpdateSetting.isOn = true }
            if arg == "off" { AutoUpdateSetting.isOn = false }
            print("autoUpdate=\(AutoUpdateSetting.isOn ? "on" : "off")")
            exit(0)
        }

        loadWords()
        synced = SyncStore.load()
        buildStatusItem()
        buildPopover()
        card.applyGlassStrength(GlassSetting.value)
        setupAdaptiveIcon()
        removeLegacyLaunchAgent()
        refresh(force: true)

        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            if dayKey() != self.currentDay {
                self.silentRetryCount = 0
                self.refresh(force: true)
                self.autoSyncIfNeeded()
            }
        }
        RunLoop.main.add(timer!, forMode: .common)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.silentRetryCount = 0
            self.refresh(force: true)
            if !self.isSyncedToday { self.autoSyncIfNeeded() }
            if AutoUpdateSetting.isOn { self.checkUpdate(manual: false) }
        }

        // 自动更新开着时，每 6 小时比一次远端版本
        let ut = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            guard AutoUpdateSetting.isOn else { return }
            self?.checkUpdate(manual: false)
        }
        RunLoop.main.add(ut, forMode: .common)
        updateTimer = ut

        if CommandLine.arguments.contains("--sync-login") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.runSync(interactive: true) }
        }

        if CommandLine.arguments.contains("--sync-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.autoSyncIfNeeded(forced: true) }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in self?.autoSyncIfNeeded() }
        }

        if CommandLine.arguments.contains("--menu-preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.menuPreviewNow() }
        }

        if CommandLine.arguments.contains("--cancel-probe") {
            UpdateChecker.shared.check { result in
                switch result {
                case .success(let rel):
                    UpdateInstaller.shared.begin(rel)
                    print("download started, cancelButton=\(UpdateInstaller.shared.hasCancelButton)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        UpdateInstaller.shared.debugCancel()
                        print("after cancel: running=\(UpdateInstaller.shared.isRunning), button=\(UpdateInstaller.shared.hasCancelButton)")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { exit(0) }
                    }
                case .failure(let e):
                    print("check failed: \(e.localizedDescription)")
                    exit(1)
                }
            }
        }

        if CommandLine.arguments.contains("--dump-menu") {
            for it in makeMenu().items {
                if it.isSeparatorItem { print("———") }
                else if it.view != nil { print("（滑杆控件）") }
                else { print("\(it.state == .on ? "[✓] " : "[ ] ")\(it.title)") }
            }
            exit(0)
        }

        if CommandLine.arguments.contains("--glass-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.showGlassSettings() }
        }

        if CommandLine.arguments.contains("--show-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, let button = self.statusItem.button else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.showPanel(anchor: button)
            }
        }

        if CommandLine.arguments.contains("--check-update") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.checkUpdate(manual: true)
            }
        } else if CommandLine.arguments.contains("--menu-preview") {
            // 预览调试时不弹更新提示
        } else {
            // 启动后静默比对远端版本号
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                self?.checkUpdate(manual: false)
            }
        }
    }

    // MARK: 更新检查

    /// 调试时可把本地版本临时当成别的版本（用来验证更新链路）
    var comparedLocalVersion: String {
        ProcessInfo.processInfo.environment["CET4_LOCAL_VERSION"] ?? appVersion
    }

    private func checkUpdate(manual: Bool) {
        if UpdateInstaller.shared.isRunning { return }
        UpdateChecker.shared.check { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let rel):
                if versionNewer(rel.version, than: self.comparedLocalVersion) {
                    // 开了自动更新就静默装：不看「稍后」记录，也不再弹窗
                    if CommandLine.arguments.contains("--install-update") || AutoUpdateSetting.isOn {
                        UpdateInstaller.shared.begin(rel)
                        return
                    }
                    let skipped = UserDefaults.standard.string(forKey: "skippedUpdateVersion")
                    if manual || skipped != rel.version || self.comparedLocalVersion != appVersion {
                        self.offerUpdate(rel)
                    }
                } else if manual {
                    self.simpleAlert("已是最新版本", "当前 v\(appVersion) 已经是最新版本。")
                }
            case .failure(let err):
                if manual {
                    self.simpleAlert("检查更新失败", err.message)
                }
            }
        }
    }

    private func offerUpdate(_ rel: RemoteRelease) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "发现新版本 v\(rel.version)"
        var text = ""
        if let notes = rel.notes, !notes.isEmpty { text += notes + "\n\n" }
        text += "当前版本 v\(appVersion)。点「立即更新」会自动下载并覆盖安装，装好后自动重启。"
        a.informativeText = text
        a.addButton(withTitle: "立即更新")
        a.addButton(withTitle: "稍后")
        if a.runModal() == .alertFirstButtonReturn {
            UpdateInstaller.shared.begin(rel)
        } else {
            UserDefaults.standard.set(rel.version, forKey: "skippedUpdateVersion")
        }
    }

    private func simpleAlert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "好")
        a.runModal()
    }


    // MARK: 图标适配

    private func setupAdaptiveIcon() {
        applyIconForAppearance()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self?.applyIconForAppearance()
                self?.card.applyGlassStrength(GlassSetting.value)
            }
        }
    }

    private func applyIconForAppearance() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let name = dark ? "AppIconDark" : "AppIconLight"
        guard let url = Bundle.main.url(forResource: name, withExtension: "icns"),
              let image = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = image
    }

    private func loadWords() {
        guard let url = Bundle.main.url(forResource: "words", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Word].self, from: data),
              !list.isEmpty else {
            words = [Word(w: "loading", m: "词库加载失败")]
            return
        }
        words = list
    }

    // MARK: 液态玻璃浮层

    private func ensurePanel() -> NSPanel {
        if let p = panel { return p }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 384, height: 300),
                        styleMask: [.borderless],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.contentViewController = card
        panel = p
        return p
    }

    private func showPanel(anchor: NSButton) {
        refresh(force: true)
        guard let hostWindow = anchor.window else { return }
        var size = card.fittingSize
        if size.width < 10 || size.height < 10 { size = NSSize(width: 384, height: 300) }
        let p = ensurePanel()
        let btn = hostWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = hostWindow.screen ?? NSScreen.main
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = btn.midX - size.width / 2
        x = min(max(vis.minX + 8, x), vis.maxX - size.width - 8)
        let y = btn.minY - size.height - 4
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        p.alphaValue = 1
        p.makeKeyAndOrderFront(nil)
        installOutsideMonitor()
    }

    private func resizePanel() {
        guard let p = panel, p.isVisible else { return }
        let size = card.fittingSize
        guard size.width > 10, size.height > 10 else { return }
        var frame = p.frame
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        p.setFrame(frame, display: true)
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        removeOutsideMonitor()
    }

    private let pinned = CommandLine.arguments.contains("--pin")

    private func installOutsideMonitor() {
        if pinned { return }
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let p = self.panel, p.isVisible else { return }
            if !p.frame.contains(NSEvent.mouseLocation) { self.hidePanel() }
        }
    }

    private func removeOutsideMonitor() {
        if let m = outsideMonitor {
            NSEvent.removeMonitor(m)
            outsideMonitor = nil
        }
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .noImage
        }
    }

    private func buildPopover() {
        card = CardController()
        card.onSpeak = { [weak self] in self?.speakCurrent() }
        card.onNext = { [weak self] in self?.showNext() }
        card.onOpen = {
            if let url = URL(string: siteURLString) { NSWorkspace.shared.open(url) }
        }
        _ = ensurePanel()
    }

    // MARK: 当前展示集合

    private var isSyncedToday: Bool {
        guard let s = synced else { return false }
        return s.date == dayKey() && !s.words.isEmpty
    }

    private var currentSet: [Word] {
        if isSyncedToday, let s = synced { return s.words }
        return words
    }

    private var storedIndex: Int {
        let key = "override." + dayKey()
        return (UserDefaults.standard.object(forKey: key) as? Int) ?? 0
    }

    private var todayIndex: Int {
        let n = currentSet.count
        guard n > 0 else { return 0 }
        return ((storedIndex % n) + n) % n
    }

    private var currentWord: Word {
        let set = currentSet
        guard !set.isEmpty else { return Word(w: "—", m: "") }
        return set[todayIndex]
    }

    private func refresh(force: Bool) {
        currentDay = dayKey()
        let word = currentWord
        if let button = statusItem.button {
            let font = NSFont.systemFont(ofSize: 13, weight: .medium)
            button.attributedTitle = NSAttributedString(string: word.w, attributes: [.font: font])
            let tip = "\(word.w)  \(word.us)\n\(word.m)"
            button.toolTip = isSyncedToday ? tip + "\n\n账号同步 · 今日 \(currentSet.count) 词" : tip
        }

        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        let dateText = f.string(from: Date())

        let footer: String
        if isSyncedToday {
            footer = "账号同步 · \(todayIndex + 1) / \(currentSet.count) 个  ·  \(dateText)"
        } else {
            footer = "离线词库 · 第 \(todayIndex + 1) / \(currentSet.count) 个  ·  \(dateText)"
        }
        card.render(word, footer: footer, nextTitle: isSyncedToday ? "下一个" : "换一个")
        resizePanel()
    }

    private func speakCurrent() {
        let word = currentWord
        synth.stopSpeaking(at: .immediate)
        let utter = AVSpeechUtterance(string: word.w)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        utter.rate = 0.45
        synth.speak(utter)
    }

    private func showNext() {
        let n = currentSet.count
        guard n > 0 else { return }
        let next = (todayIndex + 1) % n
        UserDefaults.standard.set(next, forKey: "override." + dayKey())
        refresh(force: true)
        resizePanel()
    }

    // MARK: 同步

    private func autoSyncIfNeeded(forced: Bool = false) {
        if isSyncedToday && !forced { return }
        runSync(interactive: false)
    }

    private func runSync(interactive: Bool) {
        guard !SyncManager.shared.isBusy else { return }
        if interactive {
            lastSyncStatus = "等待登录…"
        }
        SyncManager.shared.start(interactive: interactive) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let list):
                let day = SyncDay(date: dayKey(), words: list, fetchedAt: clockText())
                SyncStore.save(day)
                self.synced = day
                self.lastSyncStatus = "已同步 \(list.count) 词 · \(clockText())"
                UserDefaults.standard.set(0, forKey: "override." + dayKey())
                self.refresh(force: true)
                self.resizePanel()
            case .failure(let err):
                self.lastSyncStatus = interactive ? "同步失败：\(err.message)" : "未登录 · 稍后自动重试"
                if interactive {
                    self.refresh(force: true)
                } else {
                    self.scheduleSilentRetry()
                }
            }
        }
    }

    private func scheduleSilentRetry() {
        guard !isSyncedToday, silentRetryCount < 8, SyncManager.shared.isBusy == false else { return }
        silentRetryCount += 1
        retryTimer?.invalidate()
        let t = Timer(timeInterval: 300, repeats: false) { [weak self] _ in
            guard let self else { return }
            if !self.isSyncedToday { self.autoSyncIfNeeded() }
        }
        retryTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func clearSync() {
        try? FileManager.default.removeItem(at: SyncStore.fileURL)
        synced = nil
        lastSyncStatus = "已切回离线词库"
        refresh(force: true)
    }

    // MARK: 交互

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp {
            showMenu()
            return
        }
        if let p = panel, p.isVisible {
            hidePanel()
        } else {
            showPanel(anchor: sender)
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let speak = NSMenuItem(title: "播放发音", action: #selector(menuSpeak), keyEquivalent: "p")
        speak.target = self
        menu.addItem(speak)

        let next = NSMenuItem(title: isSyncedToday ? "下一个单词" : "换一个单词", action: #selector(menuNext), keyEquivalent: "n")
        next.target = self
        menu.addItem(next)

        let open = NSMenuItem(title: "在网站中打开", action: #selector(menuOpen), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)

        menu.addItem(.separator())

        let glassItem = NSMenuItem()
        menu.addItem(glassItem)

        let reset = NSMenuItem(title: "还原默认强度", action: #selector(resetGlass), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)

        menu.addItem(.separator())

        let syncTitle = isSyncedToday ? "重新同步账号（今日已同步）" : "登录并同步账号"
        let sync = NSMenuItem(title: syncTitle, action: #selector(menuSync), keyEquivalent: "s")
        sync.target = self
        menu.addItem(sync)

        let status = NSMenuItem(title: "同步状态：\(lastSyncStatus)", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if isSyncedToday {
            let offline = NSMenuItem(title: "切回离线词库", action: #selector(menuClearSync), keyEquivalent: "")
            offline.target = self
            menu.addItem(offline)
        }

        menu.addItem(.separator())

        let login = NSMenuItem(title: "开机自动启动", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = isLoginEnabled ? .on : .off
        menu.addItem(login)

        let check = NSMenuItem(title: "检查更新…", action: #selector(menuCheckUpdate), keyEquivalent: "")
        check.target = self
        menu.addItem(check)

        let autoUpdate = NSMenuItem(title: "自动更新", action: #selector(toggleAutoUpdate), keyEquivalent: "")
        autoUpdate.target = self
        autoUpdate.state = AutoUpdateSetting.isOn ? .on : .off
        menu.addItem(autoUpdate)

        let ver = NSMenuItem(title: "四级单词 v\(appVersion)", action: nil, keyEquivalent: "")
        ver.isEnabled = false
        menu.addItem(ver)

        let quit = NSMenuItem(title: "退出", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        // 先让菜单按文字条目算出真实宽度，再把滑杆行撑到同一宽度（减去菜单左右内边距）
        menu.update()
        // 菜单里有勾选项时会多出一列勾选位，文字整体右移；滑杆行要跟着对齐
        let hasState = menu.items.contains { $0.state != .off || $0.image != nil }
        glassItem.view = makeMenuGlassView(width: 280,
                                           inset: hasState ? 32 : 14,
                                           trailing: hasState ? 20 : 14)
        return menu
    }

    private func showMenu() {
        statusItem.menu = makeMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuPreviewNow() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        statusItem.menu = makeMenu()
        button.performClick(nil)
    }

    @objc private func menuSpeak() { speakCurrent() }

    // MARK: 外观设置

    private var menuGlassSlider: NSSlider?
    private var menuGlassPct: NSTextField?

    private func makeMenuGlassView(width w: CGFloat, inset left: CGFloat, trailing right: CGFloat) -> NSView {
        let box = NSView(frame: NSRect(x: 0, y: 0, width: w, height: 46))
        box.autoresizingMask = [.width]

        let title = NSTextField(labelWithString: "液态玻璃强度")
        title.font = .systemFont(ofSize: 12, weight: .regular)
        title.textColor = .secondaryLabelColor
        title.frame = NSRect(x: left, y: 26, width: w - left - 74, height: 15)

        let pct = NSTextField(labelWithString: "\(Int(GlassSetting.value * 100))%")
        pct.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pct.textColor = .tertiaryLabelColor
        pct.alignment = .right
        pct.autoresizingMask = [.minXMargin]
        pct.frame = NSRect(x: w - right - 58, y: 26, width: 58, height: 15)

        let s = NSSlider(value: GlassSetting.value, minValue: 0, maxValue: 1,
                         target: self, action: #selector(menuGlassSliderChanged(_:)))
        s.isContinuous = true
        s.controlSize = .small
        s.autoresizingMask = [.width]
        s.frame = NSRect(x: left, y: 3, width: w - left - right, height: 20)
        s.toolTip = "左右拖动调整液态玻璃强度"

        box.addSubview(title)
        box.addSubview(pct)
        box.addSubview(s)
        menuGlassSlider = s
        menuGlassPct = pct
        return box
    }

    @objc private func menuGlassSliderChanged(_ sender: NSSlider) {
        GlassSetting.set(sender.doubleValue)
        card.applyGlassStrength(sender.doubleValue)
        syncGlassControls(sender.doubleValue)
    }

    /// 三处滑杆（词卡 / 右键菜单 / 设置窗口）互相同步
    private func syncGlassControls(_ v: Double) {
        let pct = "\(Int((min(max(v, 0), 1)) * 100))%"
        if let s = menuGlassSlider, abs(s.doubleValue - v) > 0.001 { s.doubleValue = v }
        menuGlassPct?.stringValue = pct
        if let s = glassSlider, abs(s.doubleValue - v) > 0.001 { s.doubleValue = v }
        glassValueLabel?.stringValue = pct
    }

    @objc private func menuGlassSettings() { showGlassSettings() }

    private func showGlassSettings() {
        if settingsWindow == nil { buildGlassSettingsWindow() }
        glassSlider?.doubleValue = GlassSetting.value
        updateGlassValueLabel()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func buildGlassSettingsWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 138),
                         styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "外观"
        w.isReleasedWhenClosed = false
        w.level = .floating

        let title = NSTextField(labelWithString: "液态玻璃强度")
        title.font = .systemFont(ofSize: 13, weight: .medium)

        let valueLabel = NSTextField(labelWithString: "20%")
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        glassValueLabel = valueLabel

        let headRow = NSStackView(views: [title, valueLabel])
        headRow.orientation = .horizontal
        headRow.distribution = .equalSpacing
        headRow.alignment = .centerY

        let slider = NSSlider(value: GlassSetting.value, minValue: 0, maxValue: 1,
                              target: self, action: #selector(glassSliderChanged(_:)))
        slider.isContinuous = true
        slider.controlSize = .regular
        glassSlider = slider

        let hint = NSTextField(labelWithString: "左侧更通透，右侧更厚重")
        hint.font = .systemFont(ofSize: 11, weight: .regular)
        hint.textColor = .tertiaryLabelColor

        let reset = NSButton(title: "还原默认", target: self, action: #selector(resetGlass))
        reset.bezelStyle = .rounded
        reset.controlSize = .small
        reset.font = .systemFont(ofSize: 11)

        let stack = NSStackView(views: [headRow, slider, hint, reset])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            headRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            slider.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        w.contentView = content
        settingsWindow = w
    }

    @objc private func glassSliderChanged(_ sender: NSSlider) {
        GlassSetting.set(sender.doubleValue)
        card.applyGlassStrength(sender.doubleValue)
        syncGlassControls(sender.doubleValue)
    }

    @objc private func resetGlass() {
        GlassSetting.set(GlassSetting.fallback)
        card.applyGlassStrength(GlassSetting.fallback)
        syncGlassControls(GlassSetting.fallback)
    }

    private func updateGlassValueLabel() {
        let pct = Int((glassSlider?.doubleValue ?? GlassSetting.value) * 100)
        glassValueLabel?.stringValue = "\(pct)%"
    }

    @objc private func menuNext() { showNext() }
    @objc private func menuOpen() {
        if let url = URL(string: siteURLString) { NSWorkspace.shared.open(url) }
    }
    @objc private func menuSync() { runSync(interactive: true) }
    @objc private func menuCheckUpdate() { checkUpdate(manual: true) }

    @objc private func toggleAutoUpdate() {
        AutoUpdateSetting.toggle()
        if AutoUpdateSetting.isOn {
            // 开启后立刻比一次，有新版就直接装
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.checkUpdate(manual: false)
            }
        }
    }
    @objc private func menuClearSync() { clearSync() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: 开机启动

    private var agentPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentID).plist")
    }

    private var appBundleURL: URL { Bundle.main.bundleURL }

    /// 旧的 LaunchAgent 指向 .app 里的裸二进制，系统「登录项」里会多出一条
    /// 「CET4MenuBar」+ exec 图标，和 App 本身重复。启动时清掉。
    private func removeLegacyLaunchAgent() {
        guard FileManager.default.fileExists(atPath: agentPlist.path) else { return }
        let bootout = Process()
        bootout.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        bootout.arguments = ["bootout", "gui/\(getuid())/\(launchAgentID)"]
        try? bootout.run()
        let unload = Process()
        unload.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        unload.arguments = ["unload", agentPlist.path]
        try? unload.run()
        try? FileManager.default.removeItem(at: agentPlist)
    }

    /// 用 System Events 读写系统「登录项」：登记的是 .app 本身，
    /// 系统设置里显示的就是 App 名字和 App 图标，也不会再多出一条裸二进制条目。
    @discardableResult
    private func runLoginItemScript(_ source: String) -> (code: Int32, output: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", source]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do { try task.run() } catch { return (-1, "") }
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (task.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private func loginItemPaths() -> [String] {
        let text = runLoginItemScript("tell application \"System Events\" to get path of every login item").output
        guard !text.isEmpty else { return [] }
        return text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var isLoginEnabled: Bool {
        let target = appBundleURL.standardizedFileURL.path
        return loginItemPaths().contains { $0 == target }
    }

    @objc private func toggleLogin() {
        removeLegacyLaunchAgent()
        let path = appBundleURL.path
        if isLoginEnabled {
            runLoginItemScript("tell application \"System Events\" to delete (every login item whose path is \"\(path)\")")
        } else {
            let result = runLoginItemScript("tell application \"System Events\" to make login item at end with properties {path:\"\(path)\", hidden:false}")
            if result.code != 0 {
                simpleAlert("开机自启设置失败",
                            "系统没有接受这次登录项写入。可以到「系统设置 → 通用 → 登录项」手动添加。")
            }
        }
    }
}

// MARK: - 调试入口

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--login"), i + 1 < args.count {
    let action = args[i + 1]
    func osa(_ src: String) -> (code: Int32, output: String) {
        let t = Process()
        t.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        t.arguments = ["-e", src]
        let pipe = Pipe()
        t.standardOutput = pipe
        t.standardError = Pipe()
        do { try t.run() } catch { return (-1, "") }
        t.waitUntilExit()
        return (t.terminationStatus, String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }
    let target = Bundle.main.bundleURL.path
    print("target:", target)
    switch action {
    case "on":
        let r = osa("tell application \"System Events\" to make login item at end with properties {path:\"\(target)\", hidden:false}")
        print("code=\(r.code) out=\(r.output.trimmingCharacters(in: .whitespacesAndNewlines))")
    case "off":
        let r = osa("tell application \"System Events\" to delete (every login item whose path is \"\(target)\")")
        print("code=\(r.code) out=\(r.output.trimmingCharacters(in: .whitespacesAndNewlines))")
    case "reset":
        _ = osa("tell application \"System Events\" to delete (every login item whose path is \"\(target)\")")
        let r = osa("tell application \"System Events\" to make login item at end with properties {path:\"\(target)\", hidden:false}")
        print("code=\(r.code) out=\(r.output.trimmingCharacters(in: .whitespacesAndNewlines))")
    default:
        break
    }
    let paths = osa("tell application \"System Events\" to get path of every login item").1
    print("matching now:", paths.contains(target) ? 1 : 0)
    exit(0)
}
if let i = args.firstIndex(of: "--render-card"), i + 1 < args.count {
    let out = args[i + 1]
    setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let card = CardController()
    _ = card.view
    card.render(Word(w: "abundant",
                     us: "/əˈbʌndənt/",
                     uk: "/əˈbʌndənt/",
                     m: "丰富的, 充裕的",
                     p: "abundant in", pc: "富于；富有",
                     e: "There is an abundant supply of cheap labor in this region.",
                     ec: "这个地区有充足的廉价劳动力供应。"),
                footer: "账号同步 · 2 / 3 个  ·  12月7日 星期一")
    card.view.layoutSubtreeIfNeeded()
    let size = card.fittingSize
    let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                       styleMask: [.borderless], backing: .buffered, defer: false)
    win.appearance = NSAppearance(named: .darkAqua)
    win.contentView = card.view
    win.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    card.view.layoutSubtreeIfNeeded()
    if let rep = card.view.bitmapImageRepForCachingDisplay(in: card.view.bounds) {
        card.view.cacheDisplay(in: card.view.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out))
            print("rendered \(Int(size.width))x\(Int(size.height)) -> \(out)")
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()