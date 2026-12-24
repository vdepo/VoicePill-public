import AppKit
import SwiftUI

enum DictionaryScopeFilter: String, CaseIterable, Identifiable {
    case all = "Все"
    case universal = "Общие"
    case ide = "IDE"
    case messenger = "Мессенджеры"

    var id: String { rawValue }

    func matches(_ scope: DictionaryProfileScope) -> Bool {
        switch self {
        case .all: return true
        case .universal: return scope == .all
        case .ide: return scope == .ide
        case .messenger: return scope == .messenger
        }
    }
}

enum RuleKind: String, CaseIterable {
    case all = "Все типы", replacement = "Замены", snippet = "Сниппеты", template = "Шаблоны"
    func includes(_ entry: SmartDictionaryEntry) -> Bool {
        switch self {
        case .all: true
        case .replacement: entry.mode == .replacement
        case .snippet: entry.mode == .snippet && !entry.isTemplate
        case .template: entry.isTemplate
        }
    }
}

enum DictionaryDemo {
    static func conflicts(in entries: [SmartDictionaryEntry]) -> Set<UUID> {
        var seen: [String: [SmartDictionaryEntry]] = [:]
        var conflicts = Set<UUID>()
        for entry in entries where entry.isEnabled {
            for trigger in Set(entry.triggers.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })) {
                for other in seen[trigger] ?? [] where entry.scope == .all || other.scope == .all || entry.scope == other.scope {
                    conflicts.formUnion([entry.id, other.id])
                }
                seen[trigger, default: []].append(entry)
            }
        }
        return conflicts
    }

    static func evaluate(_ phrase: String, entries: [SmartDictionaryEntry], profile: AppContextProfile) -> String {
        guard !phrase.isEmpty else { return "" }
        let rules = entries.map { entry in
            var rule = entry
            if entry.isTemplate {
                rule.replacement = (try? SnippetTemplate(entry.replacement).render(
                    date: Date(timeIntervalSince1970: 1_800_000_000),
                    clipboard: "Пример буфера", selection: "Пример выделения"
                ).text) ?? "Некорректный шаблон"
            }
            return rule
        }
        let snippets = SmartDictionary.extractSnippets(in: phrase, entries: rules, profile: profile)
        let text = SmartDictionary.applyReplacements(
            to: snippets.text, entries: rules, profile: profile, includeBuiltIn: false
        )
        return SmartDictionary.restoreSnippets(in: text, placeholders: snippets.placeholders)
    }

    static func highlighted(_ result: String, original: String) -> AttributedString {
        guard original != result else { return AttributedString(result) }
        let words = result.split(separator: " ", omittingEmptySubsequences: false)
        let before = original.split(separator: " ", omittingEmptySubsequences: false)
        var added = Set<Int>()
        if words.count <= 600 {
            for case let .insert(index, _, _) in words.difference(from: before).insertions { added.insert(index) }
        }
        var output = AttributedString()
        for (index, word) in words.enumerated() {
            if index != 0 { output += AttributedString(" ") }
            var part = AttributedString(String(word))
            if words.count > 600 || added.contains(index) { part.inlinePresentationIntent = .stronglyEmphasized }
            output += part
        }
        return output
    }
}

@MainActor
final class DictionaryEntryFormModel: ObservableObject, Identifiable {
    let id: UUID
    let existingEntry: SmartDictionaryEntry?

    @Published var triggersText: String
    @Published var replacementText: String
    @Published var mode: DictionaryEntryMode
    @Published var scope: DictionaryProfileScope
    @Published var boostAcoustically: Bool
    @Published var isEnabled: Bool
    @Published var isTemplate: Bool

    init(entry: SmartDictionaryEntry? = nil) {
        self.existingEntry = entry
        self.id = entry?.id ?? UUID()
        self.triggersText = entry?.triggersDisplay ?? ""
        self.replacementText = entry?.replacement ?? ""
        self.mode = entry?.mode ?? .replacement
        self.scope = entry?.scope ?? .all
        self.boostAcoustically = entry?.boostAcoustically ?? true
        self.isEnabled = entry?.isEnabled ?? true
        self.isTemplate = entry?.isTemplate ?? false
    }

    var template: Result<SnippetTemplate, Error>? {
        guard mode == .snippet, isTemplate else { return nil }
        return Result { try SnippetTemplate(replacementText) }
    }

    var canSave: Bool {
        if case .failure? = template { return false }
        return !SmartDictionary.parseTriggers(triggersText).isEmpty
            && !replacementText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func buildEntry() -> SmartDictionaryEntry {
        SmartDictionaryEntry(
            id: id,
            triggers: SmartDictionary.parseTriggers(triggersText),
            replacement: mode == .snippet && isTemplate
                ? replacementText
                : replacementText.trimmingCharacters(in: .whitespacesAndNewlines),
            mode: mode,
            scope: scope,
            isEnabled: isEnabled,
            boostAcoustically: boostAcoustically,
            isTemplate: isTemplate
        )
    }
}

@MainActor
final class DictionaryEditorModel: ObservableObject {
    @Published var searchText: String = ""
    @Published var selectedID: UUID?
    @Published var pendingDeletion: UUID?
    @Published var kind = RuleKind.all
    @Published var testPhrase = ""
    @Published var testProfile = AppContextProfile.general
    @Published var scopeFilter: DictionaryScopeFilter = .all
    @Published var quickTriggersText: String = ""
    @Published var quickReplacementText: String = ""
    @Published var activeForm: DictionaryEntryFormModel?
    @Published var presetStatusMessage: String?

    private var cachedSourceEntries: [SmartDictionaryEntry] = []
    private var cachedSearchText: String = ""
    private var cachedKind: RuleKind = .all
    private var cachedScopeFilter: DictionaryScopeFilter = .all
    private var cachedFilteredEntries: [SmartDictionaryEntry] = []
    private var hasFilterCache = false

    private var cachedConflictEntries: [SmartDictionaryEntry] = []
    private var cachedConflicts: Set<UUID> = []
    private var hasConflictCache = false

    func filteredEntries(in source: [SmartDictionaryEntry]) -> [SmartDictionaryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
        if hasFilterCache,
           cachedSearchText == query,
           cachedKind == kind,
           cachedScopeFilter == scopeFilter,
           cachedSourceEntries == source {
            return cachedFilteredEntries
        }
        let result = source.filter { entry in
            guard kind.includes(entry), scopeFilter.matches(entry.scope) else { return false }
            guard !query.isEmpty else { return true }
            if entry.replacement.localizedLowercase.contains(query) { return true }
            return entry.triggers.contains { $0.localizedLowercase.contains(query) }
        }
        cachedSourceEntries = source
        cachedSearchText = query
        cachedKind = kind
        cachedScopeFilter = scopeFilter
        cachedFilteredEntries = result
        hasFilterCache = true
        return result
    }

    func conflicts(in source: [SmartDictionaryEntry]) -> Set<UUID> {
        if hasConflictCache, cachedConflictEntries == source {
            return cachedConflicts
        }
        let result = DictionaryDemo.conflicts(in: source)
        cachedConflictEntries = source
        cachedConflicts = result
        hasConflictCache = true
        return result
    }

    var canQuickAdd: Bool {
        !SmartDictionary.parseTriggers(quickTriggersText).isEmpty
            && !quickReplacementText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func commitQuickAdd(to appState: AppState) {
        guard canQuickAdd else { return }
        if appState.addQuickCorrection(source: quickTriggersText, target: quickReplacementText) {
            quickTriggersText = ""
            quickReplacementText = ""
        }
    }

    func beginAdd() {
        activeForm = DictionaryEntryFormModel(entry: nil)
    }

    func beginEdit(_ entry: SmartDictionaryEntry) {
        activeForm = DictionaryEntryFormModel(entry: entry)
    }

    func closeForm() {
        activeForm = nil
    }
}

struct DictionaryEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var appState: AppState
    @ObservedObject var model: DictionaryEditorModel

    init(appState: AppState) {
        self.appState = appState
        self.model = appState.dictionaryEditorModel
    }

    var body: some View {
        let entries = model.filteredEntries(in: appState.smartDictionaryEntries)
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Умный словарь")
                        .font(.headline)
                    Text("Правил: \(appState.smartDictionaryEntries.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                SettingsFindField(placeholder: "Поиск по фразе или замене", text: $model.searchText)
                    .frame(maxWidth: 280)
                Button("Готово") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            Form {
                Section {
                    HStack(spacing: 8) {
                        TextField("Что сказал (напр. апп стор)", text: $model.quickTriggersText, prompt: Text("Что сказал: апп стор"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                model.commitQuickAdd(to: appState)
                            }

                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)

                        TextField("На что заменить (напр. App Store)", text: $model.quickReplacementText, prompt: Text("Замена: App Store"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                model.commitQuickAdd(to: appState)
                            }

                        Button("Добавить") {
                            model.commitQuickAdd(to: appState)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canQuickAdd)
                    }
                } header: {
                    Text("Быстрое правило замены")
                } footer: {
                    Text("Можно указать несколько триггеров через запятую.")
                }

                Section("Правила словаря") {
                    Picker("Профиль", selection: $model.scopeFilter) {
                        ForEach(DictionaryScopeFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)

                    LabeledContent("Наборы") {
                        HStack(spacing: 8) {
                            ForEach(DictionaryPresetKind.allCases) { kind in
                                Button(kind.title, systemImage: "plus") {
                                    let merged = DictionaryPresets.merge(
                                        existing: appState.smartDictionaryEntries,
                                        preset: kind
                                    )
                                    appState.smartDictionaryEntries = merged.entries
                                    model.presetStatusMessage = merged.addedCount > 0
                                        ? "Добавлено \(merged.addedCount) (\(kind.title))"
                                        : "Все термины «\(kind.title)» уже есть"
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    if let status = model.presetStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Тип", selection: $model.kind) {
                        ForEach(RuleKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if entries.isEmpty {
                        let empty = appState.smartDictionaryEntries.isEmpty
                        ContentUnavailableView(
                            empty ? "Словарь пока пуст" : "Нет подходящих правил",
                            systemImage: empty ? "text.book.closed" : "magnifyingglass",
                            description: Text(empty
                                ? "Введите фразу и замену или добавьте готовый набор."
                                : "Измените запрос, профиль или тип правила.")
                        )
                    } else {
                        rulesTable(entries)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            demo.padding(.horizontal, 20).padding(.vertical, 10)
            Divider()

            HStack(spacing: 8) {
                Button("Новое правило…", systemImage: "plus") {
                    model.beginAdd()
                }
                Spacer()
                Button("Импорт JSON…") {
                    appState.importSmartDictionaryWithPanel()
                }
                Button("Экспорт JSON…") {
                    appState.exportSmartDictionaryWithPanel()
                }
                .disabled(appState.smartDictionaryEntries.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 470, idealHeight: 640)
        .onDisappear {
            model.testPhrase = ""
            model.pendingDeletion = nil
            model.closeForm()
        }
        .onChange(of: entries.map(\.id), initial: true) { _, ids in
            if let id = model.selectedID, !ids.contains(id) { model.selectedID = nil }
        }
        .confirmationDialog("Удалить правило?", isPresented: Binding(
            get: { model.pendingDeletion != nil },
            set: { if !$0 { model.pendingDeletion = nil } }
        ), presenting: model.pendingDeletion) { id in
            Button("Удалить правило", role: .destructive) {
                guard entries.contains(where: { $0.id == id }) else { return }
                appState.deleteSmartDictionaryEntry(id: id)
            }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(item: $model.activeForm) { form in
            DictionaryEntryFormSheet(form: form) { saved in
                if form.existingEntry == nil {
                    appState.addSmartDictionaryEntry(saved)
                } else {
                    appState.updateSmartDictionaryEntry(saved)
                }
                if saved.isTemplate {
                    appState.authorizeTemplate(saved)
                }
                model.closeForm()
            } onCancel: {
                model.closeForm()
            }
            .preferredColorScheme(appState.appTheme.colorScheme)
            .tint(appState.controlTint)
        }
    }

    private func rulesTable(_ entries: [SmartDictionaryEntry]) -> some View {
        let conflicts = model.conflicts(in: appState.smartDictionaryEntries)
        return Table(entries, selection: $model.selectedID) {
            TableColumn("Как произносишь") { entry in
                HStack {
                    Toggle("Включено", isOn: Binding(
                        get: { entry.isEnabled },
                        set: { enabled in
                            var copy = entry
                            copy.isEnabled = enabled
                            appState.updateSmartDictionaryEntry(copy)
                        }
                    )).labelsHidden().toggleStyle(.checkbox)
                    Text(entry.triggersDisplay).lineLimit(1)
                    if conflicts.contains(entry.id) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange).help("Триггер совпадает с другим активным правилом")
                            .accessibilityLabel("Совпадение триггеров")
                    }
                }
            }
            TableColumn("Что вставляется") { entry in
                Text(entry.replacement.replacingOccurrences(of: "\n", with: " ↵ ")).lineLimit(1)
            }
            TableColumn("Где действует") { entry in
                Text(entry.scope.title).font(.callout)
            }.width(110)
            TableColumn("Действия") { entry in
                HStack {
                    Button("Изменить", systemImage: "pencil") { model.beginEdit(entry) }.help("Изменить (Return)")
                    Button("Удалить", systemImage: "trash", role: .destructive) {
                        model.pendingDeletion = entry.id
                    }.help("Удалить (⌫)")
                }.labelStyle(.iconOnly).buttonStyle(.borderless)
            }.width(72)
        }
        .frame(minHeight: 170)
        .onCopyCommand {
            guard let entry = entries.first(where: { $0.id == model.selectedID }) else { return [] }
            return [NSItemProvider(object: entry.replacement as NSString)]
        }
        .onDeleteCommand {
            guard !(NSApp.keyWindow?.firstResponder is NSText),
                  let id = model.selectedID, entries.contains(where: { $0.id == id }) else { return }
            model.pendingDeletion = id
        }
        .onKeyPress(.return) {
            guard let entry = entries.first(where: { $0.id == model.selectedID }) else { return .ignored }
            model.beginEdit(entry)
            return .handled
        }
    }

    private var demo: some View {
        let phrase = String(model.testPhrase.prefix(256))
        let output = DictionaryDemo.evaluate(phrase, entries: appState.smartDictionaryEntries, profile: model.testProfile)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Проверить правила на примере…", text: $model.testPhrase)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: model.testPhrase) { _, value in
                        if value.count > 256 { model.testPhrase = String(value.prefix(256)) }
                    }
                Picker("Пример", selection: $model.testProfile) {
                    Text("Общий").tag(AppContextProfile.general)
                    Text("Код").tag(AppContextProfile.ide)
                    Text("Чат").tag(AppContextProfile.messenger)
                }.frame(width: 160)
            }
            if phrase.isEmpty {
                Text("Только свои правила. Буфер и выделение заменены примерами.")
                    .foregroundStyle(.secondary).font(.caption)
            } else {
                ScrollView { Text(DictionaryDemo.highlighted(output, original: phrase))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 52)
            }
        }
    }
}

private struct DictionaryEntryFormSheet: View {
    @ObservedObject var form: DictionaryEntryFormModel
    let onSave: (SmartDictionaryEntry) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(form.existingEntry == nil ? "Новая запись словаря" : "Редактирование записи") {
                    TextField("Триггеры (через запятую)", text: $form.triggersText)

                    Picker("Режим", selection: $form.mode) {
                        ForEach(DictionaryEntryMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Профиль", selection: $form.scope) {
                        ForEach(DictionaryProfileScope.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }

                    if form.mode == .snippet {
                        Toggle("Шаблон", isOn: $form.isTemplate)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Текст сниппета")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            TextEditor(text: $form.replacementText)
                                .font(.system(.body, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .frame(height: 96)
                        }
                        if let template = form.template {
                            templateDetails(template)
                        }
                    } else {
                        TextField("Целевое слово / фраза", text: $form.replacementText)
                    }

                    if form.mode == .replacement {
                        Toggle("Усиливать акустически (Vocabulary Boosting, латиница)", isOn: $form.boostAcoustically)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Отмена") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Сохранить") {
                    onSave(form.buildEntry())
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!form.canSave)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 460, height: editorHeight)
    }

    private var editorHeight: CGFloat {
        guard form.mode == .snippet else { return 310 }
        return form.isTemplate ? 500 : 400
    }

    @ViewBuilder
    private func templateDetails(_ result: Result<SnippetTemplate, Error>) -> some View {
        Text("Дата {date}, время {time}, буфер обмена {clipboard}, выделение {selection}, позиция курсора {cursor}. Для обычных скобок используйте {{ и }}.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        switch result {
        case .failure(let error):
            Text(error.localizedDescription)
                .font(.caption)
                .foregroundStyle(.red)
        case .success(let template):
            if template.needsClipboard || template.needsSelection {
                let sources = [
                    template.needsClipboard ? "буфера обмена" : nil,
                    template.needsSelection ? "выделения" : nil,
                ].compactMap { $0 }.joined(separator: " и ")
                Text("Сохранение разрешит этому шаблону читать текст из \(sources) при вставке.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let example = try? template.render(
                date: Date(timeIntervalSince1970: 1_767_268_800),
                clipboard: "Текст из буфера",
                selection: "Выделенный фрагмент"
            ), !example.text.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Пример с вымышленными данными")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(verbatim: example.text)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(4)
                }
            }
        }
    }
}
