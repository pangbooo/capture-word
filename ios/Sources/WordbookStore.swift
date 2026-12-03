import Foundation
import Observation

enum MobileError: LocalizedError {
    case emptyText, unavailable, missingEntry, duplicateEntry, missingKey, analysisFailed, staleAnalysis

    var errorDescription: String? {
        switch self {
        case .emptyText: "请输入或粘贴要收藏的文字。"
        case .unavailable: "词本读取失败。原文件已保留，请重试。"
        case .missingEntry: "这条收藏已不存在。"
        case .duplicateEntry: "词本里已有相同原文和语言的词条。"
        case .missingKey: "请先在设置里添加 DeepSeek API Key。"
        case .analysisFailed: "释义生成失败，请稍后重试。"
        case .staleAnalysis: "词条已有更新，请重新生成释义。"
        }
    }
}

@MainActor @Observable
final class WordbookStore {
    static let shared = WordbookStore()

    private var book: Wordbook
    private var requestIDs: [UUID: UUID] = [:]
    private(set) var keyIsConfigured = false
    private(set) var keyLookupFailed = false

    var data: WordbookData { book.data }
    var unavailable: Bool { book.unavailable }

    init(url: URL = URL.applicationSupportDirectory
        .appending(path: "CaptureWord/wordbook.json")) {
        book = Wordbook(url: url, initialPreferences: Preferences())
        refreshKeyStatus()
    }

    func retryLoad() {
        book = Wordbook(url: book.url, initialPreferences: Preferences())
    }

    func entry(_ id: UUID) -> WordEntry? {
        data.entries.first { $0.id == id }
    }

    func capture(_ raw: String, origin: CaptureOrigin = CaptureOrigin()) throws -> WordEntry {
        let text = normalizedCapture(raw)
        guard !text.isEmpty else { throw MobileError.emptyText }
        guard !unavailable else { throw MobileError.unavailable }
        return try book.capture(text, origin: origin)
    }

    func updateEntry(_ id: UUID, text raw: String, input: InputLanguage,
                     output: OutputLanguage) throws {
        let text = normalizedCapture(raw)
        guard !text.isEmpty else { throw MobileError.emptyText }
        try book.change { data in
            guard let index = data.entries.firstIndex(where: { $0.id == id }) else {
                throw MobileError.missingEntry
            }
            var entry = data.entries[index]
            let original = entry
            let detected = InputLanguage.automatic.resolved(for: text)
            let language = input == .automatic ? detected : input
            guard !data.entries.contains(where: { $0.id != id && $0.matches(text: text, language: language) }) else {
                throw MobileError.duplicateEntry
            }
            entry.text = text
            entry.detected = detected
            entry.input = input
            entry.output = output
            if entry.currentContext != original.currentContext {
                entry.needsRegeneration = true
                entry.wordReview = nil
            }
            data.entries[index] = entry
        }
        requestIDs[id] = nil
    }

    func updateSentence(_ id: UUID, originID: UUID, sentence: String) throws {
        try book.change { data in
            guard let index = data.entries.firstIndex(where: { $0.id == id }),
                  let originIndex = data.entries[index].origins.firstIndex(where: { $0.id == originID }) else {
                throw MobileError.missingEntry
            }
            var entry = data.entries[index]
            let previousContext = entry.currentContext
            let value = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.origins[originIndex].sentence = value.isEmpty ? nil : value
            if entry.currentContext != previousContext {
                entry.needsRegeneration = true
                entry.wordReview = nil
            }
            data.entries[index] = entry
        }
        requestIDs[id] = nil
    }

    func createFolder(_ name: String) throws {
        do {
            try book.change { try $0.setFolderName(name, section: .personal, id: nil) }
        } catch let error as OrganizationError {
            throw NSError(domain: "CaptureWord", code: 1, userInfo: [NSLocalizedDescriptionKey: error.message])
        }
    }

    func setFolderMembership(entryID: UUID, folderID: UUID, included: Bool) throws {
        try book.change { data in
            guard data.entries.contains(where: { $0.id == entryID }),
                  let index = data.folders.firstIndex(where: { $0.id == folderID }) else {
                throw MobileError.missingEntry
            }
            if included { data.folders[index].entries.insert(entryID) }
            else { data.folders[index].entries.remove(entryID) }
        }
    }

    func deleteEntry(_ id: UUID, originID: UUID? = nil) throws {
        try book.change { data in
            guard let index = data.entries.firstIndex(where: { $0.id == id }) else {
                throw MobileError.missingEntry
            }
            if let originID {
                let before = data.entries[index]
                guard before.origins.contains(where: { $0.id == originID }) else {
                    throw MobileError.missingEntry
                }
                data.entries[index].origins.removeAll { $0.id == originID }
                if !data.entries[index].origins.isEmpty {
                    if data.entries[index].currentContext != before.currentContext {
                        data.entries[index].needsRegeneration = true
                        data.entries[index].wordReview = nil
                    }
                    return
                }
            }
            data.entries.remove(at: index)
            for index in data.folders.indices { data.folders[index].entries.remove(id) }
        }
        requestIDs[id] = nil
    }

    func setPreferences(input: InputLanguage, output: OutputLanguage) throws {
        guard data.preferences.input != input || data.preferences.output != output else { return }
        try book.change {
            $0.preferences.input = input
            $0.preferences.output = output
        }
    }

    func saveKey(_ value: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        try Keychain.write(key)
        refreshKeyStatus()
    }

    func removeKey() throws {
        try Keychain.remove()
        refreshKeyStatus()
    }

    private func refreshKeyStatus() {
        do {
            keyIsConfigured = try Keychain.read()?.isEmpty == false
            keyLookupFailed = false
        } catch {
            keyLookupFailed = true
        }
    }

    func isGenerating(_ id: UUID) -> Bool { requestIDs[id] != nil }

    func generate(_ id: UUID, reuse: Bool = false) async throws -> String {
        guard let entry = entry(id) else { throw MobileError.missingEntry }
        if reuse, let meaning = entry.reusableMeaning { return meaning }
        guard let key = try Keychain.read(), !key.isEmpty else { throw MobileError.missingKey }

        let ticket = UUID()
        let context = entry.currentContext
        requestIDs[id] = ticket
        defer {
            if requestIDs[id] == ticket { requestIDs[id] = nil }
        }

        let analysis: Analysis
        do {
            analysis = try await DeepSeekClient(model: "deepseek-flash").analyze(entry, key: key)
        } catch {
            guard requestIDs[id] == ticket, self.entry(id)?.currentContext == context else {
                throw MobileError.staleAnalysis
            }
            throw MobileError.analysisFailed
        }

        try Task.checkCancellation()
        guard requestIDs[id] == ticket, self.entry(id)?.currentContext == context else {
            throw MobileError.staleAnalysis
        }
        try book.change { data in
            guard let index = data.entries.firstIndex(where: { $0.id == id }) else {
                throw MobileError.missingEntry
            }
            data.entries[index].analysis = analysis
            data.entries[index].analysisContext = context
            data.entries[index].needsRegeneration = false
            data.entries[index].wordReview = nil
        }
        return analysis.meaning
    }

    func captureResult(_ text: String, origin: CaptureOrigin = CaptureOrigin()) async throws -> String {
        let entry = try capture(text, origin: origin)
        do {
            return try await generate(entry.id, reuse: true)
        } catch {
            return "已收藏。释义暂不可用，可在词条详情重试。"
        }
    }
}

extension InputLanguage {
    var label: String {
        switch self {
        case .automatic: "自动识别"
        case .en: "英语"
        case .ja: "日语"
        case .zh: "中文"
        }
    }
}

extension OutputLanguage {
    var label: String { self == .zh ? "中文" : "英文" }
}
