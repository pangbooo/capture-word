import AppIntents
import SwiftUI
import UserNotifications

@main
struct CaptureWordApp: App {
    @State private var store = WordbookStore.shared

    var body: some Scene {
        WindowGroup {
            WordbookView()
                .environment(store)
                .tint(Sketch.blue)
                .font(Sketch.font())
                .preferredColorScheme(.light)
        }
    }
}

struct CaptureTextIntent: AppIntent {
    static var title: LocalizedStringResource = "查词并收藏"
    static var description = IntentDescription("保存传入的文字并返回简短释义，可传入原句和网页地址。")

    @Parameter(title: "文字")
    var text: String

    @Parameter(title: "原句")
    var sentence: String?

    @Parameter(title: "网页地址")
    var url: URL?

    @Parameter(title: "来源 App")
    var sourceApp: String?

    @Parameter(title: "用通知显示结果", default: false)
    var notify: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("查词并收藏 \(\.$text)") {
            \.$sentence
            \.$url
            \.$sourceApp
            \.$notify
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let context = sentence?.trimmingCharacters(in: .whitespacesAndNewlines)
        let app = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = CaptureOrigin(app: app?.isEmpty == false ? app : nil,
                                   url: url, sentence: context?.isEmpty == false ? context : nil)
        let result = try await WordbookStore.shared.captureResult(text, origin: origin)
        if notify {
            let content = UNMutableNotificationContent()
            content.title = "CaptureWord"
            content.subtitle = String(normalizedCapture(text).prefix(64))
            content.body = result
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
        return .result(value: result, dialog: IntentDialog(stringLiteral: result))
    }
}

struct CaptureWordShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureTextIntent(),
            phrases: ["使用\(.applicationName)查词", "Capture text with \(.applicationName)"],
            shortTitle: "查词并收藏",
            systemImageName: "bookmark"
        )
    }
}
