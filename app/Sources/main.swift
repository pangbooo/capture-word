import AppKit
import AVFoundation
import WebKit
import Carbon
import Foundation
import ServiceManagement

// MARK: - Key code mapping

func keyCode(for char: String) -> UInt16? {
    switch char.uppercased().first {
    case "A": return 0;    case "S": return 1;    case "D": return 2
    case "F": return 3;    case "H": return 4;    case "G": return 5
    case "Z": return 6;    case "X": return 7;    case "C": return 8
    case "V": return 9;    case "B": return 11;   case "Q": return 12
    case "W": return 13;   case "E": return 14;   case "R": return 15
    case "Y": return 16;   case "T": return 17;   case "1": return 18
    case "2": return 19;   case "3": return 20;   case "4": return 21
    case "6": return 22;   case "5": return 23;   case "=": return 24
    case "9": return 25;   case "7": return 26;   case "-": return 27
    case "8": return 28;   case "0": return 29;   case "]": return 30
    case "O": return 31;   case "U": return 32;   case "[": return 33
    case "I": return 34;   case "P": return 35;   case "L": return 37
    case "J": return 38;   case "'": return 39;   case "K": return 40
    case ";": return 41;   case "\\": return 42;  case ",": return 43
    case "/": return 44;   case "N": return 45;   case "M": return 46
    case ".": return 47;   case "`": return 50;   case " ": return 49
    default: return nil
    }
}

func modifierFlags(for names: [String]) -> NSEvent.ModifierFlags {
    var flags: NSEvent.ModifierFlags = []
    for name in names {
        switch name.lowercased() {
        case "cmd", "command": flags.insert(.command)
        case "shift": flags.insert(.shift)
        case "opt", "option", "alt": flags.insert(.option)
        case "ctrl", "control": flags.insert(.control)
        default: break
        }
    }
    return flags
}

func carbonModifiers(for flags: NSEvent.ModifierFlags) -> UInt32 {
    var mods: UInt32 = 0
    if flags.contains(.command) { mods |= UInt32(cmdKey) }
    if flags.contains(.shift)   { mods |= UInt32(shiftKey) }
    if flags.contains(.option)  { mods |= UInt32(optionKey) }
    if flags.contains(.control) { mods |= UInt32(controlKey) }
    return mods
}

func parseHotkey(_ text: String) -> (modifiers: NSEvent.ModifierFlags, keyCode: UInt16)? {
    let parts = text.split(separator: "+", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard let key = parts.last, key.count == 1,
          let code = keyCode(for: key), parts.count > 1 else { return nil }
    let names = Array(parts.dropLast())
    let recognized = Set(["cmd", "command", "opt", "option", "alt", "ctrl", "control", "shift"])
    guard names.allSatisfy({ recognized.contains($0.lowercased()) }) else { return nil }
    let modifiers = modifierFlags(for: names)
    guard !modifiers.intersection([.command, .option, .control]).isEmpty else { return nil }
    return (modifiers, code)
}

final class HotkeyManager {
    private var shortcut: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (() -> Void)?
    private let signature: OSType
    private var nextID: UInt32 = 0

    init(signature: OSType = 0x43505744) {
        self.signature = signature
    }

    func install(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotkeyManager>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == owner.signature else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { owner.action?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ spec: String) -> Bool {
        guard let parsed = parseHotkey(spec), handler != nil else { return false }
        // Register the replacement before releasing the working shortcut.
        nextID &+= 1
        var replacement: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(parsed.keyCode), carbonModifiers(for: parsed.modifiers),
            EventHotKeyID(signature: signature, id: nextID),
            GetApplicationEventTarget(), 0, &replacement)
        guard status == noErr, let replacement else { return false }
        if let shortcut { UnregisterEventHotKey(shortcut) }
        shortcut = replacement
        return true
    }

    deinit {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// The web views can read only their bundled resources. All filesystem, clipboard,
// secret storage, network and speech operations stay in the native process.
final class LocalInterface: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private(set) var web: WKWebView!
    var receive: ((String, [String: Any]) -> Void)?
    private var page: URL
    private var directory: URL
    private var ready = false
    private var queued: [(String, Any)] = []

    init(page name: String) {
        let development = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Interface")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Interface")
        directory = (bundled.flatMap {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) ? $0 : nil
        } ?? development).resolvingSymlinksInPath()
        self.page = directory.appendingPathComponent(name).standardizedFileURL
        super.init()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: "captureWord")
        web = ClickableWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.loadFileURL(page, allowingReadAccessTo: directory)
    }

    func send(_ event: String, _ payload: Any) {
        guard ready else {
            if event == "state" || event == "popup" { queued.removeAll { $0.0 == event } }
            queued.append((event, payload))
            return
        }
        web.callAsyncJavaScript("window.captureWordReceive(event, payload)", arguments: [
            "event": event, "payload": payload
        ], in: nil, in: .page)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              message.frameInfo.request.url?.resolvingSymlinksInPath().path == page.path,
              let data = message.body as? [String: Any],
              let command = data["command"] as? String else { return }
        if command == "ready" {
            ready = true
            let pending = queued
            queued.removeAll()
            for (event, payload) in pending { send(event, payload) }
        }
        receive?(command, data["data"] as? [String: Any] ?? [:])
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame != false &&
            action.request.url?.resolvingSymlinksInPath().path == page.path ? .allow : .cancel)
    }
}

private final class ClickableWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "v",
           NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class LookupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, AVSpeechSynthesizerDelegate {
    private let hotkey = HotkeyManager()
    private let subtitleHotkey = HotkeyManager(signature: 0x43575354)
    private let reader = SelectionReader()
    private let subtitleCapture = SubtitleCapture()
    private var capturingSubtitle = false
    private var subtitleShortcutRegistered = false
    private let synthesizer = AVSpeechSynthesizer()
    private struct Playback {
        enum Phase { case speaking, waiting(TimeInterval), countingDown(TimeInterval) }
        let token: String
        let phrases: [AVSpeechUtterance]
        let interval: TimeInterval
        var index = 0
        var paused = false
        var phase: Phase = .speaking
    }
    private var playback: Playback?
    private var playbackTimer: DispatchWorkItem?
    private var replayOnboarding = false
    private let url: URL = {
        if let path = ProcessInfo.processInfo.environment["CAPTUREWORD_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("wordbook.json")
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaptureWord/wordbook.json")
    }()
    private let legacy = LegacyConfiguration.load()
    private lazy var book = Wordbook(url: url, initialPreferences:
        Preferences(hotkey: legacy.hotkey.flatMap { parseHotkey($0) == nil ? nil : $0 } ?? "opt+W"))
    private var secret: String?
    private let keyStatusPreference = "deepseekKeyConfigured"
    private var keyCleared: Bool {
        // Older versions recorded a cleared key as unconfigured, even when the Keychain update kept the old value.
        book.data.apiKeyCleared ?? (UserDefaults.standard.object(forKey: keyStatusPreference) as? Bool == false)
    }
    private var fallbackKey: String {
        legacy.deepseekApiKey.flatMap { $0.isEmpty ? nil : $0 }
            ?? ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"] ?? ""
    }
    private var keyConfigured: Bool? {
        if keyCleared { return false }
        if let secret { return !secret.isEmpty }
        if let configured = UserDefaults.standard.object(forKey: keyStatusPreference) as? Bool { return configured }
        return fallbackKey.isEmpty ? nil : true
    }
    private var shortcutRegistered = false
    private var statusItem: NSStatusItem!
    private var wordbookView: LocalInterface!
    private var wordbookWindow: NSWindow!
    private var popupView: LocalInterface!
    private var popup: NSPanel!
    private var activePopup: UUID?
    private var lookupApplication: pid_t?
    private var popupExpiry: DispatchWorkItem?
    private var pendingPopup: DispatchWorkItem?
    private var pendingSubtitle: SubtitleConfirmation?
    private var videoImport: Task<Void, Never>?
    private var videoImportID: UUID?

    private struct LookupPresentation {
        let token: UUID
        let bounds: CGRect
    }
    private struct SubtitleConfirmation {
        let origin: CaptureOrigin
        let lookup: LookupPresentation
        let sourcePID: pid_t
        let resume: (() -> Void)?
    }
    private enum PopupPermission: String {
        case accessibility, screenRecording
    }
    private var jobs: [UUID: UUID] = [:]
    private var lastCapture = -Double.infinity

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        synthesizer.delegate = self
        setUpEditMenu()
        setUpMenu()
        setUpWindows()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(frontApplicationChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        hotkey.install { [weak self] in self?.captureSelection() }
        shortcutRegistered = hotkey.register(book.data.preferences.hotkey)
        subtitleHotkey.install { [weak self] in self?.captureSubtitle() }
        subtitleShortcutRegistered = subtitleHotkey.register("opt+E")
        openBook()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openBook()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if needsOnboarding, wordbookWindow?.isVisible == true { sendPermissionState() }
    }

    private var needsOnboarding: Bool { !book.unavailable && (replayOnboarding || book.data.onboardingCompleted != true) }

    private func setUpEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(title: "CaptureWord", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "CaptureWord")
        let guide = NSMenuItem(title: "重新打开设置引导…", action: #selector(openOnboarding), keyEquivalent: "")
        guide.target = self
        appMenu.addItem(guide)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 CaptureWord", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        main.addItem(appItem)
        let item = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [
            ("剪切", #selector(NSText.cut(_:)), "x"),
            ("复制", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste(_:)), "v"),
            ("全选", #selector(NSText.selectAll(_:)), "a")
        ] {
            edit.addItem(NSMenuItem(title: title, action: selector, keyEquivalent: key))
        }
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            .flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage.copy() as? NSImage
        icon?.size = NSSize(width: 18, height: 18)
        icon?.isTemplate = false
        statusItem.button?.image = icon
        statusItem.button?.setAccessibilityLabel("CaptureWord")
        let menu = NSMenu()
        for (label, selector, key) in [
            ("打开词本", #selector(openBook), ""),
            ("设置…", #selector(openSettings), ","),
            ("重新打开设置引导…", #selector(openOnboarding), ""),
            ("开启辅助功能…", #selector(requestAccessibility), ""),
            ("登录时打开", #selector(toggleLogin), ""),
            ("退出 CaptureWord", #selector(quit), "q")
        ] {
            let item = NSMenuItem(title: label, action: selector, keyEquivalent: key)
            item.target = self
            if selector == #selector(toggleLogin) { item.state = SMAppService.mainApp.status == .enabled ? .on : .off }
            menu.addItem(item)
        }
        statusItem.menu = menu
    }

    private func setUpWindows() {
        wordbookView = LocalInterface(page: "index.html")
        wordbookView.receive = { [weak self] command, data in self?.receive(command, data) }
        wordbookWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 660),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        wordbookWindow.title = "CaptureWord"
        wordbookWindow.titleVisibility = .hidden
        wordbookWindow.titlebarAppearsTransparent = true
        wordbookWindow.isMovableByWindowBackground = true
        wordbookWindow.contentMinSize = NSSize(width: 760, height: 460)
        wordbookWindow.isReleasedWhenClosed = false
        wordbookWindow.delegate = self
        wordbookWindow.contentView = wordbookView.web
        wordbookWindow.center()
        wordbookWindow.setFrameAutosaveName("CaptureWordWordbook")

        popupView = LocalInterface(page: "popup.html")
        popupView.web.underPageBackgroundColor = NSColor(srgbRed: 253/255, green: 252/255, blue: 247/255, alpha: 1)
        popupView.receive = { [weak self] command, data in
            guard let self else { return }
            if command == "close" { self.dismissPopup() }
            if command == "detail", let id = data["id"] as? String {
                self.dismissPopup()
                self.showBook(entry: id)
            }
            if command == "accessibility" { self.dismissPopup(); self.openAccessibilitySettings() }
            if command == "screenRecording" { self.dismissPopup(); self.openScreenRecordingSettings() }
            if command == "subtitleReady", let pending = self.pendingSubtitle,
               data["token"] as? String == pending.lookup.token.uuidString, self.popup.isVisible {
                self.popup.makeKey()
            }
            if command == "confirmSubtitle" { self.saveSubtitle(data) }
        }
        popup = LookupPanel(contentRect: NSRect(x: 0, y: 0, width: 288, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        popup.isReleasedWhenClosed = false
        popup.isFloatingPanel = true
        popup.hasShadow = true
        popup.hidesOnDeactivate = false
        popup.level = .floating
        popup.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        popup.contentView = popupView.web
    }

    @objc private func openBook() { showBook() }

    private func showBook(entry: String? = nil, settings: Bool = false, origin: UUID? = nil) {
        sendState()
        if !needsOnboarding {
            if let entry { wordbookView.send("select", ["id": entry, "origin": origin?.uuidString ?? ""]) }
            if settings { wordbookView.send("settings", true) }
        }
        NSApp.activate(ignoringOtherApps: true)
        wordbookWindow.makeKeyAndOrderFront(nil)
    }

    @objc private func openSettings() { showBook(settings: true) }

    @objc private func openOnboarding() {
        replayOnboarding = !book.unavailable
        stopPlayback()
        showBook()
    }

    func windowWillClose(_ notification: Notification) {
        stopPlayback()
    }

    @objc private func requestAccessibility() {
        if !AXIsProcessTrusted() {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
    }

    private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        if !NSWorkspace.shared.open(url) { requestAccessibility() }
    }

    private func openScreenRecordingSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        if !NSWorkspace.shared.open(url) { _ = CGRequestScreenCaptureAccess() }
    }

    private func sendPermissionState() {
        wordbookView.send("permissions", ["accessibility": AXIsProcessTrusted(),
                                         "screenRecording": CGPreflightScreenCaptureAccess()])
    }

    private func utterance(for entry: WordEntry) -> AVSpeechUtterance {
        utterance(for: entry.text, language: entry.actualLanguage)
    }

    private func utterance(for text: String, language: InputLanguage) -> AVSpeechUtterance {
        let phrase = AVSpeechUtterance(string: text)
        // AppKit exposes the user's selected System Voice, including its exact quality variant.
        let systemVoice = AVSpeechSynthesisVoice(identifier: NSSpeechSynthesizer.defaultVoice.rawValue)
        if let systemVoice,
           Locale.Language(identifier: systemVoice.language).languageCode?.identifier == language.rawValue {
            phrase.voice = systemVoice
        } else {
            phrase.voice = AVSpeechSynthesisVoice(language: language.speechCode)
        }
        return phrase
    }

    private func sendPlaybackState() {
        guard let playback else { return }
        wordbookView.send("playback", ["token": playback.token, "index": playback.index, "paused": playback.paused])
    }

    private func beginPlayback(_ phrases: [AVSpeechUtterance], token: String, index: Int) {
        guard phrases.indices.contains(index) else {
            wordbookView.send("playback", ["token": token, "ended": true])
            return
        }
        stopPlayback()
        playback = Playback(token: token, phrases: phrases,
                            interval: book.data.preferences.secondsBetweenEntries, index: index)
        sendPlaybackState()
        synthesizer.speak(phrases[index])
    }

    private func stopPlayback() {
        let token = playback?.token
        playback = nil
        playbackTimer?.cancel()
        playbackTimer = nil
        synthesizer.stopSpeaking(at: .immediate)
        if let token { wordbookView.send("playback", ["token": token, "ended": true]) }
    }

    private func scheduleNextEntry(after seconds: TimeInterval) {
        guard let playback else { return }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        self.playback?.phase = .countingDown(deadline)
        let token = playback.token
        let timer = DispatchWorkItem { [weak self] in
            guard let self, let current = self.playback, current.token == token, !current.paused,
                  case .countingDown(let activeDeadline) = current.phase, activeDeadline == deadline else { return }
            self.playbackTimer = nil
            let next = current.index + 1
            self.playback?.index = next
            self.playback?.phase = .speaking
            self.sendPlaybackState()
            self.synthesizer.speak(current.phrases[next])
        }
        playbackTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let playback = self.playback, ObjectIdentifier(playback.phrases[playback.index]) == id else { return }
            let next = playback.index + 1
            if next == playback.phrases.count {
                self.stopPlayback()
                return
            }
            if playback.paused { self.playback?.phase = .waiting(playback.interval) }
            else { self.scheduleNextEntry(after: playback.interval) }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let playback = self.playback,
                  ObjectIdentifier(playback.phrases[playback.index]) == id, playback.paused else { return }
            self.synthesizer.pauseSpeaking(at: .immediate)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let playback = self.playback,
                  ObjectIdentifier(playback.phrases[playback.index]) == id, !playback.paused else { return }
            self.synthesizer.continueSpeaking()
        }
    }

    private func finishOnboarding(_ payload: [String: Any]) {
        guard needsOnboarding else { return }
        guard AXIsProcessTrusted() else {
            sendPermissionState()
            notify("请先在系统设置中开启辅助功能。")
            return
        }
        guard let input = InputLanguage(rawValue: payload["input"] as? String ?? ""),
              let output = OutputLanguage(rawValue: payload["output"] as? String ?? "") else { return }
        let entered = (payload["key"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let newKey = payload["skipKey"] as? Bool == true || entered.isEmpty ? nil : entered
        do {
            try savePreferences(key: newKey) { data in
                data.preferences.input = input
                data.preferences.output = output
                data.onboardingCompleted = true
            }
            replayOnboarding = false
            sendState()
            wordbookView.send("saved", "onboarding")
        } catch {
            notify("无法完成设置，请检查词本和钥匙串。")
        }
    }

    private func lookupKey() throws -> String {
        if keyCleared { return "" }
        if let secret { return secret }
        let key = try Keychain.read() ?? fallbackKey
        secret = key
        if key.isEmpty {
            UserDefaults.standard.removeObject(forKey: keyStatusPreference)
        } else {
            UserDefaults.standard.set(true, forKey: keyStatusPreference)
        }
        return key
    }

    private func savePreferences(key: String?, update: (inout WordbookData) throws -> Void) throws {
        let previous = book.data
        try book.change { data in
            try update(&data)
            if let key {
                data.apiKeyCleared = key.isEmpty
                data.apiKeyRemovalPending = key.isEmpty ? true : nil
            }
        }
        guard let key else { return }
        if key.isEmpty {
            // Honor the saved opt-out even when macOS denies access to a Keychain item from another build.
            secret = ""
            UserDefaults.standard.set(false, forKey: keyStatusPreference)
            do {
                try Keychain.remove()
                try book.change { $0.apiKeyRemovalPending = nil }
            } catch {
                // The saved pending flag keeps the removal option available for retry.
            }
            return
        }
        do {
            try Keychain.write(key)
        } catch {
            try book.change { $0 = previous }
            throw error
        }
        secret = key
        UserDefaults.standard.set(true, forKey: keyStatusPreference)
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else { try SMAppService.mainApp.register() }
            sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
        } catch { showBook(); notify("无法更新登录项，请在系统设置中检查。") }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func frontApplicationChanged(_ notification: Notification) {
        if let lookupApplication, NSWorkspace.shared.frontmostApplication?.processIdentifier != lookupApplication {
            dismissPopup()
        }
    }

    private func captureSelection() {
        guard !capturingSubtitle else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCapture > 0.65 else { return }
        lastCapture = now
        dismissPopup()
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if sourcePID == ProcessInfo.processInfo.processIdentifier, wordbookWindow.isKeyWindow {
            wordbookView.web.callAsyncJavaScript("return window.captureWordSelection()", arguments: [:],
                                                  in: nil, in: .page) { [weak self] result in
                guard let self, self.wordbookWindow.isKeyWindow else { return }
                if case .success(let value) = result, let payload = value as? [String: Any],
                   let selection = self.selectionInBook(payload) {
                    self.saveSelection(selection, startedAt: now, sourcePID: sourcePID)
                } else {
                    self.showPopup("未读到选中文本", status: "请在对白、词条原文、AI 分段或例句里选中文字。")
                }
            }
            return
        }
        guard AXIsProcessTrusted() else {
            showPopup("需要辅助功能权限", status: "开启权限后即可读取选区。", permission: .accessibility)
            return
        }
        reader.read { [weak self] selection in
            guard let self else { return }
            guard let selection else {
                self.showPopup("未读到选中文本", status: "请先选中单词、短语或句子。")
                return
            }
            self.saveSelection(selection, startedAt: now, sourcePID: sourcePID)
        }
    }

    private func selectionInBook(_ payload: [String: Any]) -> Selection? {
        guard let raw = payload["text"] as? String, let id = (payload["id"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
        let text = normalizedCapture(raw)
        guard !text.isEmpty else { return nil }
        if let line = payload["line"] as? Int {
            guard let study = book.data.videoStudies?.first(where: { $0.id == id }),
                  let record = study.origin(at: line), let sentence = record.sentence,
                  normalizedCapture(sentence).contains(text) else { return nil }
            return Selection(text: text, origin: record.derived(from: sentence), bounds: nil)
        }
        let originID = (payload["origin"] as? String).flatMap(UUID.init(uuidString:))
        guard let entry = book.data.entries.first(where: { $0.id == id }),
              let origin = entry.originForSelection(text, originID: originID,
                                                    part: payload["part"] as? Int, example: payload["example"] as? Int) else { return nil }
        return Selection(text: text, origin: origin, bounds: nil)
    }

    private func captureSubtitle() {
        guard !capturingSubtitle, let source = NSWorkspace.shared.frontmostApplication,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        dismissPopup()
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            showPopup("需要屏幕录制权限", status: "允许 CaptureWord 录制屏幕，再按 Option + E。",
                      permission: .screenRecording)
            return
        }
        capturingSubtitle = true
        let context = reader.subtitleSource(in: source, pause: book.data.preferences.pauseVideoForSubtitle ?? true)
        let input = book.data.preferences.input
        Task { @MainActor in
            var resume = context.resume
            defer {
                capturingSubtitle = false
                resume?()
            }
            do {
                guard let region = try await subtitleCapture.pickRegion(on: screen) else { return }
                let image = region.image
                let recognized = try await Task.detached(priority: .userInitiated) {
                    try SubtitleCapture.recognize(image, input: input)
                }.value
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == source.processIdentifier else { return }
                guard !recognized.isEmpty else {
                    showPopup("未识别到字幕", status: "请重新框选清晰的字幕。", bounds: region.bounds)
                    return
                }
                confirmSubtitle(recognized, origin: context.origin, bounds: region.bounds,
                                sourcePID: source.processIdentifier, resume: resume)
                resume = nil
            } catch {
                showPopup("无法读取字幕", status: "请检查屏幕录制权限后重新框选。")
            }
        }
    }

    private func confirmSubtitle(_ recognized: String, origin: CaptureOrigin, bounds: CGRect,
                                 sourcePID: pid_t, resume: (() -> Void)?) {
        let lookup = preparePopup(bounds: bounds)
        pendingSubtitle = SubtitleConfirmation(origin: origin, lookup: lookup, sourcePID: sourcePID, resume: resume)
        lookupApplication = sourcePID
        positionPopup(at: bounds, size: NSSize(width: 330, height: 148))
        popup.makeFirstResponder(popupView.web)
        popup.makeKeyAndOrderFront(nil)
        popupView.send("popup", ["message": "确认字幕原文", "subtitle": recognized,
                                "token": lookup.token.uuidString])
    }

    private func saveSubtitle(_ payload: [String: Any]) {
        guard let pendingSubtitle, popup.isVisible,
              payload["token"] as? String == pendingSubtitle.lookup.token.uuidString,
              let rawText = payload["text"] as? String else { return }
        let text = normalizedCapture(rawText)
        guard !text.isEmpty else { return }
        dismissPopup()
        var origin = pendingSubtitle.origin
        origin.sentence = text
        saveSelection(Selection(text: text, origin: origin, bounds: pendingSubtitle.lookup.bounds),
                      startedAt: ProcessInfo.processInfo.systemUptime, sourcePID: pendingSubtitle.sourcePID,
                      showLookup: book.data.preferences.subtitleShowsTranslationPopup ?? true)
    }

    private func saveSelection(_ selection: Selection, startedAt: TimeInterval, sourcePID: pid_t?, showLookup: Bool = true) {
        do {
            let entry = try book.capture(selection.text, origin: selection.origin)
            defer { sendState() }
            guard showLookup, sourcePID == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                if entry.reusableMeaning == nil { generate(entry.id) }
                return
            }
            let lookup = preparePopup(bounds: selection.bounds)
            lookupApplication = sourcePID
            if let meaning = entry.reusableMeaning {
                presentPopup(meaning, status: "已收藏", id: entry.id, lookup: lookup)
                return
            }
            if let meaning = entry.basicMeaning {
                presentPopup(meaning, status: "基础释义 · 已收藏", id: entry.id, lookup: lookup)
                generate(entry.id, lookup: lookup, preview: false)
                return
            }
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.activePopup == lookup.token else { return }
                self.presentPopup("正在查词…", status: "已收藏原文", id: entry.id,
                                  lookup: lookup, loading: true)
            }
            pendingPopup = task
            let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 0.5 - elapsed), execute: task)
            generate(entry.id, lookup: lookup)
        } catch { showPopup("收藏失败", status: "无法写入词本。", bounds: selection.bounds) }
    }

    private func preparePopup(bounds: CGRect?) -> LookupPresentation {
        dismissPopup()
        let token = UUID()
        activePopup = token
        return LookupPresentation(token: token, bounds: bounds ?? CGRect(origin: NSEvent.mouseLocation, size: .zero))
    }

    private func showPopup(_ message: String, status: String, id: UUID? = nil,
                           bounds: CGRect? = nil, permission: PopupPermission? = nil) {
        presentPopup(message, status: status, id: id, lookup: preparePopup(bounds: bounds), permission: permission)
    }

    private func presentPopup(_ message: String, status: String, id: UUID?,
                              lookup: LookupPresentation, loading: Bool = false, permission: PopupPermission? = nil) {
        guard activePopup == lookup.token else { return }
        pendingPopup?.cancel()
        pendingPopup = nil
        let size = permission == nil ? NSSize(width: 288, height: 100) : NSSize(width: 330, height: 120)
        positionPopup(at: lookup.bounds, size: size)
        popupView.send("popup", ["message": message, "status": status,
                                "id": id?.uuidString ?? "", "permission": permission?.rawValue ?? ""])
        if permission != nil {
            popup.makeFirstResponder(popupView.web)
            popup.orderFrontRegardless()
            popup.makeKey()
        } else {
            if !popup.isVisible { popup.orderFrontRegardless() }
            expirePopup(token: lookup.token, loading: loading)
        }
    }

    private func positionPopup(at anchor: CGRect, size: NSSize) {
        popup.setContentSize(size)
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let below = anchor.minY - size.height - 6
            let y = below < frame.minY ? anchor.maxY + 6 : below
            popup.setFrameOrigin(NSPoint(x: min(max(anchor.minX, frame.minX), frame.maxX - size.width),
                                         y: min(max(y, frame.minY), frame.maxY - size.height)))
        }
    }

    private func expirePopup(token: UUID, loading: Bool) {
        popupExpiry?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.activePopup == token else { return }
            if loading { self.popup.orderOut(nil) }
            else { self.dismissPopup() }
        }
        popupExpiry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: task)
    }

    private func dismissPopup() {
        pendingPopup?.cancel()
        pendingPopup = nil
        popupExpiry?.cancel()
        popupExpiry = nil
        activePopup = nil
        lookupApplication = nil
        let resume = pendingSubtitle?.resume
        pendingSubtitle = nil
        popup.orderOut(nil)
        popupView.send("popup", [String: String]())
        resume?()
    }

    private func generate(_ id: UUID, lookup: LookupPresentation? = nil, preview: Bool = true) {
        guard let snapshot = book.data.entries.first(where: { $0.id == id }) else { return }
        let key: String
        let keyProblem: String
        do {
            key = try lookupKey()
            keyProblem = key.isEmpty ? "请在设置中填写 DeepSeek API Key。" : ""
        } catch {
            key = ""
            keyProblem = "钥匙串授权未完成，请允许访问或在设置中重新配置 API Key。"
        }
        guard keyProblem.isEmpty else {
            if let lookup, preview {
                presentPopup("释义暂不可用", status: "已收藏原文 · \(keyProblem)", id: id, lookup: lookup)
            } else if lookup == nil { notify(keyProblem) }
            return
        }
        let token = UUID()
        jobs[id] = token
        sendState()
        let configuredModel = ProcessInfo.processInfo.environment["DEEPSEEK_MODEL"] ?? legacy.deepseekModel ?? ""
        let model = configuredModel.isEmpty ? "deepseek-flash" : configuredModel
        let client = DeepSeekClient(model: model)
        Task { @MainActor [weak self] in
            var didPreview = !preview
            let onMeaning: (@MainActor (String) -> Void)?
            if let lookup, preview {
                onMeaning = { [weak self] meaning in
                    guard let self, self.activePopup == lookup.token, self.jobs[id] == token,
                          self.book.data.entries.first(where: { $0.id == id })?.currentContext == snapshot.currentContext else { return }
                    didPreview = true
                    self.presentPopup(meaning, status: "已收藏", id: id, lookup: lookup)
                }
            } else {
                onMeaning = nil
            }
            let result: Result<Analysis, Error>
            do { result = .success(try await client.analyze(snapshot, key: key, onMeaning: onMeaning)) }
            catch { result = .failure(error) }
            self?.finish(result, for: snapshot, token: token, lookup: lookup, didPreview: didPreview)
        }
    }

    private func finish(_ result: Result<Analysis, Error>, for snapshot: WordEntry, token: UUID, lookup: LookupPresentation?, didPreview: Bool) {
        guard jobs[snapshot.id] == token else { return }
        jobs.removeValue(forKey: snapshot.id)
        defer { sendState() }
        guard let current = book.data.entries.first(where: { $0.id == snapshot.id }),
              current.currentContext == snapshot.currentContext else {
            if let lookup, !didPreview {
                presentPopup("释义暂不可用", status: "词条已更改，可在详情重新生成。", id: snapshot.id, lookup: lookup)
            }
            return
        }
        let message: String
        var status = "已收藏原文"
        switch result {
        case .success(let analysis):
            do {
                try book.change { data in
                    guard let index = data.entries.firstIndex(where: { $0.id == snapshot.id }) else { return }
                    data.entries[index].analysis = analysis
                    data.entries[index].analysisContext = snapshot.currentContext
                    data.entries[index].needsRegeneration = false
                }
                message = analysis.meaning
                status = "已收藏"
            } catch {
                message = "释义保存失败"
                if lookup == nil { notify("释义已生成，但无法写入词本。") }
            }
        case .failure(let error):
            message = "释义暂不可用"
            if case DeepSeekClient.Failure.status(401) = error {
                status = "已收藏原文 · 请检查 API Key"
            }
            if lookup == nil { notify(status.contains("API Key") ? "请检查 DeepSeek API Key。" : "生成释义失败，请稍后重试。") }
        }
        if let lookup, !didPreview { presentPopup(message, status: status, id: snapshot.id, lookup: lookup) }
    }

    private func sendState() {
        let encoder = JSONEncoder()
        let formatter = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatter.format(date))
        }
        var state = book.data
        state.videoStudies = nil
        guard let encoded = try? encoder.encode(state),
              var payload = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any] else { return }
        payload["videoHistory"] = (book.data.videoStudies ?? []).map { study in
            ["id": study.id.uuidString, "title": study.displayTitle,
             "source": study.transcript.source, "count": study.transcript.lines.count] as [String: Any]
        }
        var sourceInfo: [String: [String: String]] = [:]
        for entry in book.data.entries {
            for origin in entry.origins {
                sourceInfo[origin.id.uuidString] = ["key": origin.sourceKey, "name": origin.sourceName]
            }
        }
        payload["sourceInfo"] = sourceInfo
        let existing = Set(book.data.entries.map(\.reviewKey))
        let reviews = Dictionary(uniqueKeysWithValues: book.data.entries.compactMap { entry -> (String, [WordEntry.ReviewRow])? in
            let rows = entry.reviewRows(existing: existing)
            return rows.isEmpty ? nil : (entry.id.uuidString, rows)
        })
        if let encodedReviews = try? encoder.encode(reviews),
           let decodedReviews = try? JSONSerialization.jsonObject(with: encodedReviews) {
            payload["reviews"] = decodedReviews
        }
        payload["hasKey"] = keyConfigured == true
        payload["keyUnknown"] = keyConfigured == nil
        payload["keyRemovalPending"] = book.data.apiKeyRemovalPending == true
        payload["needsOnboarding"] = needsOnboarding
        payload["replayingOnboarding"] = replayOnboarding
        payload["accessibility"] = AXIsProcessTrusted()
        payload["screenRecording"] = CGPreflightScreenCaptureAccess()
        payload["working"] = jobs.keys.map(\.uuidString)
        payload["storageUnavailable"] = book.unavailable
        payload["shortcutRegistered"] = shortcutRegistered
        payload["subtitleShortcutRegistered"] = subtitleShortcutRegistered
        wordbookView.send("state", payload)
    }

    private func notify(_ message: String) { wordbookView.send("notice", message) }

    private func startVideoImport(_ payload: [String: Any]) {
        guard let raw = payload["url"] as? String, let url = VideoImporter.webURL(raw) else {
            wordbookView.send("videoError", "请输入有效的 HTTP 或 HTTPS 视频网址。")
            return
        }
        guard videoImport == nil else { return }
        let input = (payload["input"] as? String).flatMap(InputLanguage.init(rawValue:)) ?? .automatic
        let cached = book.data.videoStudies?.first { $0.url == url && $0.input == input }
        if let cached, cached.transcript.source != "本机转录" ||
            cached.transcript.speechRevision == VideoImporter.speechRevision {
            showVideo(cached, view: "import", cached: true)
            return
        }
        let seriesHint = String((payload["series"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let episodeHint = String((payload["episode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        let id = UUID()
        videoImportID = id
        wordbookView.send("videoWork", "正在提取对白…")
        videoImport = Task { @MainActor in
            defer {
                if videoImportID == id {
                    videoImportID = nil
                    videoImport = nil
                    wordbookView.send("videoWork", "")
                }
            }
            do {
                let transcript = try await VideoImporter.importVideo(url, input: input, seriesHint: seriesHint,
                                                                    episodeHint: episodeHint) { [weak self] message in
                    guard self?.videoImportID == id else { return }
                    self?.wordbookView.send("videoWork", message)
                }
                try Task.checkCancellation()
                let known = book.data.entries.lazy.flatMap(\.origins)
                    .first { $0.url == url && $0.video != nil }?.video?.episode
                let name = transcript.series.isEmpty ? transcript.title : transcript.series
                let episode = cached?.episode ?? known ?? VideoEpisode(
                    series: String((seriesHint.isEmpty ? name : seriesHint).prefix(100)),
                    episode: String((episodeHint.isEmpty ? transcript.episode : episodeHint).prefix(24)))
                let updated: VideoStudy
                do {
                    let previous = cached.flatMap { cached in book.data.videoStudies?.first { $0.id == cached.id } }
                    if cached != nil, previous == nil {
                        wordbookView.send("videoError", "这条提取历史已删除。")
                        return
                    }
                    let study = VideoStudy(id: previous?.id ?? UUID(), url: url, input: input, transcript: transcript,
                                           episode: previous?.episode ?? episode, historyTitle: previous?.historyTitle)
                    updated = try book.change {
                        $0.recordVideoStudy(study, replacing: previous)
                        return $0.videoStudies?.first { $0.id == study.id } ?? study
                    }
                } catch {
                    wordbookView.send("videoError", "对白已提取，但词本不可写。请检查后重试。")
                    return
                }
                sendState()
                showVideo(updated, view: "import")
                if cached != nil { showVideo(updated, view: "history") }
            } catch {
                let message = Task.isCancelled ? "已取消提取。" : (error as? VideoImportError)?.localizedDescription
                    ?? "无法提取对白，请检查视频网址后重试。"
                wordbookView.send("videoError", message)
            }
        }
    }

    private func showVideo(_ study: VideoStudy, view: String, cached: Bool = false) {
        guard let data = try? JSONEncoder().encode(study.transcript),
              var payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        payload["id"] = study.id.uuidString
        payload["view"] = view
        payload["series"] = study.episode.series
        payload["episode"] = study.episode.episode
        payload["website"] = study.url.host ?? ""
        payload["displayTitle"] = study.displayTitle
        payload["cached"] = cached
        payload["saved"] = Dictionary(uniqueKeysWithValues: book.data.savedLines(in: study).map {
            (String($0.key), $0.value.uuidString)
        })
        payload["ignored"] = study.ignored.sorted()
        wordbookView.send("videoLoaded", payload)
    }

    private func updateVideo(_ payload: [String: Any], action: String) {
        let id = (payload["id"] as? String).flatMap(UUID.init(uuidString:))
        let line = payload["index"] as? Int
        let view = payload["view"] as? String == "history" ? "history" : "import"
        var response: [String: Any] = ["view": view]
        if let id { response["id"] = id.uuidString }
        if let line { response["index"] = line }
        func fail(_ message: String) {
            response["error"] = message
            wordbookView.send("videoRow", response)
        }
        guard let index = book.data.videoStudies?.firstIndex(where: { $0.id == id }),
              let study = book.data.videoStudies?[index] else {
            fail("这次提取已不可用。")
            return
        }
        if action != "videoSource" {
            guard let line, study.transcript.lines.indices.contains(line) else {
                fail("找不到这句对白。")
                return
            }
            if let existing = book.data.savedLines(in: study)[line] {
                response["entry"] = existing.uuidString
                wordbookView.send("videoRow", response)
                return
            }
            if study.ignored.contains(line) {
                response["ignored"] = true
                wordbookView.send("videoRow", response)
                return
            }
        }
        let name = (payload["series"] as? String ?? study.episode.series).trimmingCharacters(in: .whitespacesAndNewlines)
        let number = (payload["episode"] as? String ?? study.episode.episode).trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = String(study.transcript.title.prefix(100))
        let episode = view == "history" ? study.episode : VideoEpisode(
            series: (name.isEmpty ? fallback : name).precomposedStringWithCanonicalMapping,
            episode: number.precomposedStringWithCanonicalMapping)
        guard episode.series.count <= 100, number.count <= 24 else {
            fail("剧集名最多 100 字，集数最多 24 字。")
            return
        }
        do {
            let entry: WordEntry? = try book.change { book in
                if action == "videoIgnore", let line {
                    book.videoStudies?[index].ignored.insert(line)
                    return nil
                }
                if study.episode != episode {
                    book.renameVideo(at: study.url, from: study.episode, to: episode)
                    for index in book.videoStudies?.indices ?? 0..<0 where
                        book.videoStudies?[index].url == study.url && book.videoStudies?[index].episode == study.episode {
                        book.videoStudies?[index].episode = episode
                    }
                }
                guard let line, let origin = study.origin(at: line, episode: episode) else { return nil }
                let item = study.transcript.lines[line]
                return book.capture(item.text, origin: origin, input: study.transcript.input)
            }
            if action == "videoIgnore" { response["ignored"] = true }
            else {
                response["source"] = episode.name
            }
            if let entry { response["entry"] = entry.id.uuidString }
            wordbookView.send("videoRow", response)
            if action != "videoIgnore" {
                sendState()
            }
            if let entry, entry.reusableMeaning == nil, keyConfigured == true { generate(entry.id) }
        } catch {
            fail("词本不可写，请检查后重试。")
        }
    }

    private func receive(_ command: String, _ payload: [String: Any]) {
        let id = (payload["id"] as? String).flatMap(UUID.init(uuidString:))
        let originID = (payload["origin"] as? String).flatMap(UUID.init(uuidString:))
        let folderID = (payload["folder"] as? String).flatMap(UUID.init(uuidString:))
        switch command {
        case "ready": sendState()
        case "videoImport": startVideoImport(payload)
        case "videoCancel": videoImport?.cancel()
        case "videoShow":
            if let study = book.data.videoStudies?.first(where: { $0.id == id }) { showVideo(study, view: "history") }
        case "videoDelete":
            guard let id, book.data.videoStudies?.contains(where: { $0.id == id }) == true else { return }
            do {
                try book.change { $0.removeVideoStudy(id) }
                wordbookView.send("videoDeleted", id.uuidString)
                sendState()
                wordbookView.send("saved", "videoDelete")
            } catch { notify("无法删除提取历史，请检查词本后重试。") }
        case "videoRename":
            guard let id, let raw = payload["name"] as? String,
                  let index = book.data.videoStudies?.firstIndex(where: { $0.id == id }) else {
                notify("找不到这条提取历史。")
                return
            }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count <= 160 else { notify("视频标题最多 160 字。"); return }
            do {
                try book.change {
                    guard let study = $0.videoStudies?[index] else { return }
                    let defaultTitle = study.episode.displayTitle(fallback: study.transcript.title)
                    $0.videoStudies?[index].historyTitle = name.isEmpty || name == defaultTitle ? nil : name
                }
                sendState()
                wordbookView.send("saved", "videoRename")
            } catch { notify("无法重命名视频，请检查词本后重试。") }
        case "videoOpenSource":
            if let study = book.data.videoStudies?.first(where: { $0.id == id }),
               let url = VideoImporter.webURL(study.url.absoluteString) { NSWorkspace.shared.open(url) }
        case "videoSource", "videoSave", "videoIgnore": updateVideo(payload, action: command)
        case "videoOpenEntry":
            guard let id, let entry = book.data.entries.first(where: { $0.id == id }),
                  let studyID = (payload["study"] as? String).flatMap(UUID.init(uuidString:)),
                  let line = payload["index"] as? Int,
                  let origin = entry.origins.first(where: { $0.video?.studyID == studyID && $0.video?.lineIndex == line }) else { return }
            showBook(entry: id.uuidString, origin: origin.id)
        case "videoSpeak":
            guard !needsOnboarding, wordbookWindow.isKeyWindow,
                  let study = book.data.videoStudies?.first(where: { $0.id == id }),
                  let index = payload["index"] as? Int, study.transcript.lines.indices.contains(index) else { return }
            let text = study.transcript.lines[index].text
            stopPlayback()
            synthesizer.speak(utterance(for: text, language: study.transcript.input.resolved(for: text)))
        case "videoPlay":
            guard let token = payload["token"] as? String else { return }
            guard !needsOnboarding, wordbookWindow.isKeyWindow,
                  let study = book.data.videoStudies?.first(where: { $0.id == id }) else {
                wordbookView.send("playback", ["token": token, "ended": true])
                return
            }
            let phrases = study.transcript.lines.map {
                utterance(for: $0.text, language: study.transcript.input.resolved(for: $0.text))
            }
            beginPlayback(phrases, token: token, index: 0)
        case "permission": requestAccessibility()
        case "onboardingPermission": if needsOnboarding { openAccessibilitySettings() }
        case "onboardingScreenRecording": if needsOnboarding { openScreenRecordingSettings() }
        case "onboardingCheck": if needsOnboarding { sendPermissionState() }
        case "cancelOnboarding":
            if replayOnboarding { replayOnboarding = false; sendState() }
        case "finishOnboarding": finishOnboarding(payload)
        case "pasteKey":
            guard wordbookWindow.isKeyWindow, let field = payload["field"] as? String,
                  field == (needsOnboarding ? "onboarding-api-key" : "api-key") else { return }
            if let value = NSPasteboard.general.string(forType: .string) {
                wordbookView.send("pastedKey", ["field": field,
                    "value": value.trimmingCharacters(in: .whitespacesAndNewlines)])
            } else { notify("剪贴板中没有可粘贴的文本。") }
        case "generate": if let id { generate(id) }
        case "reviewWords":
            guard let id, let keys = payload["keys"] as? [String], !keys.isEmpty,
                  let decision = WordReviewDecision(rawValue: payload["decision"] as? String ?? "") else { return }
            do {
                try book.change {
                    try $0.reviewWords(in: id, keys: Set(keys), decision: decision,
                                       originID: originID, sourceKey: payload["source"] as? String)
                }
                sendState()
                wordbookView.send("saved", command)
            } catch let error as OrganizationError { notify(error.message) }
            catch { notify("无法保存生词处理结果，请重试。") }
        case "speak":
            guard let entry = book.data.entries.first(where: { $0.id == id }) else { return }
            stopPlayback()
            synthesizer.speak(utterance(for: entry))
        case "startPlayback":
            guard let token = payload["token"] as? String else { return }
            guard !needsOnboarding, wordbookWindow.isKeyWindow, let ids = payload["ids"] as? [String] else {
                wordbookView.send("playback", ["token": token, "ended": true])
                return
            }
            let entries = Dictionary(book.data.entries.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
            let phrases = ids.compactMap { entries[$0] }.map(utterance(for:))
            let index = payload["index"] as? Int ?? 0
            guard phrases.indices.contains(index), phrases.count == ids.count else {
                stopPlayback()
                wordbookView.send("playback", ["token": token, "ended": true])
                return
            }
            beginPlayback(phrases, token: token, index: index)
        case "togglePlayback":
            guard let current = playback, current.token == payload["token"] as? String else { return }
            playback?.paused.toggle()
            switch current.phase {
            case .speaking:
                if !current.paused { synthesizer.pauseSpeaking(at: .immediate) }
                else if synthesizer.isPaused { synthesizer.continueSpeaking() }
            case .waiting(let seconds):
                scheduleNextEntry(after: seconds)
            case .countingDown(let deadline):
                playbackTimer?.cancel()
                playbackTimer = nil
                playback?.phase = .waiting(max(0, deadline - ProcessInfo.processInfo.systemUptime))
            }
            sendPlaybackState()
        case "stopPlayback":
            if let playback, playback.token == payload["token"] as? String { stopPlayback() }
        case "source":
            guard let source = book.data.entries.first(where: { $0.id == id })?.origins
                .first(where: { $0.id == originID })?.url,
                  ["https", "http"].contains(source.scheme?.lowercased() ?? "") else { return }
            NSWorkspace.shared.open(source)
        case "settings": saveSettings(payload)
        case "folder", "renameFolder", "renameSource", "moveSource", "placeSource", "moveEntrySource", "deleteFolder", "addSourceEntries":
            updateOrganization(command, payload, id: id, folderID: folderID)
        case "edit", "context", "remove", "removeOrigin", "membership":
            updateBook(command, payload, id: id, originID: originID, folderID: folderID)
        default: break
        }
    }

    private func updateOrganization(_ command: String, _ payload: [String: Any], id: UUID?, folderID: UUID?) {
        do {
            try book.change { data in
                let name = payload["name"] as? String ?? ""
                let source = payload["source"] as? String ?? ""
                switch command {
                case "folder", "renameFolder":
                    guard let section = FolderSection(rawValue: payload["section"] as? String ?? ""),
                          command == "folder" || folderID != nil else { return }
                    try data.setFolderName(name, section: section, id: command == "folder" ? nil : folderID)
                case "deleteFolder":
                    guard let folderID, let section = FolderSection(rawValue: payload["section"] as? String ?? ""),
                          let disposition = payload["disposition"] as? String,
                          ["keep", "delete"].contains(disposition) else { return }
                    try data.deleteFolder(folderID, section: section, deleteWords: disposition == "delete")
                case "renameSource":
                    try data.renameSource(source, to: name)
                case "moveSource":
                    guard folderID != nil || payload["folder"] as? String == "" else { return }
                    try data.moveSource(source, to: folderID)
                case "placeSource":
                    guard let target = payload["target"] as? String, let after = payload["after"] as? Bool else { return }
                    try data.placeSource(source, relativeTo: target, after: after)
                case "moveEntrySource":
                    guard let id, let target = payload["target"] as? String else { return }
                    try data.moveEntry(id, from: source, to: target)
                case "addSourceEntries":
                    guard let folderID else { return }
                    try data.addSourceEntries(source, to: folderID)
                default: break
                }
            }
            if command == "deleteFolder" {
                let live = Set(book.data.entries.map(\.id))
                jobs = jobs.filter { live.contains($0.key) }
            }
            sendState()
            wordbookView.send("saved", command)
        } catch let error as OrganizationError { notify(error.message) }
        catch { notify("无法保存更改，请检查词本文件是否可写。") }
    }

    private struct InputError: Error { let message: String }

    private func updateBook(_ command: String, _ payload: [String: Any],
                            id: UUID?, originID: UUID?, folderID: UUID?) {
        do {
            try book.change { data in
                guard let id, let index = data.entries.firstIndex(where: { $0.id == id }) else { return }
                var entry = data.entries[index]
                switch command {
                case "edit":
                    let text = normalizedCapture(payload["text"] as? String ?? "")
                    guard !text.isEmpty, let input = InputLanguage(rawValue: payload["input"] as? String ?? ""),
                          let output = OutputLanguage(rawValue: payload["output"] as? String ?? "") else {
                        throw InputError(message: "请填写原文和语言。")
                    }
                    let language = input.resolved(for: text)
                    guard !data.entries.contains(where: { $0.id != id && $0.matches(text: text, language: language) }) else {
                        throw InputError(message: "该词条已存在。")
                    }
                    if entry.text != text || entry.input != input || entry.output != output { entry.needsRegeneration = true }
                    if entry.text != text || entry.actualLanguage != language { entry.wordReview = nil }
                    entry.text = text
                    entry.input = input
                    entry.detected = language
                    entry.output = output
                case "context", "removeOrigin":
                    guard let originIndex = entry.origins.firstIndex(where: { $0.id == originID }) else { return }
                    if command == "context" {
                        let context = normalizedCapture(payload["sentence"] as? String ?? "")
                        let value = context.isEmpty ? nil : context
                        if entry.origins[originIndex].sentence != value { entry.needsRegeneration = true }
                        entry.origins[originIndex].sentence = value
                    } else {
                        guard entry.origins.count > 1 else { throw InputError(message: "至少保留一条收藏记录，也可以删除整条词。") }
                        if entry.latest?.id == originID, entry.origins[originIndex].sentence != nil { entry.needsRegeneration = true }
                        entry.origins.remove(at: originIndex)
                    }
                case "membership":
                    guard let folder = data.folders.firstIndex(where: { $0.id == folderID }) else { return }
                    if payload["enabled"] as? Bool == true { data.folders[folder].entries.insert(id) }
                    else { data.folders[folder].entries.remove(id) }
                case "remove":
                    data.entries.remove(at: index)
                    for folder in data.folders.indices { data.folders[folder].entries.remove(id) }
                    return
                default: return
                }
                data.entries[index] = entry
            }
            if command == "remove", let id { jobs.removeValue(forKey: id) }
            sendState()
            wordbookView.send("saved", command)
        } catch let error as InputError { notify(error.message) }
        catch { notify("无法保存更改，请检查词本文件是否可写。") }
    }

    private func saveSettings(_ payload: [String: Any]) {
        guard !book.unavailable else { notify("词本不可写，无法保存设置。"); return }
        guard let input = InputLanguage(rawValue: payload["input"] as? String ?? ""),
              let output = OutputLanguage(rawValue: payload["output"] as? String ?? ""),
              let shortcut = payload["hotkey"] as? String, let parsed = parseHotkey(shortcut) else {
            notify("快捷键需包含修饰键，例如 opt+W 或 cmd+shift+K。")
            return
        }
        let previous = book.data.preferences
        guard let interval = (payload["playbackInterval"] as? String).flatMap(Double.init),
              (0...60).contains(interval), let showTranslation = payload["playbackShowsTranslation"] as? Bool else {
            notify("播放间隔请输入 0 至 60 秒。")
            return
        }
        let previousParsed = parseHotkey(previous.hotkey)
        let replace = !shortcutRegistered || parsed.keyCode != previousParsed?.keyCode ||
            parsed.modifiers != previousParsed?.modifiers
        guard !replace || hotkey.register(shortcut) else {
            notify("这个快捷键已被占用或无法注册。")
            return
        }
        let entered = (payload["key"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let newKey = payload["clearKey"] as? Bool == true ? "" : (entered.isEmpty ? nil : entered)
        do {
            try savePreferences(key: newKey) { data in
                data.preferences = Preferences(input: input, output: output, hotkey: shortcut,
                                               playbackInterval: interval, playbackShowsTranslation: showTranslation,
                                               pauseVideoForSubtitle: (payload["pauseVideoForSubtitle"] as? Bool) ?? previous.pauseVideoForSubtitle,
                                               subtitleShowsTranslationPopup: (payload["subtitleShowsTranslationPopup"] as? Bool) ??
                                                   previous.subtitleShowsTranslationPopup)
            }
            shortcutRegistered = true
            if !subtitleShortcutRegistered { subtitleShortcutRegistered = subtitleHotkey.register("opt+E") }
            sendState()
            let removalPending = newKey == "" && book.data.apiKeyRemovalPending == true
            wordbookView.send("saved", removalPending ? "settingsKeyRemovalPending" : "settings")
        } catch {
            if replace { shortcutRegistered = hotkey.register(previous.hotkey) }
            notify("设置无法保存，请检查词本和钥匙串。")
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
