import AppKit
import ApplicationServices
import NaturalLanguage

struct Selection {
    let text: String
    var origin: CaptureOrigin
    let bounds: CGRect?
}

final class SelectionReader {
    private var isReading = false

    func read(completion: @escaping (Selection?) -> Void) {
        guard !isReading else { return }
        guard let app = NSWorkspace.shared.frontmostApplication else { completion(nil); return }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.15)
        let window = element(application, kAXFocusedWindowAttribute)
        let focused = element(application, kAXFocusedUIElementAttribute)
        let title = window.flatMap { attribute($0, kAXTitleAttribute) as? String }
        let origin = CaptureOrigin(app: app.localizedName, title: title, url: location(focused, window))

        if let focused, let selected = attribute(focused, kAXSelectedTextAttribute) as? String, !selected.isEmpty {
            completion(selection(text: selected, focused: focused, origin: origin))
            return
        }

        isReading = true
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        let previous = pasteboard.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: down)
            event?.flags = .maskCommand
            event?.postToPid(app.processIdentifier)
        }
        awaitCopy(pasteboard: pasteboard, oldCount: changeCount, previous: previous,
                  pid: app.processIdentifier, focused: focused, origin: origin,
                  deadline: ProcessInfo.processInfo.systemUptime + 0.55, completion: completion)
    }

    private func awaitCopy(pasteboard: NSPasteboard, oldCount: Int, previous: [[(NSPasteboard.PasteboardType, Data)]],
                           pid: pid_t, focused: AXUIElement?, origin: CaptureOrigin, deadline: TimeInterval,
                           completion: @escaping (Selection?) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [self] in
            let count = pasteboard.changeCount
            let sameApp = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            if count != oldCount, sameApp {
                let copied = pasteboard.string(forType: .string)
                if pasteboard.changeCount == count {
                    let originals = previous.map { types in
                        let item = NSPasteboardItem()
                        for (type, data) in types { item.setData(data, forType: type) }
                        return item
                    }
                    pasteboard.clearContents()
                    if !originals.isEmpty { pasteboard.writeObjects(originals) }
                }
                isReading = false
                completion(copied.flatMap { selection(text: $0, focused: focused, origin: origin) })
            } else if sameApp, ProcessInfo.processInfo.systemUptime < deadline {
                awaitCopy(pasteboard: pasteboard, oldCount: oldCount, previous: previous, pid: pid,
                          focused: focused, origin: origin, deadline: deadline, completion: completion)
            } else {
                isReading = false
                completion(nil)
            }
        }
    }

    private func selection(text: String, focused: AXUIElement?, origin: CaptureOrigin) -> Selection? {
        let cleaned = normalizedCapture(text)
        guard !cleaned.isEmpty else { return nil }
        var result = Selection(text: cleaned, origin: origin, bounds: nil)
        guard let focused,
              let rangeValue = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return result }
        let range = rangeValue as! AXValue
        var selected = CFRange()
        guard AXValueGetValue(range, .cfRange, &selected) && selected.location >= 0 && selected.length > 0 else {
            return result
        }

        var value: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(focused, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                       range, &value) == .success,
           let value, CFGetTypeID(value) == AXValueGetTypeID() {
            var bounds = CGRect.zero
            if AXValueGetValue(value as! AXValue, .cgRect, &bounds), !bounds.isEmpty,
               bounds.minX.isFinite, bounds.minY.isFinite, bounds.width.isFinite, bounds.height.isFinite,
               let main = NSScreen.screens.first {
                result = Selection(text: cleaned, origin: origin,
                                   bounds: CGRect(x: bounds.minX, y: main.frame.maxY - bounds.maxY,
                                                  width: bounds.width, height: bounds.height))
            }
        }

        guard let surrounding = attribute(focused, kAXValueAttribute) as? String,
              surrounding.utf16.count <= 120_000,
              selected.location <= surrounding.utf16.count,
              selected.length <= surrounding.utf16.count - selected.location,
              let selectionRange = Range(NSRange(location: selected.location, length: selected.length), in: surrounding),
              normalizedCapture(String(surrounding[selectionRange])) == cleaned else { return result }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = surrounding
        let sentenceRange = tokenizer.tokenRange(at: selectionRange.lowerBound)
        if sentenceRange.lowerBound <= selectionRange.lowerBound,
           sentenceRange.upperBound >= selectionRange.upperBound {
            let sentence = normalizedCapture(String(surrounding[sentenceRange]))
            if sentence != cleaned, sentence.count <= 1200 { result.origin.sentence = sentence }
        }
        return result
    }

    private func location(_ focused: AXUIElement?, _ window: AXUIElement?) -> URL? {
        var current = focused
        for _ in 0..<12 {
            guard let node = current else { break }
            if attribute(node, kAXRoleAttribute) as? String == "AXWebArea",
               let url = webURL(attribute(node, kAXURLAttribute)) { return url }
            current = element(node, kAXParentAttribute)
        }
        return window.flatMap { webURL(attribute($0, kAXDocumentAttribute)) }
    }

    private func webURL(_ value: CFTypeRef?) -> URL? {
        let url = (value as? URL) ?? (value as? String).flatMap { URL(string: $0) }
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil else { return nil }
        return url
    }

    private func attribute(_ object: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(object, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func element(_ object: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(object, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
