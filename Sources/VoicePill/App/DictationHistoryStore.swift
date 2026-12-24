import Foundation

struct DictationHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let timestamp: Date
    let modelName: String
    var source: DictationSource?
    var bundle: String?
    var duration: Double?
    var status: String?
    var favorite: Bool?
    var raw: String?

    init(
        id: UUID = UUID(),
        text: String,
        timestamp: Date = Date(),
        modelName: String
    ) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
        self.modelName = modelName
    }
}

struct DictationStats: Codable, Equatable {
    var totalDictations: Int = 0
    var totalWords: Int = 0
    var totalCharacters: Int = 0

    var averageWordsPerDictation: Int {
        guard totalDictations > 0, totalWords > 0 else { return 0 }
        let (whole, remainder) = totalWords.quotientAndRemainder(dividingBy: totalDictations)
        return whole + (remainder >= totalDictations - remainder ? 1 : 0)
    }

    // A readable but damaged snapshot can contain counters at Int.max.
    mutating func record(words: Int, characters: Int) {
        func adding(_ value: Int, _ delta: Int) -> Int {
            let base = max(0, value)
            return base + min(max(0, delta), Int.max - base)
        }
        totalDictations = adding(totalDictations, 1)
        totalWords = adding(totalWords, words)
        totalCharacters = adding(totalCharacters, characters)
    }
}

@MainActor
final class DictationHistoryStore: ObservableObject {
    static let storageKey = "voicepill.dictationHistory.v1"
    static let statsStorageKey = "voicepill.dictationStats.v1"
    static let maxItems = 30

    struct TodaySummary: Equatable {
        let dayStart: Date
        let dictationsCount: Int
        let wordsCount: Int
        let microphoneDictationsCount: Int
        let microphoneWordsCount: Int
    }

    @Published private(set) var items: [DictationHistoryItem] = [] {
        didSet { cachedTodaySummary = nil }
    }
    @Published private(set) var stats = DictationStats()

    private let defaults: UserDefaults
    private var repository: HistoryRepository?
    private var pendingRepositoryURL: URL?
    private var isOpeningRepository = false
    private var mutatedBeforeOpen = false
    private var removedIDsDuringOpen: Set<UUID> = []
    private var clearedDuringOpen = false
    private var resetStatsDuringOpen = false
    private var favoriteOverridesDuringOpen: [UUID: Bool] = [:]
    private var cachedTodaySummary: TodaySummary?
    @Published var storageWarning: String?
    @Published var saveRaw: Bool { didSet { defaults.set(saveRaw, forKey: "history.raw") } }
    @Published var retentionDays: Int { didSet { defaults.set(retentionDays, forKey: "history.days"); prune(); persist() } }
    @Published var protectFavorites: Bool { didSet { defaults.set(protectFavorites, forKey: "history.protect"); prune(); persist() } }


    init(defaults: UserDefaults = .standard, file: URL? = nil, deferOpen: Bool = false) {
        self.defaults = defaults
        saveRaw = defaults.bool(forKey: "history.raw")
        retentionDays = defaults.integer(forKey: "history.days")
        protectFavorites = defaults.object(forKey: "history.protect") as? Bool ?? true
        load()
        loadStats()
        let url = file ?? (defaults === UserDefaults.standard ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("VoicePill/History-v2.json") : nil)
        if let url {
            if deferOpen {
                pendingRepositoryURL = url
            } else {
                let repo = HistoryRepository(file: url)
                do {
                    let snapshot = try repo.open(legacy: .init(items: items, stats: stats))
                    items = snapshot.items
                    stats = snapshot.stats
                    repository = repo
                } catch {
                    storageWarning = "Не удалось открыть историю. Используется прежнее хранилище."
                }
            }
        }
        // Apply the same retention policy after migration or a defaults fallback.
        let countBeforePruning = items.count
        prune()
        if items.count != countBeforePruning { persist() }
    }

    func openAsyncIfNeeded() {
        guard repository == nil, !isOpeningRepository, let url = pendingRepositoryURL else { return }
        pendingRepositoryURL = nil
        isOpeningRepository = true
        let repo = HistoryRepository(file: url)
        let legacySnapshot = HistoryRepository.Snapshot(items: items, stats: stats)
        let itemsBeforeOpen = items
        repo.openAsync(legacy: legacySnapshot) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isOpeningRepository = false
                let wasMutated = self.mutatedBeforeOpen
                let removedIDs = self.removedIDsDuringOpen
                let cleared = self.clearedDuringOpen
                let resetStats = self.resetStatsDuringOpen
                let favoriteOverrides = self.favoriteOverridesDuringOpen
                self.mutatedBeforeOpen = false
                self.removedIDsDuringOpen.removeAll()
                self.clearedDuringOpen = false
                self.resetStatsDuringOpen = false
                self.favoriteOverridesDuringOpen.removeAll()
                switch result {
                case .success(let snapshot):
                    self.repository = repo
                    if wasMutated {
                        let existingIDs = Set(snapshot.items.map(\.id))
                        let oldIDs = Set(itemsBeforeOpen.map(\.id))
                        let addedWhileOpening = self.items.filter { !oldIDs.contains($0.id) && !existingIDs.contains($0.id) }
                        let baseItems: [DictationHistoryItem]
                        if cleared {
                            baseItems = []
                        } else {
                            baseItems = snapshot.items.compactMap { item in
                                guard !removedIDs.contains(item.id) else { return nil }
                                var copy = item
                                if let favorite = favoriteOverrides[item.id] {
                                    copy.favorite = favorite
                                }
                                return copy
                            }
                        }
                        self.items = addedWhileOpening + baseItems
                        var mergedStats = resetStats ? DictationStats() : snapshot.stats
                        for item in addedWhileOpening where item.source != .file {
                            mergedStats.record(words: Self.wordCount(in: item.text), characters: item.text.count)
                        }
                        self.stats = mergedStats
                        if cleared || !removedIDs.isEmpty {
                            self.discardLegacy()
                        }
                        self.prune()
                        self.persist()
                    } else {
                        self.items = snapshot.items
                        self.stats = snapshot.stats
                        let before = self.items.count
                        self.prune()
                        if self.items.count != before { self.persist() }
                    }
                case .failure:
                    self.storageWarning = "Не удалось открыть историю. Используется прежнее хранилище."
                }
            }
        }
    }

    func todaySummary(calendar: Calendar = .current, now: Date = Date()) -> TodaySummary {
        let dayStart = calendar.startOfDay(for: now)
        if let cached = cachedTodaySummary, cached.dayStart == dayStart {
            return cached
        }
        var dictations = 0
        var words = 0
        var micDictations = 0
        var micWords = 0
        for item in items where calendar.isDate(item.timestamp, inSameDayAs: now) {
            guard item.source != .file else { continue }
            let count = Self.wordCount(in: item.text)
            dictations += 1
            words += count
            if item.source == .microphone {
                micDictations += 1
                micWords += count
            }
        }
        let summary = TodaySummary(
            dayStart: dayStart,
            dictationsCount: dictations,
            wordsCount: words,
            microphoneDictationsCount: micDictations,
            microphoneWordsCount: micWords
        )
        cachedTodaySummary = summary
        return summary
    }

    var todayDictationsCount: Int {
        todaySummary().dictationsCount
    }

    var todayWordsCount: Int {
        todaySummary().wordsCount
    }

    static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    var onRemove: ((UUID?) -> Void)?
    func add(text: String, modelName: String, id: UUID = UUID(), source: DictationSource? = nil,
             bundle: String? = nil, duration: Double? = nil, status: String? = nil, raw: String? = nil,
             isPrivate: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !trimmed.isEmpty, source != .test, source != .repeatPaste,
              source != nil || items.first?.text != trimmed else { return }
        var item = DictationHistoryItem(id: id, text: trimmed, modelName: modelName)
        item.source = source
        item.bundle = bundle
        item.duration = duration
        item.status = status
        item.raw = saveRaw ? raw : nil
        items.insert(item, at: 0)
        if source != .file {
            stats.record(words: Self.wordCount(in: trimmed), characters: trimmed.count)
        }
        prune()
        persist()
    }

    private func prune() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -max(0, retentionDays), to: Date()) ?? Date()
        var count = 0
        let previous = items
        items = items.filter {
            if protectFavorites && $0.favorite == true { return true }
            count += 1
            return retentionDays > 0 ? $0.timestamp >= cutoff : count <= Self.maxItems
        }
        if previous.count != items.count {
            let kept = Set(items.map(\.id))
            for old in previous where !kept.contains(old.id) { onRemove?(old.id) }
            discardLegacy()
        }
    }
    private func discardLegacy() {
        guard repository != nil else { return }
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.statsStorageKey)
    }
    func toggleFavorite(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let updated = items[index].favorite != true
        items[index].favorite = updated
        if isOpeningRepository {
            mutatedBeforeOpen = true
            favoriteOverridesDuringOpen[id] = updated
        }
        prune()
        persist()
    }
    func remove(id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        if isOpeningRepository {
            mutatedBeforeOpen = true
            removedIDsDuringOpen.insert(id)
            favoriteOverridesDuringOpen.removeValue(forKey: id)
        }
        items.removeAll { $0.id == id }
        onRemove?(id)
        discardLegacy()
        persist()
    }
    func clear(resetStats: Bool = false) {
        if isOpeningRepository {
            mutatedBeforeOpen = true
            clearedDuringOpen = true
            removedIDsDuringOpen.removeAll()
            favoriteOverridesDuringOpen.removeAll()
            if resetStats { resetStatsDuringOpen = true }
        }
        onRemove?(nil)
        items.removeAll()
        if resetStats { stats = DictationStats() }
        discardLegacy()
        persist()
    }
    func flush() {
        if repository?.flush() == false { storageWarning = "Не удалось записать историю на диск." }
    }
    private func persist() {
        if isOpeningRepository { mutatedBeforeOpen = true }
        guard let repository else { save(); saveStats(); return }
        repository.save(.init(items: items, stats: stats)) { [weak self] in
            Task { @MainActor in self?.storageWarning = "Не удалось записать историю на диск." }
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey) else { return }
        guard let decoded = try? JSONDecoder().decode([DictationHistoryItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private func loadStats() {
        if let data = defaults.data(forKey: Self.statsStorageKey),
           let decoded = try? JSONDecoder().decode(DictationStats.self, from: data) {
            stats = decoded
            return
        }
        if !items.isEmpty {
            var rebuilt = DictationStats()
            for item in items where item.source == nil || item.source == .microphone {
                rebuilt.record(words: Self.wordCount(in: item.text), characters: item.text.count)
            }
            stats = rebuilt
            saveStats()
        }
    }

    private func saveStats() {
        guard let data = try? JSONEncoder().encode(stats) else { return }
        defaults.set(data, forKey: Self.statsStorageKey)
    }
}
