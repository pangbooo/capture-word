import SwiftUI

private struct WordFilter: Equatable {
    var month: Date?
    var day: Date?
    var source: String?
    var folder: UUID?

    static let calendar = Calendar.current
    static func monthStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    func matches(_ origin: CaptureOrigin) -> Bool {
        if let source, origin.sourceKey != source { return false }
        if let day { return Self.calendar.isDate(origin.date, inSameDayAs: day) }
        if let month { return Self.calendar.isDate(origin.date, equalTo: month, toGranularity: .month) }
        return true
    }
}

struct WordbookView: View {
    @Environment(WordbookStore.self) private var store
    @State private var query = ""
    @State private var filter = WordFilter()
    @State private var showCapture = false
    @State private var path: [Route] = []

    private enum Route: Hashable {
        case filter, settings, entry(UUID)
    }

    private var rows: [(entry: WordEntry, origin: CaptureOrigin)] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = store.data
        let folder = data.folders.first { $0.id == filter.folder }
        return data.entries.compactMap { entry in
            if let folder, !folder.entries.contains(entry.id) { return nil }
            guard let origin = entry.origins.filter(filter.matches).max(by: { $0.date < $1.date }) else {
                return nil
            }
            if !term.isEmpty {
                let searchable = [entry.text, entry.analysis?.meaning ?? ""]
                    + entry.origins.compactMap(\.sentence)
                guard searchable.contains(where: { $0.localizedStandardContains(term) }) else { return nil }
            }
            return (entry, origin)
        }.sorted {
            ($0.entry.latest?.date ?? $0.origin.date) > ($1.entry.latest?.date ?? $1.origin.date)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 14) {
                header
                searchBar
                resultsHeader
                results
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Sketch.paper.ignoresSafeArea())
            .foregroundStyle(Sketch.ink)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .entry(let id): EntryDetailView(id: id)
                case .settings: SettingsView()
                case .filter:
                    FilterView(current: filter) { filter = $0 }
                }
            }
            .sheet(isPresented: $showCapture) {
                ManualCaptureView { id in
                    showCapture = false
                    path.append(.entry(id))
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("词本")
                .font(Sketch.font(33, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("设置") { path.append(.settings) }
                .buttonStyle(SketchButton())
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Sketch.ink).accessibilityHidden(true)
            TextField("搜索原文、释义或原句", text: $query)
                .accessibilityIdentifier("wordbook.search")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("清空搜索")
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .sketchPanel(fill: Sketch.paper)
    }

    private var resultsHeader: some View {
        HStack(spacing: 10) {
            SectionCaption(title: "最近收藏")
            Spacer()
            Button { showCapture = true } label: {
                Image(systemName: "plus").accessibilityLabel("添加收藏")
            }
            .buttonStyle(SketchButton())
            .disabled(store.unavailable)
            Button("筛选") { path.append(.filter) }
                .buttonStyle(SketchButton(primary: filter != WordFilter()))
        }
    }

    @ViewBuilder
    private var results: some View {
        if store.unavailable {
            VStack(alignment: .leading, spacing: 12) {
                Text(MobileError.unavailable.localizedDescription)
                Button("重新读取") { store.retryLoad() }.buttonStyle(SketchButton())
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sketchPanel(fill: Sketch.tintedPaper)
        } else if rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SketchHeading(text: store.data.entries.isEmpty ? "还没有收藏" : "没有匹配的词条")
                if store.data.entries.isEmpty {
                    Text("复制阅读时遇到的文字，点＋添加到词本。")
                        .foregroundStyle(Sketch.muted)
                } else {
                    Button("清除搜索和筛选") {
                        query = ""
                        filter = WordFilter()
                    }
                    .buttonStyle(SketchButton())
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sketchPanel(fill: Sketch.paper, shadow: true)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows, id: \.entry.id) { row in
                        NavigationLink(value: Route.entry(row.entry.id)) {
                            entryRow(row.entry, origin: row.origin)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 15)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func entryRow(_ entry: WordEntry, origin: CaptureOrigin) -> some View {
        let sourceCount = Set(entry.origins.map(\.sourceKey)).count
        let source = store.data.sourceNames?[origin.sourceKey] ?? origin.sourceName
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.text)
                    .font(Sketch.title(entry.text, size: 23, relativeTo: .title3))
                    .lineLimit(2)
                Text(entry.analysis?.meaning ?? "释义暂不可用")
                    .foregroundStyle(entry.analysis == nil ? Sketch.muted : Sketch.ink)
                    .lineLimit(2)
                Text("\(source)\(sourceCount > 1 ? " 等 \(sourceCount) 个出处" : "") · \(origin.date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))))")
                    .font(Sketch.font(13, relativeTo: .footnote))
                    .foregroundStyle(Sketch.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote)
                .foregroundStyle(Sketch.blue)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { Divider().overlay(Sketch.rule) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct FilterView: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WordFilter
    @State private var showFolderEditor = false
    let apply: (WordFilter) -> Void

    init(current: WordFilter, apply: @escaping (WordFilter) -> Void) {
        _draft = State(initialValue: current)
        self.apply = apply
    }

    private var origins: [CaptureOrigin] { store.data.entries.flatMap(\.origins) }
    private var months: [Date] { Set(origins.map { WordFilter.monthStart($0.date) }).sorted(by: >) }
    private var days: [Date] {
        let dates = origins.map(\.date).filter { draft.month == nil || WordFilter.monthStart($0) == draft.month }
        return Set(dates.map { WordFilter.calendar.startOfDay(for: $0) }).sorted(by: >)
    }
    private var sources: [String] {
        Set(origins.map(\.sourceKey)).sorted { sourceName($0).localizedStandardCompare(sourceName($1)) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Button { dismiss() } label: { BackLabel(title: "返回词本") }.buttonStyle(.plain)
                        Spacer()
                        Button("重置") { draft = WordFilter() }.frame(minHeight: 44)
                    }
                    Text("筛选").font(Sketch.font(32, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption(title: "日期")
                    SettingRow(title: "月份") {
                        Picker("月份", selection: Binding(get: { draft.month }, set: { value in
                            draft.month = value
                            draft.day = nil
                        })) {
                            Text("全部月份").tag(nil as Date?)
                            ForEach(months, id: \.self) { month in
                                Text(month.formatted(.dateTime.year().month(.wide).locale(Locale(identifier: "zh_CN"))))
                                    .tag(Optional(month))
                            }
                        }
                        .labelsHidden()
                    }
                    SettingRow(title: "具体日期") {
                        Picker("具体日期", selection: $draft.day) {
                            Text("全部日期").tag(nil as Date?)
                            ForEach(days, id: \.self) { day in
                                Text(day.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
                                    .tag(Optional(day))
                            }
                        }
                        .labelsHidden()
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption(title: "按出处")
                    SettingRow(title: "网站或 App") {
                        Picker("网站或 App", selection: $draft.source) {
                            Text("全部出处").tag(nil as String?)
                            ForEach(sources, id: \.self) { key in
                                Text(sourceName(key)).tag(Optional(key))
                            }
                        }
                        .labelsHidden()
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        SectionCaption(title: "我的文件夹")
                        Spacer()
                        Button("+ 新建文件夹") { showFolderEditor = true }
                            .buttonStyle(SketchButton(dashed: true))
                            .disabled(store.unavailable)
                    }
                    ForEach(store.data.folders) { folder in
                        Button {
                            draft.folder = draft.folder == folder.id ? nil : folder.id
                        } label: {
                            SettingRow(title: folder.name) {
                                Image(systemName: draft.folder == folder.id ? "checkmark" : "chevron.right")
                                    .font(.footnote)
                                    .foregroundStyle(Sketch.blue)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(draft.folder == folder.id ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                apply(draft)
                dismiss()
            } label: {
                Text("应用筛选").frame(maxWidth: .infinity)
            }
            .buttonStyle(SketchButton(primary: true))
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Sketch.paper)
        }
        .foregroundStyle(Sketch.ink)
        .background(Sketch.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showFolderEditor) { FolderEditor() }
    }

    private func sourceName(_ key: String) -> String {
        store.data.sourceNames?[key] ?? origins.first(where: { $0.sourceKey == key })?.sourceName ?? key
    }
}

private struct FolderEditor: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var name = ""
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建文件夹").font(Sketch.font(23, relativeTo: .title3)).accessibilityAddTraits(.isHeader)
            TextField("文件夹名称", text: $name)
                .focused($focused)
                .padding(11)
                .sketchPanel(fill: .white, border: focused ? Sketch.blue : Sketch.ink)
            if let notice { Text(notice).foregroundStyle(Sketch.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(SketchButton())
                Button("创建") {
                    do { try store.createFolder(name); dismiss() }
                    catch { notice = error.localizedDescription }
                }
                .buttonStyle(SketchButton(primary: true))
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .sketchPanel(shadow: true)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Sketch.ink)
        .background(Sketch.paper.ignoresSafeArea())
        .presentationDetents([.medium])
    }
}
