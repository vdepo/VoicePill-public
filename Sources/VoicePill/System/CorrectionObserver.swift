import AppKit

enum CorrectionDiff {
    static func word(_ original: String, _ edited: String) -> (String, String)? {
        let before = original.components(separatedBy: .whitespacesAndNewlines)
        let after = edited.components(separatedBy: .whitespacesAndNewlines)
        guard before.count == after.count, before.count <= 60 else { return nil }
        let changes = zip(before, after).filter { $0 != $1 }
        guard changes.count == 1, let pair = changes.first else { return nil }
        let punctuation = CharacterSet(charactersIn: ".,!?…")
        let a = pair.0.trimmingCharacters(in: punctuation)
        let b = pair.1.trimmingCharacters(in: punctuation)
        guard a.lowercased() != b.lowercased(), [a, b].allSatisfy({ (2...30).contains($0.count) && $0.allSatisfy(\.isLetter) }) else { return nil }
        return (a, b)
    }
}

/// A short, opt-in observation of just the inserted range. No event tap or full value.
@MainActor final class CorrectionObserver {
    private var worker: Task<Void, Never>?
    func stop() { worker?.cancel(); worker = nil }

    func observe(_ target: InsertionTarget, start: Int, original: String,
                 report: @escaping (String, String) -> Void) {
        stop()
        let length = original.utf16.count
        guard length > 0, length <= 256, let field = target.field else { return }
        worker = Task.detached(priority: .utility) {
            AXUIElementSetMessagingTimeout(field, 0.05)
            guard !Task.isCancelled else { return }
            let initiallyValid = await MainActor.run { target.validate() == .pending }
            guard initiallyValid,
                  let initial = InsertionTarget.attribute(field, kAXNumberOfCharactersAttribute) as? Int,
                  target.selectionRange()?.location == start + length,
                  target.string(in: CFRange(location: start, length: length)) == original else { return }
            var candidate: String?
            for _ in 0..<18 {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                let stillValid = await MainActor.run { target.validate() == .pending }
                guard stillValid,
                      let current = InsertionTarget.attribute(field, kAXNumberOfCharactersAttribute) as? Int,
                      let selection = target.selectionRange(), selection.length == 0 else { return }
                let adjusted = length + current - initial
                guard adjusted > 0, abs(adjusted - length) <= 24,
                      selection.location >= start, selection.location <= start + adjusted,
                      let updated = target.string(in: CFRange(location: start, length: adjusted)) else { return }
                if updated == original { candidate = nil; continue }
                if updated == candidate {
                    guard let change = CorrectionDiff.word(original, updated) else { return }
                    await MainActor.run {
                        report(change.0, change.1)
                    }
                    return
                }
                candidate = updated
            }
        }
    }
}
