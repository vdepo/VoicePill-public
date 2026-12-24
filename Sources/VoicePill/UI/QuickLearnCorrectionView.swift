import SwiftUI

@MainActor
final class QuickLearnModel: ObservableObject {
    @Published var sourceText: String = ""
    @Published var targetText: String = ""
    @Published var transcriptWords: [String] = []
    @Published var feedbackMessage: String?
    @Published var feedbackIsError: Bool = false

    @Published var transcript = ""
    @Published var bundle: String?
    @Published var local = false
    func prefill(from transcript: String, bundle: String? = nil) {
        self.transcript = transcript
        self.bundle = bundle
        local = bundle != nil
        feedbackMessage = nil
        feedbackIsError = false
        targetText = ""
        let words = Self.extractUniqueWords(from: transcript)
        transcriptWords = words
        if words.count <= 2 {
            sourceText = words.joined(separator: " ")
        } else {
            sourceText = ""
        }
    }

    func selectWord(_ word: String) {
        feedbackMessage = nil
        feedbackIsError = false
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            sourceText = word
        } else if trimmed.localizedLowercase == word.localizedLowercase {
            sourceText = ""
        } else {
            sourceText = "\(trimmed) \(word)"
        }
    }

    static func extractUniqueWords(from transcript: String) -> [String] {
        let trimSet = CharacterSet.punctuationCharacters.union(.symbols).union(.whitespacesAndNewlines)
        var seen: Set<String> = []
        var result: [String] = []
        for raw in transcript.split(whereSeparator: \.isWhitespace) {
            let cleaned = String(raw).trimmingCharacters(in: trimSet)
            guard !cleaned.isEmpty else { continue }
            let key = cleaned.localizedLowercase
            if seen.insert(key).inserted {
                result.append(cleaned)
            }
            if result.count >= 24 {
                break
            }
        }
        return result
    }
}

struct QuickLearnCorrectionView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var model: QuickLearnModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if !model.transcript.isEmpty {
                    Section("Последняя диктовка") {
                        Text(model.transcript)
                            .font(.body)
                            .lineLimit(3)
                            .textSelection(.enabled)

                        if !model.transcriptWords.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(model.transcriptWords, id: \.self) { word in
                                        Button(word) {
                                            model.selectWord(word)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Правило исправления") {
                    if let bundle = model.bundle {
                        Toggle("Только в \(bundle)", isOn: $model.local)
                    }
                    TextField("Распознано", text: $model.sourceText, prompt: Text("апп стор"))
                    TextField("Заменить на", text: $model.targetText, prompt: Text("App Store"))

                    if let feedback = model.feedbackMessage, !feedback.isEmpty {
                        Label(feedback, systemImage: model.feedbackIsError
                              ? "exclamationmark.triangle" : "checkmark.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Отмена") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Button("Сохранить в словарь") {
                    if appState.addScopedCorrection(source: model.sourceText, target: model.targetText, bundle: model.local ? model.bundle : nil) {
                        onClose()
                    } else {
                        model.feedbackIsError = true
                        model.feedbackMessage = "Заполните оба поля"
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    SmartDictionary.parseTriggers(model.sourceText).isEmpty
                        || model.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 460, height: model.transcript.isEmpty ? 280 : 410)
    }
}
