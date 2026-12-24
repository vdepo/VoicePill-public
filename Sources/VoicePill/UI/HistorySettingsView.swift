import AppKit
import Charts
import SwiftUI

enum HistoryPeriod: Int, CaseIterable {
    case all = 0
    case today = 1
    case week = 7
    case month = 30

    var title: String {
        switch self {
        case .all: "За всё время"
        case .today: "Сегодня"
        case .week: "Последние 7 дней"
        case .month: "Последние 30 дней"
        }
    }
}

@MainActor
final class HistoryFilterModel: ObservableObject {
    @Published var selectedID: UUID? {
        didSet { if oldValue != selectedID { fragment = nil } }
    }
    @Published var fragment: String?
    @Published var searchText = ""
    @Published var period: HistoryPeriod = .all
    @Published var source: DictationSource?
    @Published var bundle: String?
    @Published var favoritesOnly = false
    @Published var isConfirmingClear = false
    @Published var pendingDeletion: UUID?

    private var cachedItems: [DictationHistoryItem] = []
    private var cachedQuery: String = ""
    private var cachedPeriod: HistoryPeriod = .all
    private var cachedSource: DictationSource?
    private var cachedBundle: String?
    private var cachedFavoritesOnly = false
    private var cachedDay: Date?
    private var cachedResult: [DictationHistoryItem] = []
    private var cachedGroups: [Date: [DictationHistoryItem]] = [:]
    private var hasCache = false

    func matchingItems(
        _ items: [DictationHistoryItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [DictationHistoryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let day = period == .all ? nil : calendar.startOfDay(for: now)
        if hasCache,
           cachedPeriod == .all && period == .all,
           cachedQuery == query,
           cachedSource == source,
           cachedBundle == bundle,
           cachedFavoritesOnly == favoritesOnly,
           cachedItems == items {
            return cachedResult
        }
        let firstDay = day.flatMap { calendar.date(byAdding: .day, value: 1 - period.rawValue, to: $0) }
        var favorites: [DictationHistoryItem] = []
        var others: [DictationHistoryItem] = []

        for item in items {
            if let firstDay, item.timestamp < firstDay || item.timestamp > now { continue }
            if let source, item.source != source { continue }
            if let bundle, item.bundle != bundle { continue }
            if favoritesOnly, item.favorite != true { continue }
            if !query.isEmpty,
               !item.text.localizedCaseInsensitiveContains(query),
               !item.modelName.localizedCaseInsensitiveContains(query),
               item.raw?.localizedCaseInsensitiveContains(query) != true { continue }

            if item.favorite == true {
                favorites.append(item)
            } else {
                others.append(item)
            }
        }
        let result = favorites + others
        cachedItems = items
        cachedQuery = query
        cachedPeriod = period
        cachedSource = source
        cachedBundle = bundle
        cachedFavoritesOnly = favoritesOnly
        cachedDay = day
        cachedResult = result
        cachedGroups = Dictionary(grouping: result) { calendar.startOfDay(for: $0.timestamp) }
        hasCache = true
        return result
    }

    func dayGroups(for items: [DictationHistoryItem], calendar: Calendar = .current) -> [Date: [DictationHistoryItem]] {
        if hasCache, cachedPeriod == .all, cachedResult == items {
            return cachedGroups
        }
        return Dictionary(grouping: items) { calendar.startOfDay(for: $0.timestamp) }
    }
}

struct HistoryDay: Identifiable {
    let date: Date
    let count: Int

    var id: Date { date }
}

struct HistoryStatistics {
    let days: [HistoryDay]
    private let words: Int
    private let recordingMinutes: Double

    @MainActor
    init(items: [DictationHistoryItem], calendar: Calendar = .current) {
        var counts: [Date: Int] = [:]
        var spokenWords = 0
        var recordingSeconds = 0.0

        for item in items {
            counts[calendar.startOfDay(for: item.timestamp), default: 0] += 1
            guard item.source == .microphone, let duration = item.duration,
                  duration.isFinite, duration > 0 else { continue }
            spokenWords += DictationHistoryStore.wordCount(in: item.text)
            recordingSeconds += duration
        }

        days = counts.keys.sorted().map { HistoryDay(date: $0, count: counts[$0, default: 0]) }
        words = spokenWords
        recordingMinutes = recordingSeconds / 60
    }

    var wordsPerMinute: Double? {
        guard recordingMinutes > 0 else { return nil }
        return Double(words) / recordingMinutes
    }

    func estimatedMinutesSaved(typingWordsPerMinute: Int) -> Double? {
        guard typingWordsPerMinute > 0, recordingMinutes > 0 else { return nil }
        return max(0, Double(words) / Double(typingWordsPerMinute) - recordingMinutes)
    }
}

@MainActor
final class HistoryCopyFeedbackModel: ObservableObject {
    @Published private(set) var copiedItemID: UUID?
    private var resetTask: Task<Void, Never>?

    func copy(_ item: DictationHistoryItem) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(item.text, forType: .string) else { return }
        copiedItemID = item.id

        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            if self?.copiedItemID == item.id {
                self?.copiedItemID = nil
            }
        }
    }
}

struct HistorySettingsView: View {
    let appState: AppState
    @ObservedObject var historyStore: DictationHistoryStore
    @ObservedObject var copyFeedback: HistoryCopyFeedbackModel
    @ObservedObject var filterModel: HistoryFilterModel
    @AppStorage("voicepill.history.typingWordsPerMinute") private var typingWordsPerMinute = 0

    private struct Application: Identifiable {
        let id: String
        let name: String
    }

    private static let sources: [DictationSource] = [.microphone, .file, .test, .repeatPaste]

    private var applications: [Application] {
        let bundles = Set(historyStore.items.compactMap(\.bundle))
        return bundles.map { Application(id: $0, name: Self.applicationName(bundle: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let items = filterModel.matchingItems(historyStore.items)
        let applications = self.applications
        let appNames = Dictionary(uniqueKeysWithValues: applications.map { ($0.id, $0.name) })

        let groups = filterModel.dayGroups(for: items)
        let selected = items.first { $0.id == filterModel.selectedID }
        GeometryReader { proxy in
            let wide = proxy.size.width >= 635
            HStack(spacing: 0) {
                if wide || selected == nil {
                    List(selection: $filterModel.selectedID) {
                        if let message = historyStore.storageWarning { Label(message, systemImage: "exclamationmark.triangle") }
                        if !historyStore.items.isEmpty {
                            filterSection(applications: applications).id(SettingsTarget.history)
                        }
                        if items.isEmpty {
                            ContentUnavailableView(
                                historyStore.items.isEmpty ? "Пока нет диктовок" : "Ничего не найдено",
                                systemImage: historyStore.items.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass",
                                description: Text(historyStore.items.isEmpty
                                    ? "Здесь появятся сохранённые диктовки."
                                    : "Измените запрос или фильтры.")
                            )
                        }
                        ForEach(groups.keys.sorted(by: >), id: \.self) { date in
                            Section(date.formatted(date: .abbreviated, time: .omitted)) {
                                ForEach(groups[date] ?? []) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(item.timestamp, style: .time)
                                            if item.favorite == true {
                                                Image(systemName: "star.fill").accessibilityLabel("В избранном")
                                            }
                                        }.font(.caption)
                                        Text(item.text).lineLimit(2)
                                    }
                                    .tag(item.id)
                                }
                            }
                        }
                        statisticsSection(items: items)
                        retentionSection
                    }
                    .listStyle(.inset)
                    .frame(maxWidth: wide ? 315 : .infinity)
                }
                if wide { Divider() }
                if let selected {
                    Form {
                        if !wide {
                            Button("К списку", systemImage: "chevron.left") { filterModel.selectedID = nil }
                                .keyboardShortcut(.cancelAction)
                        }
                        historyRow(for: selected, applicationName: selected.bundle.flatMap { appNames[$0] })
                    }
                    .formStyle(.grouped)
                    .id(selected.id)
                } else if wide {
                    ContentUnavailableView("Выберите запись", systemImage: "text.alignleft")
                }
            }
            .onCopyCommand {
                guard let selected else { return [] }
                if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                    let range = editor.selectedRange()
                    guard !editor.isEditable, range.length > 0 else { return [] }
                    let fragment = (editor.string as NSString).substring(with: range)
                    return [NSItemProvider(object: fragment as NSString)]
                }
                return [NSItemProvider(object: selected.text as NSString)]
            }
            .onDeleteCommand {
                guard !(NSApp.keyWindow?.firstResponder is NSText), let selected else { return }
                filterModel.pendingDeletion = selected.id
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                SettingsFindField(placeholder: "Поиск по истории", text: $filterModel.searchText)
                Text("\(items.count) / \(historyStore.items.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Найдено \(items.count) из \(historyStore.items.count)")
            }
            .padding(10)
        }
        .confirmationDialog("Удалить запись?", isPresented: Binding(
            get: { filterModel.pendingDeletion != nil },
            set: { if !$0 { filterModel.pendingDeletion = nil } }
        ), presenting: filterModel.pendingDeletion) { id in
            Button("Удалить запись", role: .destructive) {
                guard id == filterModel.selectedID, items.contains(where: { $0.id == id }) else { return }
                historyStore.remove(id: id)
            }
            Button("Отмена", role: .cancel) {}
        }
        .onDisappear {
            filterModel.fragment = nil
            filterModel.pendingDeletion = nil
        }
        .onChange(of: items.map(\.id), initial: true) { _, ids in
            if let id = filterModel.selectedID, !ids.contains(id) { filterModel.selectedID = nil }
        }
        .onChange(of: applications.map(\.id)) { _, bundles in
            if let bundle = filterModel.bundle, !bundles.contains(bundle) { filterModel.bundle = nil }
        }
    }

    private func filterSection(applications: [Application]) -> some View {
        Section {
            Picker("Период", selection: $filterModel.period) {
                ForEach(HistoryPeriod.allCases, id: \.self) { period in
                    Text(period.title).tag(period)
                }
            }
            Picker("Источник", selection: $filterModel.source) {
                Text("Все источники").tag(nil as DictationSource?)
                ForEach(Self.sources, id: \.self) { source in
                    Text(Self.sourceName(source)).tag(source)
                }
            }
            if !applications.isEmpty {
                Picker("Приложение", selection: $filterModel.bundle) {
                    Text("Все приложения").tag(nil as String?)
                    ForEach(applications) { application in
                        Text(application.name).tag(application.id)
                    }
                }
            }
            Toggle("Только избранное", isOn: $filterModel.favoritesOnly)
        }
    }

    private func statisticsSection(items: [DictationHistoryItem]) -> some View {
        let stats = HistoryStatistics(items: items)
        return Section {
            DisclosureGroup {
                LabeledContent("Всего записей", value: historyStore.stats.totalDictations.formatted())
                LabeledContent("Всего слов", value: historyStore.stats.totalWords.formatted())

                if !stats.days.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Найденные записи по дням")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Chart(stats.days) { day in
                            BarMark(
                                x: .value("Дата", day.date, unit: .day),
                                y: .value("Записи", day.count)
                            )
                            .accessibilityLabel(Text(day.date, style: .date))
                            .accessibilityValue(Text("Записей: \(day.count)"))
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 4))
                        }
                        .frame(height: 130)
                    }
                }

                if let pace = stats.wordsPerMinute {
                    LabeledContent(
                        "Темп речи",
                        value: "\(pace.formatted(.number.precision(.fractionLength(0)))) сл/мин"
                    )
                }
                Stepper(value: $typingWordsPerMinute, in: 0...500, step: 5) {
                    LabeledContent(
                        "Скорость ручной печати",
                        value: typingWordsPerMinute == 0 ? "Не указана" : "\(typingWordsPerMinute) сл/мин"
                    )
                }

                if let savings = stats.estimatedMinutesSaved(typingWordsPerMinute: typingWordsPerMinute) {
                    LabeledContent(
                        "Оценка экономии времени",
                        value: "\(savings.formatted(.number.precision(.fractionLength(1)))) мин"
                    )
                }
            } label: {
                Text("Статистика").padding(.leading, 12)
            }
        }
    }

    private var retentionSection: some View {
        let options = Set([0, 7, 30, 90, historyStore.retentionDays]).sorted()
        let hasFavorites = historyStore.items.contains { $0.favorite == true }
        return Section {
            DisclosureGroup {
                Toggle("Сохранять исходный текст", isOn: $historyStore.saveRaw)
                Picker("Срок хранения", selection: $historyStore.retentionDays) {
                    ForEach(options, id: \.self) { days in
                        Text(days == 0 ? "Последние 30 записей" : "\(days) дн.").tag(days)
                    }
                }
                Toggle("Хранить избранное без срока", isOn: $historyStore.protectFavorites)

                Button("Очистить историю…", role: .destructive) {
                    filterModel.isConfirmingClear = true
                }
                .disabled(historyStore.items.isEmpty && historyStore.stats.totalDictations == 0)
                .confirmationDialog("Очистить историю?", isPresented: $filterModel.isConfirmingClear) {
                    Button("Очистить и сохранить счётчики", role: .destructive) {
                        historyStore.clear()
                    }
                    Button("Очистить и сбросить счётчики", role: .destructive) {
                        historyStore.clear(resetStats: true)
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text(hasFavorites
                        ? "Будут удалены все записи, включая избранные. Можно сохранить общие счётчики."
                        : "Будут удалены все записи. Можно сохранить общие счётчики.")
                }
            } label: {
                Text("Хранение истории").padding(.leading, 12)
            }
        }
    }

    private func historyRow(for item: DictationHistoryItem, applicationName: String?) -> some View {
        let isCopied = copyFeedback.copiedItemID == item.id
        let isFavorite = item.favorite == true
        let words = DictationHistoryStore.wordCount(in: item.text)
        let metadata = [
            item.modelName,
            item.source.map(Self.sourceName),
            applicationName,
            item.duration.flatMap(Self.formattedDuration),
            item.status,
            "\(words) сл."
        ].compactMap { $0 }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(Self.formattedTimestamp(item.timestamp))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()

                Button(
                    isFavorite ? "Убрать из избранного" : "Добавить в избранное",
                    systemImage: isFavorite ? "star.fill" : "star"
                ) {
                    historyStore.toggleFavorite(id: item.id)
                }
                .help(isFavorite ? "Убрать из избранного" : "Добавить в избранное")

                Button("Добавить исправление…", systemImage: "text.badge.plus") {
                    if let fragment = filterModel.fragment, !fragment.isEmpty {
                        appState.quickLearnModel.prefill(from: fragment, bundle: item.bundle)
                        appState.quickLearnModel.sourceText = fragment
                        appState.activeSettingsSheet = .quickLearn
                    } else { appState.learnFromHistory(item) }
                }
                .help(filterModel.fragment == nil ? "Добавить исправление" : "Исправить выделенный фрагмент")

                Button(
                    isCopied ? "Скопировано" : "Скопировать",
                    systemImage: isCopied ? "checkmark" : "doc.on.doc"
                ) {
                    copyFeedback.copy(item)
                }
                .help(isCopied ? "Скопировано" : "Скопировать")

                Button("Удалить запись", systemImage: "trash", role: .destructive) {
                    filterModel.pendingDeletion = item.id
                }
                .help("Удалить запись (⌫)")
            }
            .font(.caption)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            Text(metadata)
                .font(.caption)
                .foregroundStyle(.secondary)

            if item.raw != nil {
                Text("После обработки")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            SelectableTranscript(item: item, model: filterModel)
                .frame(minHeight: 180)
            Text("Выдели фрагмент и нажми «Добавить исправление».")
                .font(.caption).foregroundStyle(.secondary)

            if let raw = item.raw {
                DisclosureGroup("Распознано") {
                    transcript(raw)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func transcript(_ text: String) -> some View {
        Text(text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @MainActor private static var applicationNameCache: [String: String] = [:]

    private static func applicationName(bundle: String) -> String {
        if let cached = applicationNameCache[bundle] {
            return cached
        }
        let resolved: String
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName {
            resolved = name
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            let name = FileManager.default.displayName(atPath: url.path)
            resolved = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        } else {
            return bundle
        }
        applicationNameCache[bundle] = resolved
        return resolved
    }

    private static func sourceName(_ source: DictationSource) -> String {
        switch source {
        case .microphone: "Микрофон"
        case .file: "Аудиофайл"
        case .test: "Проверка микрофона"
        case .repeatPaste: "Повторная вставка"
        }
    }

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static func formattedDuration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        return durationFormatter.string(from: seconds)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()

    private static func formattedTimestamp(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Сегодня, \(timeFormatter.string(from: date))"
        }
        if calendar.isDateInYesterday(date) {
            return "Вчера, \(timeFormatter.string(from: date))"
        }
        return dateTimeFormatter.string(from: date)
    }
}

/// Read the selection from our own non-editable view, never via AX or the clipboard.
private struct SelectableTranscript: NSViewRepresentable {
    let item: DictationHistoryItem
    let model: HistoryFilterModel

    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var model: HistoryFilterModel?
        let id: UUID
        init(_ model: HistoryFilterModel, id: UUID) { self.model = model; self.id = id }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, model?.selectedID == id else { return }
            let range = view.selectedRange()
            model?.fragment = range.length > 0 ? (view.string as NSString).substring(with: range) : nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model, id: item.id) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .labelColor
        view.string = item.text
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}
