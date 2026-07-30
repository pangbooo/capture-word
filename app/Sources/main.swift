import AppKit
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

func parseHotkey(_ str: String) -> (modifiers: NSEvent.ModifierFlags, keyCode: UInt16)? {
    var parts = str.split(separator: "+").map(String.init)
    guard parts.count >= 2 else { return nil }
    let key = parts.removeLast()
    guard let code = keyCode(for: key) else { return nil }
    return (modifierFlags(for: parts), code)
}

// MARK: - Config

struct AppConfig: Codable {
    var deepseekApiKey: String?
    var deepseekModel: String?
    var jaCaptureDir: String?
    var enCaptureDir: String?
    var hotkey: String?
}

let configDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".japanese-capture")
let configFile = configDir.appendingPathComponent("config.json")

func loadAppConfig() -> AppConfig {
    guard let data = try? Data(contentsOf: configFile) else { return AppConfig() }
    return (try? JSONDecoder().decode(AppConfig.self, from: data)) ?? AppConfig()
}

func saveAppConfig(_ config: AppConfig) {
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    let dict: [String: String] = [
        "deepseekApiKey": config.deepseekApiKey ?? "",
        "deepseekModel": config.deepseekModel ?? "",
        "jaCaptureDir": config.jaCaptureDir ?? "",
        "enCaptureDir": config.enCaptureDir ?? "",
        "hotkey": config.hotkey ?? ""
    ]
    if let data = try? JSONSerialization.data(withJSONObject: dict,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
        try? data.write(to: configFile, options: .atomic)
    }
}

// MARK: - Server Manager

class ServerManager {
    private var process: Process?
    private var serverURL: URL { URL(string: "http://127.0.0.1:\(serverPort)")! }

    var isRunning: Bool { process?.isRunning ?? false }

    func start() {
        guard !isRunning else { return }

        guard let binaryPath = Bundle.main.path(forAuxiliaryExecutable: "japanese-capture-server") else {
            print("[Capture] Server binary not found in bundle")
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            process = proc
            print("[Capture] Server started (pid: \(proc.processIdentifier))")
        } catch {
            print("[Capture] Failed to start server: \(error)")
        }
    }

    func stop() {
        guard let proc = process, proc.isRunning else { return }
        proc.terminate()
        proc.waitUntilExit()
        process = nil
        print("[Capture] Server stopped")
    }

    func capture(text: String, appName: String, windowTitle: String, completion: @escaping (Bool, String, String?) -> Void) {
        var request = URLRequest(url: serverURL.appendingPathComponent("capture"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10

        let now = ISO8601DateFormatter().string(from: Date())
        let payload: [String: Any] = [
            "text": text,
            "appName": appName,
            "windowTitle": windowTitle,
            "capturedAt": now,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(false, "Connection failed: \(error.localizedDescription)", nil)
                return
            }
            guard let httpResponse = response as? HTTPURLResponse else {
                completion(false, "Invalid response", nil)
                return
            }
            if httpResponse.statusCode == 200 {
                var filePath: String? = nil
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let files = json["files"] as? [String: Any],
                   let vocab = files["vocabulary"] as? String {
                    filePath = vocab
                }
                let preview = text.count > 40 ? String(text.prefix(40)) + "..." : text
                completion(true, preview, filePath)
            } else {
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                completion(false, "Save failed (\(httpResponse.statusCode)). \(body)", nil)
            }
        }.resume()
    }
}

// MARK: - Click Handler

private var clickHandlerKey: UInt8 = 0

class ClickHandler: NSObject {
    private let path: String
    private weak var panel: NSPanel?

    init(path: String, panel: NSPanel) {
        self.path = path
        self.panel = panel
    }

    @objc func fire() {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        panel?.close()
    }
}

// MARK: - Toast

class ToastWindow: NSPanel {
    static func show(_ message: String, filePath: String? = nil) {
        DispatchQueue.main.async {
            guard let screen = NSScreen.main else { return }
            let screenFrame = screen.visibleFrame

            let width: CGFloat = 344
            let height: CGFloat = 84
            let margin: CGFloat = 16
            let topOffset: CGFloat = 44

            let rect = NSRect(
                x: screenFrame.maxX - width - margin,
                y: screenFrame.maxY - topOffset - height,
                width: width,
                height: height
            )

            let panel = ToastWindow(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.animationBehavior = .utilityWindow

            let effectView = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 16
            effectView.layer?.masksToBounds = true
            effectView.layer?.borderWidth = 0.5
            effectView.layer?.borderColor = NSColor.windowFrameTextColor.withAlphaComponent(0.12).cgColor

            let titleLabel = NSTextField(labelWithString: "Capture")
            titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            titleLabel.textColor = .secondaryLabelColor
            titleLabel.frame = NSRect(x: 20, y: height - 26, width: 304, height: 14)

            let messageLabel = NSTextField(labelWithString: message)
            messageLabel.font = NSFont.systemFont(ofSize: 13)
            messageLabel.textColor = .labelColor
            messageLabel.lineBreakMode = .byTruncatingTail
            messageLabel.maximumNumberOfLines = 2
            messageLabel.cell?.wraps = true
            messageLabel.frame = NSRect(x: 20, y: 10, width: 304, height: 36)

            panel.contentView?.addSubview(effectView)
            panel.contentView?.addSubview(titleLabel)
            panel.contentView?.addSubview(messageLabel)

            if let filePath = filePath {
                let clickView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
                clickView.wantsLayer = true
                clickView.layer?.backgroundColor = NSColor.clear.cgColor
                let handler = ClickHandler(path: filePath, panel: panel)
                let gesture = NSClickGestureRecognizer(target: handler,
                    action: #selector(ClickHandler.fire))
                clickView.addGestureRecognizer(gesture)
                objc_setAssociatedObject(panel, &clickHandlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
                panel.contentView?.addSubview(clickView)
            }

            panel.orderFront(nil)

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                panel.close()
            }
        }
    }
}

// MARK: - Hotkey Manager

let hotkeySignature: FourCharCode = 0x4A430001 // "JC" + 1

class HotkeyManager {
    private var hotkeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func register(modifiers: NSEvent.ModifierFlags, keyCode: UInt16, action: @escaping () -> Void) {
        unregister()

        let hotkeyID = EventHotKeyID(signature: hotkeySignature, id: 1)
        let carbonMods = carbonModifiers(for: modifiers)
        let status = RegisterEventHotKey(UInt32(keyCode), carbonMods, hotkeyID,
            GetApplicationEventTarget(), 0, &hotkeyRef)

        guard status == noErr else {
            print("[Capture] Failed to register hotkey: \(status)")
            return
        }

        let selfPtr = Unmanaged.passRetained(HotkeyAction(action)).toOpaque()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let status2 = InstallEventHandler(GetApplicationEventTarget(), { (_, _, userData) -> OSStatus in
            guard let userData = userData else { return noErr }
            let action = Unmanaged<HotkeyAction>.fromOpaque(userData).takeUnretainedValue()
            action.fire()
            return noErr
        }, 1, &eventSpec, selfPtr, &handlerRef)

        if status2 != noErr {
            print("[Capture] Failed to install hotkey handler: \(status2)")
            Unmanaged<HotkeyAction>.fromOpaque(selfPtr).release()
            unregister()
        }
    }

    func unregister() {
        if let ref = hotkeyRef {
            UnregisterEventHotKey(ref)
            hotkeyRef = nil
        }
        if let ref = handlerRef {
            RemoveEventHandler(ref)
            handlerRef = nil
        }
    }
}

// Wrapper to hold the closure as a reference type for Unmanaged
class HotkeyAction {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    func fire() { action() }
}

// MARK: - Selection Reader

class SelectionReader {
    private var isReading = false

    func read(appName: String, windowTitle: String, completion: @escaping (String) -> Void) {
        guard !isReading else { return }
        isReading = true

        let pasteboard = NSPasteboard.general
        let oldChangeCount = pasteboard.changeCount

        // Simulate Cmd+C
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: true)
        keyDown?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: false)
        keyUp?.flags = .maskCommand
        keyUp?.post(tap: .cghidEventTap)

        // Wait for the copy to complete
        Thread.sleep(forTimeInterval: 0.18)

        let newChangeCount = pasteboard.changeCount
        var selectedText = ""

        if newChangeCount != oldChangeCount {
            selectedText = pasteboard.string(forType: .string) ?? ""
        }

        // Restore old clipboard (clear only - full restore is complex)
        pasteboard.clearContents()

        selectedText = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        isReading = false
        completion(selectedText)
    }
}

// MARK: - App Delegate

let serverPort = 47321

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let server = ServerManager()
    private let hotkeyManager = HotkeyManager()
    private let selectionReader = SelectionReader()
    private var lastCaptureAt: TimeInterval = 0
    private let debounceSeconds: TimeInterval = 0.8

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        ensureDefaultConfig()
        setupMenuBar()
        server.start()
        loadAndRegisterHotkey()
    }

    private func ensureDefaultConfig() {
        if !FileManager.default.fileExists(atPath: configFile.path) {
            let defaults = AppConfig(
                deepseekApiKey: "",
                deepseekModel: "deepseek-v4-pro",
                jaCaptureDir: "~/Documents/CaptureWord/ja",
                enCaptureDir: "~/Documents/CaptureWord/en",
                hotkey: "opt+W"
            )
            saveAppConfig(defaults)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregister()
        server.stop()
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let imagePath = Bundle.main.path(forResource: "menubar-icon", ofType: "png"),
           let image = NSImage(contentsOfFile: imagePath) {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            statusItem.button?.image = image
            statusItem.button?.imagePosition = .imageOnly
        } else {
            statusItem.button?.title = "あ"
            statusItem.button?.font = NSFont.systemFont(ofSize: 14)
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "About CaptureWord", action: #selector(showAbout), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Preferences...", action: #selector(openPreferences), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Launch at Login", action: #selector(toggleLoginItem), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Reload", action: #selector(reloadHotkey), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu

        updateLoginItemTitle()
    }

    private func updateLoginItemTitle() {
        guard let menu = statusItem.menu else { return }
        let isEnabled = isLoginItemEnabled()
        menu.item(withTitle: "Launch at Login")?.title = isEnabled ? "✓ Launch at Login" : "Launch at Login"
    }

    // MARK: - Hotkey

    private func loadAndRegisterHotkey() {
        let config = loadAppConfig()
        let hotkeyStr = config.hotkey ?? "cmd+J"
        registerHotkey(from: hotkeyStr)
    }

    private func registerHotkey(from str: String) {
        guard let (modifiers, keyCode) = parseHotkey(str) else {
            print("[Capture] Invalid hotkey: \(str)")
            return
        }

        hotkeyManager.register(modifiers: modifiers, keyCode: keyCode) { [weak self] in
            self?.handleHotkey()
        }

        let keyName = String(str.split(separator: "+").last ?? "J").uppercased()
        let modNames = str.split(separator: "+").dropLast().map { String($0).capitalized }.joined(separator: "+")
        print("[Capture] Hotkey registered: \(modNames)+\(keyName)")
        ToastWindow.show("Ready. Press \(str) to save selected text.")
    }

    @objc private func reloadHotkey() {
        hotkeyManager.unregister()
        loadAndRegisterHotkey()
    }

    // MARK: - Capture

    private func handleHotkey() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCaptureAt >= debounceSeconds else { return }
        lastCaptureAt = now

        guard server.isRunning else {
            ToastWindow.show("Service not running. Restart the app.")
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "Unknown"
        let windowTitle = frontApp?.localizedName ?? "Unknown"

        selectionReader.read(appName: appName, windowTitle: windowTitle) { [weak self] text in
            guard let self = self, !text.isEmpty else {
                ToastWindow.show("No selected text.")
                return
            }

            self.server.capture(text: text, appName: appName, windowTitle: windowTitle) { success, message, filePath in
                if success {
                    ToastWindow.show("Saved, analyzing: \(message)", filePath: filePath)
                } else {
                    ToastWindow.show("Save failed. \(message)")
                }
            }
        }
    }

    // MARK: - Login Item

    private func isLoginItemEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        // Fallback for older macOS
        return false
    }

    @objc private func toggleLoginItem() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                print("[Capture] Login item error: \(error)")
                ToastWindow.show("Failed to update login item setting.")
            }
            updateLoginItemTitle()
        } else {
            ToastWindow.show("Requires macOS 13 or later.")
        }
    }

    // MARK: - Menu Actions

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func openPreferences() {
        NSWorkspace.shared.open(configFile)
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Main

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
