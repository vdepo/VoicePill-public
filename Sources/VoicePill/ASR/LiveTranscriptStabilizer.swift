import Foundation

/// Stabilizes rolling live ASR hypotheses so the overlay pill doesn't flicker,
/// duplicate words ("баги. баг. вот"), or reset when the audio window slides.
struct LiveTranscriptStabilizer {
    private var committedText: String = ""
    private var lastRawHypothesis: String = ""
    private var windowHasSlid: Bool = false
    private var consecutiveNoOverlapCount: Int = 0

    mutating func reset() {
        committedText = ""
        lastRawHypothesis = ""
        windowHasSlid = false
        consecutiveNoOverlapCount = 0
    }

    mutating func update(rawHypothesis: String, isSlidingWindow: Bool) -> String {
        let cleaned = Self.cleanLiveText(rawHypothesis)
        guard !cleaned.isEmpty else {
            return committedText
        }

        if cleaned == lastRawHypothesis {
            return committedText
        }
        lastRawHypothesis = cleaned

        if committedText.isEmpty {
            committedText = cleaned
            return committedText
        }

        if isSlidingWindow || windowHasSlid {
            windowHasSlid = true
            let result = Self.stitchSlidingWindowResult(existing: committedText, incoming: cleaned)
            if result.matched {
                consecutiveNoOverlapCount = 0
                committedText = result.text
            } else {
                consecutiveNoOverlapCount += 1
                let existingCount = committedText.split(separator: " ").count
                let incomingCount = cleaned.split(separator: " ").count
                if consecutiveNoOverlapCount >= 2 || incomingCount > existingCount {
                    consecutiveNoOverlapCount = 0
                    let words = cleaned.split(separator: " ").map(String.init)
                    let bounded = words.count > 40 ? Array(words.suffix(40)) : words
                    committedText = Self.cleanLiveText(bounded.joined(separator: " "))
                }
            }
        } else {
            consecutiveNoOverlapCount = 0
            committedText = Self.stabilizeGrowingHypothesis(previous: committedText, incoming: cleaned)
        }

        return committedText
    }

    /// Cleans whitespace and collapses consecutive duplicate words or near-duplicate stem stutters
    /// like "баги. баг. вот" -> "баги вот" or "вот, вот" -> "вот".
    static func cleanLiveText(_ raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let tokens = singleLine.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return "" }

        var result: [String] = []
        result.reserveCapacity(tokens.count)

        for token in tokens {
            guard let prev = result.last else {
                result.append(token)
                continue
            }

            let prevNorm = normalizeWord(prev)
            let currNorm = normalizeWord(token)

            if !prevNorm.isEmpty && !currNorm.isEmpty {
                // Exact duplicate word (ignoring case & punctuation): keep the newer token
                if prevNorm == currNorm {
                    result[result.count - 1] = token
                    continue
                }
                // Stutter / truncated repeat on 3+ char words (e.g. "баги." + "баг." or "прив" + "привет")
                if isStutterDuplicate(prevNorm, currNorm) {
                    // Prefer the longer word (more complete form)
                    if currNorm.count > prevNorm.count {
                        result[result.count - 1] = token
                    }
                    continue
                }
            }
            result.append(token)
        }

        return result.joined(separator: " ")
    }

    /// Prevents transient ASR dips from erasing already-displayed words while still allowing
    /// the last 1-2 unstable tail words to refine as the user finishes speaking them.
    static func stabilizeGrowingHypothesis(previous: String, incoming: String) -> String {
        let prevWords = previous.split(whereSeparator: \.isWhitespace).map(String.init)
        let newWords = incoming.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !prevWords.isEmpty else { return incoming }
        guard !newWords.isEmpty else { return previous }

        // If the new hypothesis suddenly dropped too many words (transient decode glitch), keep previous.
        if newWords.count + 2 < prevWords.count {
            return previous
        }

        // Preserve already-stable prefix words if only casing/punctuation jittered slightly,
        // while letting the last 2 words update freely.
        let stableLimit = max(0, min(prevWords.count, newWords.count) - 2)
        var merged: [String] = []
        merged.reserveCapacity(newWords.count)

        var prefixMatches = true
        for i in 0..<stableLimit {
            if normalizeWord(prevWords[i]) == normalizeWord(newWords[i]) {
                merged.append(prevWords[i])
            } else {
                prefixMatches = false
                break
            }
        }

        if prefixMatches && stableLimit > 0 {
            merged.append(contentsOf: newWords.dropFirst(stableLimit))
            return cleanLiveText(merged.joined(separator: " "))
        }

        return incoming
    }

    /// Stitches a sliding-window transcript onto `existing` by finding the longest word overlap
    /// between the suffix of `existing` and a prefix of `incoming`.
    private static func stitchSlidingWindowResult(existing: String, incoming: String) -> (text: String, matched: Bool) {
        let oldWords = existing.split(whereSeparator: \.isWhitespace).map(String.init)
        let newWords = incoming.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !oldWords.isEmpty else { return (incoming, true) }
        guard !newWords.isEmpty else { return (existing, false) }

        let oldNorm = oldWords.map(normalizeWord)
        let newNorm = newWords.map(normalizeWord)

        // Search for the best overlap (preferring longer matches, allowing up to 4 chopped leading words in `incoming`).
        let maxDrop = min(4, newNorm.count - 1)
        var bestMatchLen = 0
        var bestOldStart = 0
        var bestNewStart = 0

        for newStart in 0...maxDrop {
            let maxPossible = min(oldNorm.count, newNorm.count - newStart)
            if maxPossible <= bestMatchLen { continue }

            // Check suffixes of oldNorm that could match newNorm[newStart ..< newStart + len]
            let searchStart = max(0, oldNorm.count - newNorm.count - 6)
            for oldStart in searchStart..<oldNorm.count {
                let availOld = oldNorm.count - oldStart
                let availNew = newNorm.count - newStart
                let maxLen = min(availOld, availNew)
                if maxLen <= bestMatchLen { continue }

                var len = 0
                while len < maxLen && oldNorm[oldStart + len] == newNorm[newStart + len] {
                    len += 1
                }
                // Match must reach near the end of oldWords (within last 2 unstable tail words)
                let tailDelta = oldNorm.count - (oldStart + len)
                if len >= 2 && tailDelta <= 2 && len > bestMatchLen {
                    bestMatchLen = len
                    bestOldStart = oldStart
                    bestNewStart = newStart
                }
            }
        }

        let combined: [String]
        if bestMatchLen >= 2 {
            let keptPrefix = Array(oldWords.prefix(bestOldStart))
            let newTail = Array(newWords.dropFirst(bestNewStart))
            combined = keptPrefix + newTail
        } else {
            return (existing, false)
        }

        // Keep display buffer bounded to last ~40 words so UI stays light on long dictations
        let bounded = combined.count > 40 ? Array(combined.suffix(40)) : combined
        return (cleanLiveText(bounded.joined(separator: " ")), true)
    }

    static func stitchSlidingWindow(existing: String, incoming: String) -> String {
        stitchSlidingWindowResult(existing: existing, incoming: incoming).text
    }

    static func normalizeWord(_ word: String) -> String {
        let scalars = word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func isStutterDuplicate(_ a: String, _ b: String) -> Bool {
        let minLen = min(a.count, b.count)
        let maxLen = max(a.count, b.count)
        guard minLen >= 3, maxLen - minLen <= 2 else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }
}
