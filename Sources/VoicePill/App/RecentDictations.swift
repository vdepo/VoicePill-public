import Foundation

enum DictationSource: String, Codable, Sendable {
    case microphone
    case file
    case test
    case repeatPaste
}

struct RecentDictations {
    struct Entry: Identifiable {
        let id: UUID
        let text: String
        let partial: Bool
    }

    private static let capacity = 5
    private(set) var items: [Entry] = []

    func canOfferRepeat(whilePrivate: Bool, idle: Bool, keyboardLocked: Bool) -> Bool {
        !whilePrivate && idle && !keyboardLocked && !items.isEmpty
    }

    /// Recheck the entry after the menu was built. Copying is not a paste:
    /// it needs neither an editor nor a new Accessibility target.
    func copyLatest(id: UUID, whilePrivate: Bool, idle: Bool, keyboardLocked: Bool,
                    write: (String) -> Bool) -> OverlayEvent? {
        guard canOfferRepeat(whilePrivate: whilePrivate, idle: idle, keyboardLocked: keyboardLocked),
              let latest = items.first, latest.id == id, write(latest.text) else { return nil }
        return .copied
    }

    mutating func record(id: UUID, text: String, source: DictationSource, isPrivate: Bool, partial: Bool) {
        guard source == .microphone else { return }
        guard !isPrivate else {
            remove(id: id)
            return
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let entry = Entry(id: id, text: text, partial: partial)
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index] = entry
            return
        }

        items.insert(entry, at: 0)
        if items.count > Self.capacity {
            items.removeLast()
        }
    }

    mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    mutating func clear() {
        items.removeAll()
    }
}
