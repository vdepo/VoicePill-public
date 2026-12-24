import Foundation

struct PreparedDictation {
    var text: String
    var templates: [String: SmartDictionaryEntry] = [:]
    var literalStart = false
    var corrected = false
    var changed = false

    var preview: String {
        templates.reduce(text) { $0.replacingOccurrences(of: $1.key, with: "‹Шаблон›", options: .caseInsensitive) }
    }
}

extension DictationTextPipeline {
    static func prepare(_ raw: String, style: TextStyle, customEnglishDictionary: String = "",
                        smartDictionaryEntries entries: [SmartDictionaryEntry] = [], removeFillerWords: Bool = true,
                        customFillerWords: String = "", fixRussianPunctuation: Bool = false,
                        profile: AppContextProfile = .general, rule: AppProfileRule = .init(),
                        commands: Bool = false, corrections: Bool = false) -> PreparedDictation {
        let parse = commands && raw.localizedCaseInsensitiveContains("команда")
        let correct = corrections && (raw.localizedCaseInsensitiveContains("ой") || raw.localizedCaseInsensitiveContains("точнее"))
        let hasSnippets = entries.contains { $0.isEnabled && $0.mode == .snippet && $0.scope.matches(profile) }
        func standard(_ input: String, _ dictionary: [SmartDictionaryEntry]) -> String {
            format(input, style: style, customEnglishDictionary: customEnglishDictionary,
                   smartDictionaryEntries: dictionary, removeFillerWords: removeFillerWords,
                   customFillerWords: customFillerWords, fixRussianPunctuation: fixRussianPunctuation,
                   profile: profile, rule: rule)
        }
        guard parse || correct || hasSnippets else { return PreparedDictation(text: standard(raw, entries)) }
        var markers = [String: SmartDictionaryEntry]()
        let snippets = entries.filter { $0.mode == .snippet }.map { entry -> SmartDictionaryEntry in
            guard entry.isTemplate else { return entry }
            var copy = entry
            copy.replacement = UUID().uuidString
            markers[copy.replacement] = entry
            return copy
        }
        let protected: (text: String, placeholders: [(token: String, value: String)])
        let ordinary: [SmartDictionaryEntry]
        if hasSnippets {
            protected = SmartDictionary.extractSnippets(in: raw, entries: snippets, profile: profile)
            ordinary = entries.filter { $0.mode != .snippet }
        } else {
            protected = (raw, [])
            ordinary = entries
        }
        var result = PreparedDictation(text: "")
        func process(_ part: String) -> String {
            let input = correct ? SelfCorrectionResolver.resolve(part) : part
            if input != part { result.corrected = true }
            return standard(input, ordinary)
        }
        let rendered = parse ? VoiceCommandParser.render(protected.text, format: process) : process(protected.text)
        result.text = rendered
        result.changed = parse || result.corrected || !protected.placeholders.isEmpty
        for match in protected.placeholders where rendered.localizedCaseInsensitiveContains(match.token) {
            if rendered.lowercased().hasPrefix(match.token) { result.literalStart = true }
            if let entry = markers[match.value] {
                result.templates[match.token] = entry
            } else {
                result.text = result.text.replacingOccurrences(of: match.token, with: match.value, options: .caseInsensitive)
            }
        }
        return result
    }
}
