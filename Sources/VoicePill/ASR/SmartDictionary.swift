import Foundation

enum DictionaryEntryMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case replacement
    case snippet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .replacement:
            return "Замена"
        case .snippet:
            return "Сниппет"
        }
    }
}

enum DictionaryProfileScope: String, CaseIterable, Codable, Identifiable, Sendable {
    case all
    case ide
    case messenger

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return "Общий"
        case .ide:
            return "Код / IDE"
        case .messenger:
            return "Чат"
        }
    }

    func matches(_ profile: AppContextProfile) -> Bool {
        switch self {
        case .all:
            return true
        case .ide:
            return profile == .ide
        case .messenger:
            return profile == .messenger
        }
    }
}

struct SmartDictionaryEntry: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var triggers: [String]
    var replacement: String
    var mode: DictionaryEntryMode
    var scope: DictionaryProfileScope
    var isEnabled: Bool
    var boostAcoustically: Bool
    var isTemplate: Bool

    init(
        id: UUID = UUID(),
        triggers: [String],
        replacement: String,
        mode: DictionaryEntryMode = .replacement,
        scope: DictionaryProfileScope = .all,
        isEnabled: Bool = true,
        boostAcoustically: Bool = true,
        isTemplate: Bool = false
    ) {
        self.id = id
        self.triggers = triggers
        self.replacement = replacement
        self.mode = mode
        self.scope = scope
        self.isEnabled = isEnabled
        self.boostAcoustically = boostAcoustically
        self.isTemplate = mode == .snippet && isTemplate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        self.triggers = try container.decode([String].self, forKey: .triggers)
        self.replacement = try container.decode(String.self, forKey: .replacement)
        self.mode = (try? container.decodeIfPresent(DictionaryEntryMode.self, forKey: .mode)) ?? .replacement
        self.scope = (try? container.decodeIfPresent(DictionaryProfileScope.self, forKey: .scope)) ?? .all
        self.isEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
        self.boostAcoustically = (try? container.decodeIfPresent(Bool.self, forKey: .boostAcoustically)) ?? true
        self.isTemplate = mode == .snippet && ((try? container.decodeIfPresent(Bool.self, forKey: .isTemplate)) ?? false)
    }

    var triggersDisplay: String {
        triggers.joined(separator: ", ")
    }
}

struct VocabularyBoostCandidate: Equatable, Sendable {
    let text: String
    let aliases: [String]
    let scope: DictionaryProfileScope

    init(
        text: String,
        aliases: [String] = [],
        scope: DictionaryProfileScope = .all
    ) {
        self.text = text
        self.aliases = aliases
        self.scope = scope
    }
}

enum SmartDictionary {
    /// Parses comma-separated trigger variants into trimmed, deduplicated non-empty strings.
    static func parseTriggers(_ raw: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for part in raw.components(separatedBy: ",") {
            let trimmed = part
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.localizedLowercase
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    /// Migrates legacy `слово = Word` / `слово -> Word` lines (also supporting comma-separated triggers).
    static func migrateFromLegacyText(_ text: String) -> [SmartDictionaryEntry] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var entries: [SmartDictionaryEntry] = []
        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            let parts: [String]
            if let range = line.range(of: "->") {
                parts = [String(line[..<range.lowerBound]), String(line[range.upperBound...])]
            } else if let range = line.range(of: "=") {
                parts = [String(line[..<range.lowerBound]), String(line[range.upperBound...])]
            } else {
                continue
            }

            let triggers = parseTriggers(parts[0])
            let target = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !triggers.isEmpty, !target.isEmpty else { continue }

            entries.append(
                SmartDictionaryEntry(
                    triggers: triggers,
                    replacement: target,
                    mode: .replacement,
                    scope: .all,
                    isEnabled: true,
                    boostAcoustically: containsLatinLetters(target)
                )
            )
        }
        return entries
    }

    /// Applies `.replacement` entries matching the active profile (user rules override built-in rules).
    static func applyReplacements(
        to text: String,
        entries: [SmartDictionaryEntry],
        legacyRulesText: String = "",
        profile: AppContextProfile = .general,
        includeBuiltIn: Bool = true
    ) -> String {
        guard !text.isEmpty else { return text }

        var mergedBySource: [String: EnglishReplacementRule] = [:]

        if includeBuiltIn {
            for rule in EnglishDictionary.builtInRules(for: profile) {
                mergedBySource[rule.source.localizedLowercase] = rule
            }
        }

        var specificUserRules: [EnglishReplacementRule] = []
        var generalUserRules: [EnglishReplacementRule] = []
        var legacyUserRules: [EnglishReplacementRule] = []

        // Legacy text rules (kept for backward compatibility when entries are empty)
        if !legacyRulesText.isEmpty {
            for rule in EnglishDictionary.parseCustomRules(legacyRulesText) {
                mergedBySource[rule.source.localizedLowercase] = rule
                legacyUserRules.append(rule)
            }
        }

        // SmartDictionary replacement entries (general scope first, then profile-specific so specific overrides general)
        let matchingReplacements = entries.filter {
            $0.isEnabled && $0.mode == .replacement && $0.scope.matches(profile)
        }
        for entry in matchingReplacements where entry.scope == .all {
            for trigger in entry.triggers where !trigger.isEmpty {
                let rule = EnglishReplacementRule(source: trigger, target: entry.replacement)
                mergedBySource[trigger.localizedLowercase] = rule
                generalUserRules.append(rule)
            }
        }
        for entry in matchingReplacements where entry.scope != .all {
            for trigger in entry.triggers where !trigger.isEmpty {
                let rule = EnglishReplacementRule(source: trigger, target: entry.replacement)
                mergedBySource[trigger.localizedLowercase] = rule
                specificUserRules.append(rule)
            }
        }

        guard !mergedBySource.isEmpty else { return text }

        let ordered = mergedBySource.values.sorted {
            if $0.source.count != $1.source.count {
                return $0.source.count > $1.source.count
            }
            return $0.source < $1.source
        }

        // Keep matched replacements protected with opaque placeholders while PhoneticEnglishMatcher runs,
        // so user targets (e.g. "Гугл Диск") are never re-replaced by built-in phonetic rules.
        let extracted = EnglishDictionary.applyRulesWithPlaceholders(ordered, to: text)
        guard includeBuiltIn else {
            return EnglishDictionary.restorePlaceholders(extracted.placeholders, in: extracted.text)
        }
        // Order extraRules highest-priority first because PhoneticEnglishMatcher.buildIndex keeps first match per key.
        let prioritizedUserRules = specificUserRules + generalUserRules + legacyUserRules
        let phoneticallyMatched = PhoneticEnglishMatcher.apply(
            to: extracted.text,
            extraRules: prioritizedUserRules,
            profile: profile
        )
        return EnglishDictionary.restorePlaceholders(extracted.placeholders, in: phoneticallyMatched)
    }

    /// Replaces `.snippet` triggers with opaque placeholders before built-in RU→EN & style casing,
    /// returning the placeholder map to restore exact snippet text afterwards.
    private static let snippetRegexCacheLock = NSLock()
    private static var snippetRegexCache: [String: NSRegularExpression] = [:]
    private static let maxSnippetRegexCacheCount = 128

    private static func compiledSnippetRegex(for source: String) -> NSRegularExpression? {
        let key = source.localizedLowercase
        snippetRegexCacheLock.lock()
        if let cached = snippetRegexCache[key] {
            snippetRegexCacheLock.unlock()
            return cached
        }
        snippetRegexCacheLock.unlock()

        let escapedSource = NSRegularExpression.escapedPattern(for: source)
            .replacingOccurrences(of: " ", with: #"\s+"#)
        let pattern = #"(?<![\p{L}\p{N}_])"# + escapedSource + #"(?![\p{L}\p{N}_])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        snippetRegexCacheLock.lock()
        if snippetRegexCache.count >= maxSnippetRegexCacheCount {
            snippetRegexCache.removeAll(keepingCapacity: true)
        }
        snippetRegexCache[key] = regex
        snippetRegexCacheLock.unlock()
        return regex
    }

    static func extractSnippets(
        in text: String,
        entries: [SmartDictionaryEntry],
        profile: AppContextProfile = .general
    ) -> (text: String, placeholders: [(token: String, value: String)]) {
        guard !text.isEmpty else { return (text, []) }

        var snippetByTrigger: [String: EnglishReplacementRule] = [:]
        let matchingSnippets = entries.filter {
            $0.isEnabled && $0.mode == .snippet && $0.scope.matches(profile)
        }
        for entry in matchingSnippets where entry.scope == .all {
            for trigger in entry.triggers where !trigger.isEmpty {
                snippetByTrigger[trigger.localizedLowercase] = EnglishReplacementRule(
                    source: trigger,
                    target: entry.replacement
                )
            }
        }
        for entry in matchingSnippets where entry.scope != .all {
            for trigger in entry.triggers where !trigger.isEmpty {
                snippetByTrigger[trigger.localizedLowercase] = EnglishReplacementRule(
                    source: trigger,
                    target: entry.replacement
                )
            }
        }

        guard !snippetByTrigger.isEmpty else { return (text, []) }

        let ordered = snippetByTrigger.values.sorted {
            if $0.source.count != $1.source.count {
                return $0.source.count > $1.source.count
            }
            return $0.source < $1.source
        }

        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        var output = text
        var placeholders: [(token: String, value: String)] = []

        for rule in ordered {
            if !rule.source.contains(" "), output.range(of: rule.source, options: .caseInsensitive) == nil {
                continue
            }
            guard let regex = compiledSnippetRegex(for: rule.source) else {
                continue
            }
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            guard regex.firstMatch(in: output, options: [], range: range) != nil else { continue }
            // Lowercase alphanumeric collision-free sentinel survives `.localizedLowercase` and capitalization unchanged
            let token = "vpsnip\(nonce)x\(placeholders.count)tok"
            placeholders.append((token: token, value: rule.target))
            output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: token)
        }

        return (output, placeholders)
    }

    static func restoreSnippets(
        in text: String,
        placeholders: [(token: String, value: String)]
    ) -> String {
        EnglishDictionary.restorePlaceholders(placeholders, in: text, caseInsensitive: true)
    }

    /// Applies `.snippet` entries directly (convenience helper).
    static func applySnippets(
        to text: String,
        entries: [SmartDictionaryEntry],
        profile: AppContextProfile = .general
    ) -> String {
        let extracted = extractSnippets(in: text, entries: entries, profile: profile)
        return restoreSnippets(in: extracted.text, placeholders: extracted.placeholders)
    }

    /// Extracts English/Latin terms for FluidAudio CTC Vocabulary Boosting (`parakeet-ctc-110m` is English-only).
    /// Mixes user dictionary entries with the global top English terms across all apps.
    static func extractBoostCandidates(
        from entries: [SmartDictionaryEntry],
        profile: AppContextProfile = .general,
        includeGlobalBuiltIn: Bool = true
    ) -> [VocabularyBoostCandidate] {
        var seen: Set<String> = []
        var result: [VocabularyBoostCandidate] = []

        for entry in entries {
            guard entry.isEnabled, entry.mode == .replacement, entry.boostAcoustically else { continue }
            guard entry.scope.matches(profile) else { continue }
            let target = entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty, containsLatinLetters(target) else { continue }

            let key = target.lowercased()
            guard seen.insert(key).inserted else { continue }

            let latinAliases = entry.triggers.filter {
                containsLatinLetters($0) && $0.lowercased() != key
            }
            result.append(VocabularyBoostCandidate(text: target, aliases: latinAliases))
        }

        if includeGlobalBuiltIn {
            for term in EnglishDictionary.globalBoostTerms where term.scope.matches(profile) {
                let key = term.text.lowercased()
                if seen.insert(key).inserted {
                    result.append(term)
                }
            }
        }

        return result
    }

    static func encodeEntriesJSON(_ entries: [SmartDictionaryEntry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(entries)
    }

    static func decodeEntriesJSON(_ data: Data) throws -> [SmartDictionaryEntry] {
        let decoder = JSONDecoder()
        return try decoder.decode([SmartDictionaryEntry].self, from: data)
    }

    static func containsLatinLetters(_ text: String) -> Bool {
        text.range(of: #"[A-Za-z]"#, options: .regularExpression) != nil
    }

    /// Adds or merges a quick correction ("as recognized -> target") into the smart dictionary.
    /// If an enabled global `.replacement` entry with the same target already exists, appends the new trigger variant.
    static func upsertQuickCorrection(
        entries: [SmartDictionaryEntry],
        source: String,
        target: String
    ) -> [SmartDictionaryEntry]? {
        let triggers = parseTriggers(source)
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !triggers.isEmpty, !cleanTarget.isEmpty else { return nil }

        let targetKey = cleanTarget.localizedLowercase
        let keys = Set(triggers.map { $0.localizedLowercase })
        var updated = entries.compactMap { entry -> SmartDictionaryEntry? in
            guard entry.isEnabled, entry.scope == .all, entry.mode == .replacement,
                  entry.replacement.localizedLowercase != targetKey else { return entry }
            var other = entry
            other.triggers.removeAll { keys.contains($0.localizedLowercase) }
            if other.triggers.isEmpty && !entry.triggers.isEmpty { return nil }
            return other
        }
        if let idx = updated.firstIndex(where: {
            $0.isEnabled && $0.scope == .all && $0.mode == .replacement
                && $0.replacement.localizedLowercase == targetKey
        }) {
            var existing = updated[idx]
            var seen = Set(existing.triggers.map { $0.localizedLowercase })
            for trigger in triggers where seen.insert(trigger.localizedLowercase).inserted {
                existing.triggers.append(trigger)
            }
            if containsLatinLetters(cleanTarget) {
                existing.boostAcoustically = true
            }
            updated[idx] = existing
            return updated
        }

        updated.append(
            SmartDictionaryEntry(
                triggers: triggers,
                replacement: cleanTarget,
                mode: .replacement,
                scope: .all,
                isEnabled: true,
                boostAcoustically: containsLatinLetters(cleanTarget)
            )
        )
        return updated
    }

    private static func applyRules(_ ordered: [EnglishReplacementRule], to text: String) -> String {
        EnglishDictionary.applyRules(ordered, to: text)
    }
}
