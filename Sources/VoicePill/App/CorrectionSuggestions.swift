import Combine
import Foundation

@MainActor
final class CorrectionSuggestions: ObservableObject {
    struct Suggestion: Codable, Hashable, Identifiable {
        let bundle: String
        let source: String
        let target: String

        var id: Self { self }

        fileprivate var isValid: Bool {
            !bundle.isEmpty && bundle.utf8.count <= 255
                && bundle.utf8.allSatisfy {
                    switch $0 {
                    case 45, 46, 48...57, 65...90, 97...122: true
                    default: false
                    }
                }
                && source != target && Self.isWord(source) && Self.isWord(target)
        }

        private static func isWord(_ value: String) -> Bool {
            guard !value.isEmpty, value.utf8.count <= 96, value.count <= 24,
                  value.allSatisfy(\.isLetter) else { return false }
            // Exclude long alphabetic pieces of hexadecimal credentials and identifiers.
            return value.count < 12 || !value.utf8.allSatisfy { (65...70).contains($0) || (97...102).contains($0) }
        }
    }

    private struct Entry: Codable {
        let suggestion: Suggestion
        // Zero records an explicit rejection within the same retention window.
        var count: Int
        var lastSeen: Date
    }

    private static let storageKey = "correctionSuggestions.v1"
    private static let minimumCount = 3
    private static let retention: TimeInterval = 30 * 24 * 60 * 60
    private static let capacity = 256

    @Published private(set) var ready: [Suggestion] = []

    private let defaults: UserDefaults
    private let now: () -> Date
    private var entries: [Entry] = []
    private var sessions: [Suggestion: Set<UUID>] = [:]
    private var expirationTimer: Timer?

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, now: Date.init)
    }

    init(defaults: UserDefaults, now: @escaping () -> Date) {
        self.defaults = defaults
        self.now = now
        if let data = defaults.data(forKey: Self.storageKey) {
            let stored = (try? PropertyListDecoder().decode([Entry].self, from: data)) ?? []
            entries = Array(stored.prefix(Self.capacity)).filter {
                $0.suggestion.isValid && (0...Self.minimumCount).contains($0.count)
            }
            let expired = prune(at: now())
            if expired || entries.count != stored.count || stored.isEmpty {
                save()
            }
        }
        updateReady()
    }

    deinit {
        expirationTimer?.invalidate()
    }

    func record(session: UUID, bundle: String, source: String, target: String) {
        let suggestion = Suggestion(
            bundle: bundle,
            source: source.precomposedStringWithCanonicalMapping,
            target: target.precomposedStringWithCanonicalMapping
        )
        guard suggestion.isValid else { return }
        let date = now()
        expire(at: date)

        let existing = entries.firstIndex { $0.suggestion == suggestion }
        let priorCount = existing.map { entries[$0].count }
        guard priorCount != 0 else { return }
        if priorCount == Self.minimumCount {
            if let existing {
                entries.remove(at: existing)
                entries.insert(Entry(suggestion: suggestion, count: Self.minimumCount, lastSeen: date), at: 0)
                save()
                updateReady()
            }
            return
        }
        guard sessions[suggestion, default: []].insert(session).inserted else { return }

        if let existing { entries.remove(at: existing) }
        let nextCount = min(Self.minimumCount, (priorCount ?? 0) + 1)
        if nextCount >= Self.minimumCount {
            sessions.removeValue(forKey: suggestion)
        }
        entries.insert(Entry(
            suggestion: suggestion,
            count: nextCount,
            lastSeen: date
        ), at: 0)
        if entries.count > Self.capacity {
            let index = entries.lastIndex { $0.count > 0 } ?? entries.index(before: entries.endIndex)
            sessions.removeValue(forKey: entries.remove(at: index).suggestion)
        }
        save()
        updateReady()
    }

    func reject(_ item: Suggestion) {
        let date = now()
        expire(at: date)
        guard let index = entries.firstIndex(where: { $0.suggestion == item && $0.count >= Self.minimumCount }) else {
            return
        }
        entries.remove(at: index)
        entries.insert(Entry(suggestion: item, count: 0, lastSeen: date), at: 0)
        sessions.removeValue(forKey: item)
        save()
        updateReady()
    }

    func accept(_ item: Suggestion) {
        guard let index = entries.firstIndex(where: { $0.suggestion == item && $0.count >= Self.minimumCount }) else {
            return
        }
        entries.remove(at: index)
        sessions.removeValue(forKey: item)
        save()
        updateReady()
    }

    func clear() {
        entries.removeAll()
        sessions.removeAll()
        save()
        updateReady()
    }

    private func expire(at date: Date) {
        guard prune(at: date) else { return }
        save()
        updateReady()
    }

    private func prune(at date: Date) -> Bool {
        let oldCount = entries.count
        let oldest = date.addingTimeInterval(-Self.retention)
        entries.removeAll { $0.lastSeen <= oldest }
        guard entries.count != oldCount else { return false }
        let remaining = Set(entries.map(\.suggestion))
        sessions = sessions.filter { remaining.contains($0.key) }
        return true
    }

    private func save() {
        if entries.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else if let data = try? PropertyListEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func updateReady() {
        let current = entries.filter { $0.count >= Self.minimumCount }.map(\.suggestion)
        if ready != current { ready = current }

        expirationTimer?.invalidate()
        expirationTimer = nil
        guard let oldest = entries.map(\.lastSeen).min() else { return }
        let delay = max(0.01, oldest.addingTimeInterval(Self.retention).timeIntervalSince(now()))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let date = self.now()
                if self.prune(at: date) { self.save() }
                self.updateReady()
            }
        }
        timer.tolerance = min(60.0, delay * 0.1)
        expirationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
