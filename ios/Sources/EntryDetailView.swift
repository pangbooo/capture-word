import AVFoundation
import SwiftUI

struct EntryDetailView: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("detailAutoplay") private var autoplay = false
    @State private var speech = AVSpeechSynthesizer()
    @State private var editing: EditTarget?
    @State private var deletion: DeleteTarget?
    @State private var notice: String?

    private enum EditTarget: Hashable, Identifiable {
        case entry, origin(UUID)
        var id: Self { self }
    }

    private enum DeleteTarget: Equatable {
        case entry, origin(UUID, last: Bool)
    }

    let id: UUID

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let entry = store.entry(id) {
                    header(entry)
                    term(entry)
                    Divider().overlay(Sketch.rule)
                    analysis(entry)
                    origins(entry)
                    if let examples = entry.analysis?.examples, !examples.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionCaption(title: "AI 例句")
                            ForEach(examples.indices, id: \.self) { index in
                                let example = examples[index]
                                Text(example.text).font(Sketch.title(example.text, size: 18, relativeTo: .body))
                                Text(example.translation).foregroundStyle(Sketch.muted)
                            }
                        }
                    }
                } else {
                    Button { dismiss() } label: { BackLabel(title: "词本") }
                        .buttonStyle(.plain)
                    Text("这条收藏已不存在。")
                }
            }
            .frame(maxWidth: 600, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Sketch.ink)
        .background(Sketch.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $editing) { target in
            if let entry = store.entry(id) {
                switch target {
                case .entry: EntryEditor(entry: entry, origin: nil)
                case .origin(let id):
                    if let origin = entry.origins.first(where: { $0.id == id }) {
                        EntryEditor(entry: entry, origin: origin)
                    }
                }
            }
        }
        .task(id: id) {
            if autoplay, let entry = store.entry(id) { speak(entry) }
        }
        .onDisappear { speech.stopSpeaking(at: .immediate) }
        .alert("CaptureWord", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .confirmationDialog("删除收藏", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                            titleVisibility: .visible, presenting: deletion) { target in
            Button(deletesEntry(target) ? "删除整个词条" : "删除这次收藏", role: .destructive) {
                remove(target)
            }
            Button("取消", role: .cancel) {}
        } message: { target in
            Text(deletesEntry(target) ? "整个词条、释义及剩余收藏记录都会被删除。" : "这次收藏的时间、出处和原句会被删除，其余记录会保留。")
        }
    }

    private func header(_ entry: WordEntry) -> some View {
        HStack {
            Button { dismiss() } label: { BackLabel(title: "词本") }.buttonStyle(.plain)
            Spacer()
            Button("编辑") { editing = .entry }.buttonStyle(SketchButton(dashed: true))
            Menu {
                if entry.analysis != nil {
                    Button("重新生成释义", systemImage: "arrow.clockwise") { generate() }
                        .disabled(store.isGenerating(id))
                }
                if !store.data.folders.isEmpty {
                    Menu("我的文件夹", systemImage: "folder") {
                        ForEach(store.data.folders) { folder in
                            let contains = folder.entries.contains(id)
                            Button(contains ? "从\(folder.name)移除" : "加入\(folder.name)",
                                   systemImage: contains ? "checkmark" : "folder") {
                                do { try store.setFolderMembership(entryID: id, folderID: folder.id, included: !contains) }
                                catch { notice = error.localizedDescription }
                            }
                        }
                    }
                }
                Button("删除整个词条", systemImage: "trash", role: .destructive) { deletion = .entry }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("更多操作")
            }
        }
    }

    private func term(_ entry: WordEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 3) {
                Text(entry.text)
                    .font(Sketch.title(entry.text, size: 33, relativeTo: .largeTitle))
                    .fixedSize(horizontal: false, vertical: true)
                    .background(alignment: .bottom) {
                        Rectangle().fill(Sketch.marker).frame(height: 10).rotationEffect(.degrees(-0.7))
                    }
                    .accessibilityAddTraits(.isHeader)
                    .textSelection(.enabled)
                Button { speak(entry) } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(Sketch.blue)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("播放原文发音")
                }
                .buttonStyle(.plain)
            }
            Text("\(entry.actualLanguage.label) → \(entry.output.label)")
                .font(Sketch.font(14, relativeTo: .footnote))
                .foregroundStyle(Sketch.muted)
        }
    }

    @ViewBuilder
    private func analysis(_ entry: WordEntry) -> some View {
        if let analysis = entry.analysis {
            VStack(alignment: .leading, spacing: 12) {
                SectionCaption(title: analysis.kind == .sentence ? "整句翻译" : "释义与用法")
                Text(analysis.meaning)
                    .font(Sketch.font(23, relativeTo: .title3))
                    .textSelection(.enabled)
                if let reading = analysis.reading {
                    Text(reading).foregroundStyle(Sketch.muted)
                }
                if let parts = analysis.breakdown, !parts.isEmpty {
                    SectionCaption(title: "AI 句子拆解").padding(.top, 5)
                    ForEach(parts.indices, id: \.self) { index in
                        let part = parts[index]
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(part.text)
                                .font(Sketch.title(part.text, size: 17, relativeTo: .body))
                                .background(alignment: .bottom) {
                                    Rectangle().fill(Sketch.marker).frame(height: 5)
                                }
                            Text(part.explanation).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(9)
                        .sketchPanel(fill: Sketch.eraser, border: Sketch.rule)
                    }
                }
                if let usage = analysis.usage {
                    if analysis.kind == .sentence { SectionCaption(title: "整体用法") }
                    Text(usage)
                }
                if store.isGenerating(id) {
                    ProgressView("正在生成释义…")
                } else if entry.needsRegeneration || entry.analysisContext != entry.currentContext {
                    Button("更新释义") { generate() }
                        .buttonStyle(SketchButton())
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                SketchHeading(text: "释义暂不可用")
                Text("已收藏原文，联网并配置 AI 后可生成。")
                if store.isGenerating(id) {
                    ProgressView("正在生成释义…")
                } else {
                    Button("生成释义") { generate() }.buttonStyle(SketchButton(primary: true))
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sketchPanel(fill: Sketch.tintedPaper, shadow: true)
        }
    }

    private func origins(_ entry: WordEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionCaption(title: "收藏记录（\(entry.origins.count)）")
            ForEach(entry.origins.sorted { $0.date > $1.date }) { origin in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        originLabel(origin)
                        Spacer(minLength: 2)
                        if origin.sentence == nil {
                            Button("补原句") { editing = .origin(origin.id) }
                                .frame(minHeight: 44)
                        }
                        Menu {
                            if origin.sentence != nil {
                                Button("编辑原句", systemImage: "pencil") { editing = .origin(origin.id) }
                            }
                            Button("删除这次收藏", systemImage: "trash", role: .destructive) {
                                deletion = .origin(origin.id, last: entry.origins.count == 1)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityLabel("收藏记录操作")
                        }
                    }
                    if let sentence = origin.sentence {
                        Text(sentence)
                            .font(Sketch.title(sentence, size: 19, relativeTo: .body))
                            .textSelection(.enabled)
                            .padding(.bottom, 10)
                    }
                }
                .padding(.leading, 11)
                .padding(.trailing, 4)
                .padding(.vertical, 2)
                .padding(.leading, origin.sentence == nil ? 0 : 5)
                .overlay(alignment: .leading) {
                    if origin.sentence != nil {
                        Rectangle().fill(Sketch.red).frame(width: 2).padding(.vertical, 10).padding(.leading, 7)
                    }
                }
                .sketchPanel(fill: origin.sentence == nil ? Sketch.eraser : .white,
                             border: origin.sentence == nil ? Sketch.rule : Sketch.ink,
                             shadow: origin.sentence != nil)
            }
        }
    }

    private func originLabel(_ origin: CaptureOrigin) -> some View {
        let name = store.data.sourceNames?[origin.sourceKey] ?? origin.sourceName
        return VStack(alignment: .leading, spacing: 1) {
            if let url = origin.url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
                Link(name, destination: url)
            } else {
                Text(name)
            }
            if let title = origin.title, !title.isEmpty { Text(title) }
            Text(origin.date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
                .foregroundStyle(Sketch.muted)
        }
        .font(Sketch.font(14, relativeTo: .footnote))
    }

    private func speak(_ entry: WordEntry) {
        speech.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: entry.text)
        utterance.voice = AVSpeechSynthesisVoice(language: entry.actualLanguage.speechCode)
        speech.speak(utterance)
    }

    private func generate() {
        Task {
            do { _ = try await store.generate(id) }
            catch MobileError.staleAnalysis {}
            catch { notice = error.localizedDescription }
        }
    }

    private func deletesEntry(_ target: DeleteTarget) -> Bool {
        switch target {
        case .entry: true
        case .origin(_, let last): last
        }
    }

    private func remove(_ target: DeleteTarget) {
        do {
            switch target {
            case .entry: try store.deleteEntry(id)
            case .origin(let originID, _): try store.deleteEntry(id, originID: originID)
            }
            if store.entry(id) == nil { dismiss() }
        } catch { notice = error.localizedDescription }
    }
}

private struct EntryEditor: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var input: InputLanguage
    @State private var output: OutputLanguage
    @State private var sentence: String
    @State private var notice: String?

    let entry: WordEntry
    let origin: CaptureOrigin?

    init(entry: WordEntry, origin: CaptureOrigin?) {
        self.entry = entry
        self.origin = origin
        _text = State(initialValue: entry.text)
        _input = State(initialValue: entry.input)
        _output = State(initialValue: entry.output)
        _sentence = State(initialValue: origin?.sentence ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Button { dismiss() } label: { BackLabel(title: "详情") }.buttonStyle(.plain)
                Text(origin == nil ? "编辑词条" : "编辑原句")
                    .font(Sketch.font(30, relativeTo: .largeTitle))
                    .accessibilityAddTraits(.isHeader)
                if origin == nil {
                    SectionCaption(title: "原文")
                    TextField("原文", text: $text, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...5)
                        .padding(11)
                        .sketchPanel()
                    SettingRow(title: "输入语言") { languageMenu($input) }
                    SettingRow(title: "输出语言") { outputMenu($output) }
                    Text("原句可在对应的收藏记录里补充。保存后，可在详情重新生成释义。")
                        .foregroundStyle(Sketch.muted)
                } else {
                    TextField("原句", text: $sentence, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(4...10)
                        .padding(11)
                        .sketchPanel()
                }
                if let notice { Text(notice).foregroundStyle(Sketch.red) }
            }
            .padding(.horizontal, 20)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: save) { Text("保存").frame(maxWidth: .infinity) }
                .buttonStyle(SketchButton(primary: true))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Sketch.paper)
        }
        .foregroundStyle(Sketch.ink)
        .background(Sketch.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func save() {
        do {
            if let origin {
                try store.updateSentence(entry.id, originID: origin.id, sentence: sentence)
            } else {
                try store.updateEntry(entry.id, text: text, input: input, output: output)
            }
            dismiss()
        } catch { notice = error.localizedDescription }
    }
}
