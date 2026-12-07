import AppKit
import ScreenCaptureKit
import Vision

@MainActor
final class SubtitleCapture {
    struct Region {
        let image: CGImage
        let bounds: CGRect
    }

    private var window: NSPanel?

    func pickRegion(on screen: NSScreen) async throws -> Region? {
        guard let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            throw CaptureError.noImage
        }
        let image = try await screenshot(displayID, screen: screen)
        return await withCheckedContinuation { continuation in
            let panel = SubtitleRegionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                            backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            let picker = SubtitleRegionView(image: image, size: screen.frame.size) { [weak self] region in
                self?.window?.orderOut(nil)
                self?.window = nil
                continuation.resume(returning: region)
            }
            panel.contentView = picker
            window = panel
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(picker)
        }
    }

    private func screenshot(_ id: CGDirectDisplayID, screen: NSScreen) async throws -> CGImage {
        if #available(macOS 14.0, *) {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noImage }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = Int(screen.frame.width * screen.backingScaleFactor)
            config.height = Int(screen.frame.height * screen.backingScaleFactor)
            config.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        guard let image = CGDisplayCreateImage(id) else { throw CaptureError.noImage }
        return image
    }

    enum CaptureError: Error { case noImage }

    nonisolated static func recognize(_ image: CGImage, input: InputLanguage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let preferred: [String]
        switch input {
        case .automatic: preferred = ["en-US", "ja-JP", "zh-Hans", "zh-Hant"]
        case .en: preferred = ["en-US"]
        case .ja: preferred = ["ja-JP", "en-US"]
        case .zh: preferred = ["zh-Hans", "zh-Hant", "en-US"]
        }
        let supported = try request.supportedRecognitionLanguages()
        let languages = preferred.filter(supported.contains)
        if !languages.isEmpty { request.recognitionLanguages = languages }
        request.automaticallyDetectsLanguage = input == .automatic
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let lines = (request.results ?? []).sorted { a, b in
            let lineHeight = min(a.boundingBox.height, b.boundingBox.height)
            if abs(a.boundingBox.midY - b.boundingBox.midY) < lineHeight / 2 {
                return a.boundingBox.minX < b.boundingBox.minX
            }
            return a.boundingBox.midY > b.boundingBox.midY
        }
        return normalizedCapture(lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
    }
}

private final class SubtitleRegionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SubtitleRegionView: NSView {
    private let image: CGImage
    private let backdrop: NSImage
    private var finish: ((SubtitleCapture.Region?) -> Void)?
    private var start: NSPoint?
    private var selection = NSRect.zero

    init(image: CGImage, size: NSSize, finish: @escaping (SubtitleCapture.Region?) -> Void) {
        self.image = image
        self.backdrop = NSImage(cgImage: image, size: size)
        self.finish = finish
        super.init(frame: NSRect(origin: .zero, size: size))
        setAccessibilityLabel("拖动框选字幕，按 Esc 取消")
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        backdrop.draw(in: bounds)
        let shade = NSBezierPath(rect: bounds)
        if !selection.isEmpty { shade.appendRect(selection) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.35).setFill()
        shade.fill()
        NSColor.white.setStroke()
        if !selection.isEmpty { NSBezierPath(rect: selection).stroke() }
        if start == nil {
            let instruction = "拖动框选字幕 · Esc 取消" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                                                            .foregroundColor: NSColor.white]
            let size = instruction.size(withAttributes: attributes)
            instruction.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.maxY - 90), withAttributes: attributes)
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = convert(event.locationInWindow, from: nil)
        selection = NSRect(x: min(start.x, end.x), y: min(start.y, end.y),
                           width: abs(end.x - start.x), height: abs(end.y - start.y)).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        start = nil
        guard selection.width >= 4, selection.height >= 4 else {
            selection = .zero
            needsDisplay = true
            return
        }
        let scaleX = CGFloat(image.width) / bounds.width
        let scaleY = CGFloat(image.height) / bounds.height
        let crop = CGRect(x: selection.minX * scaleX, y: (bounds.maxY - selection.maxY) * scaleY,
                          width: selection.width * scaleX, height: selection.height * scaleY).integral
        let region = image.cropping(to: crop).map {
            SubtitleCapture.Region(image: $0, bounds: window?.convertToScreen(convert(selection, to: nil)) ?? selection)
        }
        complete(with: region)
    }

    override func cancelOperation(_ sender: Any?) { complete(with: nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil) }
        else { super.keyDown(with: event) }
    }

    private func complete(with region: SubtitleCapture.Region?) {
        let completion = finish
        finish = nil
        completion?(region)
    }
}
