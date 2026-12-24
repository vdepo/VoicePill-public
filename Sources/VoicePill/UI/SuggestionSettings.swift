import SwiftUI

struct SuggestionSettings: View {
    @ObservedObject var app: AppState
    @ObservedObject var suggestions: CorrectionSuggestions
    var body: some View {
        Section("Исправления словаря") {
            Toggle("Предлагать правило после трёх исправлений", isOn: $app.learnEdits)
            Text("После подтверждённой вставки VoicePill до 8 секунд проверяет только вставленный фрагмент. Пары слов хранятся на Mac до 30 дней.").font(.caption).foregroundStyle(.secondary)
            ForEach(suggestions.ready) { item in
                VStack(alignment: .leading) {
                    Text("\(item.source) → \(item.target)")
                    Text(item.bundle).foregroundStyle(.secondary)
                    let conflict = app.hasRule(item.source, bundle: item.bundle)
                    if conflict { Text("Уже есть правило для этого слова").foregroundStyle(.orange) }
                    HStack {
                        Button("Только здесь") { app.accept(item, local: true) }.disabled(conflict)
                        Button("Во всех приложениях") { app.accept(item, local: false) }.disabled(conflict)
                        Button("Не предлагать") { suggestions.reject(item) }
                    }
                }
            }
            if app.undoRule != nil {
                Button("Отменить последнее правило") { app.undoRule?(); app.undoRule = nil }
            }
            Button("Очистить предложения") { app.observer.stop(); suggestions.clear() }
        }
    }
}

extension AppState {
    func hasRule(_ source: String, bundle: String) -> Bool {
        let local = appRules[AppContextResolver.normalizeBundleID(bundle)]?.replacements ?? ""
        return (smartDictionaryEntries + SmartDictionary.migrateFromLegacyText(local)).contains {
            $0.triggers.contains { $0.caseInsensitiveCompare(source) == .orderedSame }
        }
    }
    func accept(_ item: CorrectionSuggestions.Suggestion, local: Bool) {
        guard !hasRule(item.source, bundle: item.bundle) else { return }
        if addScopedCorrection(source: item.source, target: item.target, bundle: local ? item.bundle : nil) {
            suggestions.accept(item)
        }
    }
    func addScopedCorrection(source: String, target: String, bundle: String?) -> Bool {
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !target.isEmpty else { return false }
        if let bundle {
            let key = AppContextResolver.normalizeBundleID(bundle)
            guard !key.isEmpty, !source.contains("->"), !source.contains("="), !source.contains("\n"), !target.contains("\n") else { return false }
            let previous = appRules[key]?.replacements
            let new = [previous, "\(source) -> \(target)"].compactMap { $0 }.joined(separator: "\n")
            appRules[key, default: .init()].replacements = new
            undoRule = { [weak self] in
                guard self?.appRules[key]?.replacements == new else { return }
                self?.appRules[key]?.replacements = previous
            }
        } else {
            let old = smartDictionaryEntries
            guard addQuickCorrection(source: source, target: target) else { return false }
            let updated = smartDictionaryEntries
            undoRule = { [weak self] in
                guard self?.smartDictionaryEntries == updated else { return }
                self?.smartDictionaryEntries = old
            }
        }
        return true
    }
}
