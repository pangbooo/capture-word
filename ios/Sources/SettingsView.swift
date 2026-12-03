import SwiftUI
import UserNotifications

func languageMenu(_ choice: Binding<InputLanguage>) -> some View {
    Picker("输入语言", selection: choice) {
        ForEach(InputLanguage.allCases, id: \.self) { language in
            Text(language.label).tag(language)
        }
    }
    .labelsHidden()
}

func outputMenu(_ choice: Binding<OutputLanguage>) -> some View {
    Picker("输出语言", selection: choice) {
        Text(OutputLanguage.zh.label).tag(OutputLanguage.zh)
        Text(OutputLanguage.en.label).tag(OutputLanguage.en)
    }
    .labelsHidden()
}

struct SettingsView: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("detailAutoplay") private var autoplay = false
    @State private var notice: String?
    @State private var showKey = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { dismiss() } label: { BackLabel(title: "词本") }.buttonStyle(.plain)
                Text("设置").font(Sketch.font(31, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption(title: "语言")
                    SettingRow(title: "默认输入语言") {
                        languageMenu(Binding(get: { store.data.preferences.input },
                                             set: { saveLanguages($0, store.data.preferences.output) }))
                    }
                    SettingRow(title: "默认输出语言") {
                        outputMenu(Binding(get: { store.data.preferences.output },
                                           set: { saveLanguages(store.data.preferences.input, $0) }))
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption(title: "语音")
                    Toggle("进入详情时自动播放", isOn: $autoplay)
                        .frame(minHeight: 47)
                        .overlay(alignment: .bottom) { Divider().overlay(Sketch.rule) }
                }
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption(title: "查词")
                    Button { showKey = true } label: {
                        SettingRow(title: "DeepSeek API Key") {
                            trailing(store.keyLookupFailed ? "钥匙串读取失败" : store.keyIsConfigured ? "已配置" : "未配置")
                        }
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        ShortcutGuide()
                    } label: {
                        SettingRow(title: "设置快捷收词") { trailing("查看说明") }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .foregroundStyle(Sketch.ink)
        .background(Sketch.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showKey) { KeySettings() }
        .alert("设置未保存", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(notice ?? "") }
    }

    private func trailing(_ value: String) -> some View {
        Label {
            Text(value)
        } icon: {
            Image(systemName: "chevron.right").font(.footnote)
        }
        .foregroundStyle(Sketch.blue)
    }

    private func saveLanguages(_ input: InputLanguage, _ output: OutputLanguage) {
        do { try store.setPreferences(input: input, output: output) }
        catch { notice = error.localizedDescription }
    }
}

private struct KeySettings: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var notice: String?
    @State private var remove = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    SecureField(store.keyIsConfigured ? "••••••••" : "输入 DeepSeek API Key", text: $key)
                        .accessibilityLabel("DeepSeek API Key")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .sketchPanel()
                    Text("Key 保存在本机钥匙串。查词时会把原文和已保存的原句发送给 DeepSeek。")
                        .foregroundStyle(Sketch.muted)
                    if store.keyIsConfigured {
                        Button("清除 API Key", role: .destructive) { remove = true }.foregroundStyle(Sketch.red)
                    }
                    if let notice { Text(notice).foregroundStyle(Sketch.red) }
                }
                .padding(20)
            }
            .background(Sketch.paper.ignoresSafeArea())
            .navigationTitle("DeepSeek API Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { try store.saveKey(key); dismiss() }
                        catch { notice = error.localizedDescription }
                    }
                }
            }
            .confirmationDialog("清除本机 API Key？", isPresented: $remove, titleVisibility: .visible) {
                Button("清除", role: .destructive) {
                    do { try store.removeKey(); key = "" }
                    catch { notice = error.localizedDescription }
                }
            }
        }
    }
}

private struct ShortcutGuide: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Button { dismiss() } label: { BackLabel(title: "设置") }.buttonStyle(.plain)
                Text("设置快捷收词").font(Sketch.font(30, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                Text("新建快捷指令，添加「获取剪贴板」和 CaptureWord 的「查词并收藏」，把剪贴板内容传给「文字」。")
                Link(destination: URL(string: "shortcuts://")!) {
                    Text("打开快捷指令").frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(.white)
                        .sketchPanel(fill: Sketch.blue, shadow: true)
                }
                SketchHeading(text: "轻点背面").padding(.top, 10)
                Text("在「设置 → 辅助功能 → 触控 → 轻点背面」选择轻点两下或三下，再选择这条快捷指令。")
                SketchHeading(text: "操作按钮").padding(.top, 10)
                Text("在兼容机型的「设置 → 操作按钮」选择「快捷指令」，再绑定这条快捷指令。")
                SketchHeading(text: "分享菜单").padding(.top, 10)
                Text("在快捷指令详情中打开「在共享表单中显示」，接收文本，并把「快捷指令输入」传给「文字」。")
                SketchHeading(text: "结果通知").padding(.top, 10)
                Text("若系统卡片无法显示，可在快捷指令动作里启用「用通知显示结果」。")
                Button("允许结果通知") {
                    Task {
                        do {
                            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                            notice = allowed ? "已允许显示结果通知。" : "可在 iPhone 的通知设置里允许 CaptureWord 显示通知。"
                        } catch {
                            notice = "无法开启结果通知，请稍后重试。"
                        }
                    }
                }
                .buttonStyle(SketchButton())
                if let notice { Text(notice).foregroundStyle(Sketch.muted) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .foregroundStyle(Sketch.ink)
        .background(Sketch.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}
