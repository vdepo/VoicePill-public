import Foundation
import Testing
@testable import VoicePill

@MainActor @Test func historyFallbackCountsOnlyDictationsWhenStatsAreMissing() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = DictationHistoryStore(defaults: defaults)
    store.add(text: "один", modelName: "Legacy")
    store.add(text: "два три", modelName: "W", source: .microphone)
    store.add(text: "не считать", modelName: "W", source: .file)
    defaults.removeObject(forKey: DictationHistoryStore.statsStorageKey)
    let restored = DictationHistoryStore(defaults: defaults)
    #expect(restored.items.count == 3)
    #expect(restored.stats == DictationStats(totalDictations: 2, totalWords: 3, totalCharacters: 11))
    #expect(restored.stats.averageWordsPerDictation == 2)
}

@MainActor @Test func historyStatsDoNotOverflowAfterReload() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var extremes = DictationStats(totalDictations: 1, totalWords: Int.max, totalCharacters: Int.max)
    #expect(extremes.averageWordsPerDictation == Int.max)
    extremes.totalDictations = Int.max
    defaults.set(try JSONEncoder().encode(extremes), forKey: DictationHistoryStore.statsStorageKey)
    let store = DictationHistoryStore(defaults: defaults)
    store.add(text: "раз два", modelName: "W", source: .microphone)
    #expect(store.items.count == 1)
    #expect(store.stats == extremes)
    #expect(store.stats.averageWordsPerDictation == 1)
}

@MainActor @Test func historyFallbackHonorsRetentionAndOlderFavorites() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: url)
    }
    let broken = Data("invalid json".utf8)
    try broken.write(to: url)
    let recent = (0..<32).map { DictationHistoryItem(text: String($0), modelName: "W") }
    let old = Date().addingTimeInterval(-14 * 86400)
    var favorite = DictationHistoryItem(text: "Избранное", timestamp: old, modelName: "W")
    favorite.favorite = true
    let expired = DictationHistoryItem(text: "Истёк срок", timestamp: old, modelName: "W")
    defaults.set(7, forKey: "history.days")
    defaults.set(try JSONEncoder().encode(recent + [favorite, expired]), forKey: DictationHistoryStore.storageKey)

    let store = DictationHistoryStore(defaults: defaults, file: url)
    #expect(store.storageWarning != nil)
    #expect(store.items == recent + [favorite])
    store.retentionDays = 0
    let reopened = DictationHistoryStore(defaults: defaults, file: url)
    #expect(reopened.items == Array(recent.prefix(30)) + [favorite])
    #expect(try Data(contentsOf: url) == broken)
}

@MainActor @Test func historyMigrationAndPrivacy() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
    let old = DictationHistoryItem(text: "Старый проект", modelName: "Legacy")
    defaults.set(try JSONEncoder().encode([old]), forKey: DictationHistoryStore.storageKey)
    let store = DictationHistoryStore(defaults: defaults, file: url)
    #expect(store.items == [old])
    store.toggleFavorite(id: old.id)
    store.add(text: "private-marker", modelName: "W", source: .microphone, isPrivate: true)
    store.add(text: "Файл", modelName: "W", source: .file)
    store.add(text: "Текст", modelName: "W", source: .microphone, raw: "raw-marker")
    store.flush()
    let bytes = try String(contentsOf: url, encoding: .utf8)
    #expect(!bytes.contains("private-marker") && !bytes.contains("raw-marker"))
    let restored = DictationHistoryStore(defaults: defaults, file: url)
    #expect(restored.items.count == 3 && restored.items.last?.favorite == true)
    #expect(restored.stats.totalDictations == 2)
    restored.add(text: "Следующий", modelName: "W")
    restored.clear(resetStats: true)
    restored.flush()
    let cleared = DictationHistoryStore(defaults: defaults, file: url)
    #expect(cleared.items.isEmpty && cleared.stats == DictationStats())
    #expect(defaults.data(forKey: DictationHistoryStore.storageKey) == nil)
}

@MainActor @Test func historyDeferredOpenPreservesRemoveFavoriteAndClearMutations() async throws {
    // Case 1: remove + toggleFavorite + add while openAsync is in flight
    do {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: url)
        }

        let itemA = DictationHistoryItem(text: "Запись A", modelName: "W")
        let itemB = DictationHistoryItem(text: "Запись B", modelName: "W")
        let itemC = DictationHistoryItem(text: "Запись C", modelName: "W")
        let legacyStats = DictationStats(totalDictations: 3, totalWords: 6, totalCharacters: 24)
        defaults.set(try JSONEncoder().encode([itemA, itemB]), forKey: DictationHistoryStore.storageKey)
        defaults.set(try JSONEncoder().encode(legacyStats), forKey: DictationHistoryStore.statsStorageKey)

        let seedRepo = HistoryRepository(file: url)
        _ = try seedRepo.open(legacy: .init(items: [itemA, itemB, itemC], stats: legacyStats))

        let store = DictationHistoryStore(defaults: defaults, file: url, deferOpen: true)
        store.openAsyncIfNeeded()
        store.remove(id: itemA.id)
        store.toggleFavorite(id: itemB.id)
        store.add(text: "новое", modelName: "W", source: .microphone)

        let deadline = ContinuousClock.now + .seconds(2)
        while !store.items.contains(where: { $0.id == itemC.id }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        store.flush()

        #expect(!store.items.contains(where: { $0.id == itemA.id }))
        #expect(store.items.first(where: { $0.id == itemB.id })?.favorite == true)
        #expect(store.items.contains(where: { $0.id == itemC.id }))
        #expect(store.items.contains(where: { $0.text == "новое" }))
        #expect(store.stats.totalDictations == 4)

        let reloaded = DictationHistoryStore(defaults: defaults, file: url)
        #expect(!reloaded.items.contains(where: { $0.id == itemA.id }))
        #expect(reloaded.items.first(where: { $0.id == itemB.id })?.favorite == true)
        #expect(reloaded.items.contains(where: { $0.id == itemC.id }))
        #expect(reloaded.items.contains(where: { $0.text == "новое" }))
    }

    // Case 2: clear(resetStats: true) while openAsync is in flight
    do {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: url)
        }

        let itemA = DictationHistoryItem(text: "Запись A", modelName: "W")
        let itemB = DictationHistoryItem(text: "Запись B", modelName: "W")
        let itemC = DictationHistoryItem(text: "Запись C", modelName: "W")
        let legacyStats = DictationStats(totalDictations: 3, totalWords: 6, totalCharacters: 24)
        defaults.set(try JSONEncoder().encode([itemA, itemB]), forKey: DictationHistoryStore.storageKey)
        defaults.set(try JSONEncoder().encode(legacyStats), forKey: DictationHistoryStore.statsStorageKey)

        let seedRepo = HistoryRepository(file: url)
        _ = try seedRepo.open(legacy: .init(items: [itemA, itemB, itemC], stats: legacyStats))

        let store = DictationHistoryStore(defaults: defaults, file: url, deferOpen: true)
        store.openAsyncIfNeeded()
        store.clear(resetStats: true)

        let deadline = ContinuousClock.now + .seconds(2)
        while defaults.data(forKey: DictationHistoryStore.storageKey) != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        store.flush()

        #expect(store.items.isEmpty)
        #expect(store.stats == DictationStats())

        let reloaded = DictationHistoryStore(defaults: defaults, file: url)
        #expect(reloaded.items.isEmpty)
        #expect(reloaded.stats == DictationStats())
    }
}
