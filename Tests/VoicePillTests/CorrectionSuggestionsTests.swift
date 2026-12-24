import Foundation
import Testing
@testable import VoicePill

@MainActor
struct CorrectionSuggestionsTests {
    private let app = "com.example.editor"
    private let otherApp = "com.example.notes"
    private let storageKey = "correctionSuggestions.v1"

    @Test
    func countsIndependentSessionsPerPairAndApp() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CorrectionSuggestions(defaults: defaults)
        let first = UUID()
        let second = UUID()

        record(in: store, session: first)
        record(in: store, session: first)
        record(in: store, session: second)
        record(in: store, session: first)
        store.record(session: UUID(), bundle: otherApp, source: "антигравити", target: "Antigravity")
        store.record(session: UUID(), bundle: app, source: "антигравити", target: "Антигравити")
        #expect(store.ready.isEmpty)

        record(in: store)
        let suggestion = try #require(store.ready.first)
        #expect(store.ready.count == 1)
        #expect(suggestion.bundle == app)
        #expect(suggestion.source == "антигравити")
        #expect(suggestion.target == "Antigravity")
    }

    @Test
    func persistsVotesWithoutSessionIdentifiersAndRemovesAcceptedPair() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstStore = CorrectionSuggestions(defaults: defaults)
        record(in: firstStore)
        record(in: firstStore)

        let data = try #require(defaults.data(forKey: storageKey))
        let payload = try PropertyListSerialization.propertyList(from: data, format: nil)
        let rows = try #require(payload as? [[String: Any]])
        let row = try #require(rows.first)
        #expect(Set(row.keys) == ["suggestion", "count", "lastSeen"])
        let pair = try #require(row["suggestion"] as? [String: String])
        #expect(Set(pair.keys) == ["bundle", "source", "target"])
        #expect(row["count"] as? Int == 2)

        let reloaded = CorrectionSuggestions(defaults: defaults)
        #expect(reloaded.ready.isEmpty)
        record(in: reloaded)
        let suggestion = try #require(reloaded.ready.first)
        #expect(CorrectionSuggestions(defaults: defaults).ready == [suggestion])

        reloaded.accept(suggestion)
        #expect(reloaded.ready.isEmpty)
        #expect(defaults.data(forKey: storageKey) == nil)
    }

    @Test
    func rejectionIsPersistedAndClearingAllowsThePairAgain() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CorrectionSuggestions(defaults: defaults)
        for _ in 0..<3 { record(in: store) }
        store.reject(try #require(store.ready.first))
        #expect(store.ready.isEmpty)

        let reloaded = CorrectionSuggestions(defaults: defaults)
        for _ in 0..<3 { record(in: reloaded) }
        #expect(reloaded.ready.isEmpty)
        reloaded.clear()
        #expect(defaults.data(forKey: storageKey) == nil)

        for _ in 0..<3 { record(in: reloaded) }
        #expect(reloaded.ready.count == 1)
    }

    @Test
    func expiresBothReadyAndRejectedPairs() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let recordedAt = Date()
        let store = CorrectionSuggestions(defaults: defaults, now: { recordedAt })
        for _ in 0..<3 {
            record(in: store)
            store.record(session: UUID(), bundle: otherApp, source: "антигравити", target: "Antigravity")
        }
        store.reject(try #require(store.ready.first { $0.bundle == otherApp }))
        let withinRetention = recordedAt.addingTimeInterval(29 * 24 * 60 * 60)
        #expect(CorrectionSuggestions(defaults: defaults, now: { withinRetention }).ready.count == 1)

        let afterRetention = recordedAt.addingTimeInterval(30 * 24 * 60 * 60)
        let expired = CorrectionSuggestions(defaults: defaults, now: { afterRetention })
        #expect(expired.ready.isEmpty)
        #expect(defaults.data(forKey: storageKey) == nil)
        for _ in 0..<3 {
            expired.record(session: UUID(), bundle: otherApp, source: "антигравити", target: "Antigravity")
        }
        #expect(expired.ready.first?.bundle == otherApp)
    }

    @Test
    func skipsInvalidPairsBeforeWritingThem() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CorrectionSuggestions(defaults: defaults)
        let invalid = [
            "", "два слова", "слово!", "someone@example.com", "https://example.com",
            "123456", "token_abcdefgh", "ABCDEFabcdef", String(repeating: "a", count: 25),
            "исправление",
        ]
        for word in invalid {
            store.record(session: UUID(), bundle: app, source: word, target: "исправление")
            store.record(session: UUID(), bundle: app, source: "исправление", target: word)
        }
        store.record(session: UUID(), bundle: "", source: "ошибка", target: "исправление")
        #expect(defaults.data(forKey: storageKey) == nil)
        #expect(store.ready.isEmpty)
    }

    private func record(in store: CorrectionSuggestions, session: UUID = UUID()) {
        store.record(session: session, bundle: app, source: "антигравити", target: "Antigravity")
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "voicepill.test.correctionSuggestions.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }
}
