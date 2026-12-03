import SwiftUI

struct ManualCaptureView: View {
    @Environment(WordbookStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var sentence = ""
    @State private var errorMessage: String?
    let didSave: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("原文", text: $text, axis: .vertical)
                        .accessibilityIdentifier("capture.text")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(3...7)
                        .padding(12)
                        .sketchPanel()
                    TextField("原句（选填）", text: $sentence, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(2...5)
                        .padding(12)
                        .sketchPanel()
                    if let errorMessage { Text(errorMessage).foregroundStyle(Sketch.red) }
                }
                .padding(20)
            }
            .foregroundStyle(Sketch.ink)
            .background(Sketch.paper.ignoresSafeArea())
            .navigationTitle("添加收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("收藏") { save() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            let sentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let entry = try store.capture(text, origin: CaptureOrigin(sentence: sentence.isEmpty ? nil : sentence))
            didSave(entry.id)
            if store.keyIsConfigured {
                Task { _ = try? await store.generate(entry.id, reuse: true) }
            }
        } catch { errorMessage = error.localizedDescription }
    }
}
