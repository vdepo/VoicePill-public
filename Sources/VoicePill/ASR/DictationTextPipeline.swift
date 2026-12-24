import Foundation

enum DictationTextPipeline {
    static func format(_ raw: String, style: TextStyle, customEnglishDictionary: String = "",
                       smartDictionaryEntries: [SmartDictionaryEntry] = [], removeFillerWords: Bool = true,
                       customFillerWords: String = "", fixRussianPunctuation: Bool = false,
                       profile: AppContextProfile = .general, rule: AppProfileRule = .init()) -> String {
        if rule == AppProfileRule() {
            return ParakeetEngine.postProcess(raw, style: style, customEnglishDictionary: customEnglishDictionary,
                smartDictionaryEntries: smartDictionaryEntries, removeFillerWords: removeFillerWords,
                customFillerWords: customFillerWords, fixRussianPunctuation: fixRussianPunctuation, profile: profile)
        }
        var formatting = rule
        formatting.replacements = nil // Entries are frozen once at capture start.
        return TextFormatter.format(raw, style: style, customEnglishDictionary: rule.dictionary == false ? "" : customEnglishDictionary,
            smartDictionaryEntries: smartDictionaryEntries, removeFillerWords: removeFillerWords,
            customFillerWords: customFillerWords, fixRussianPunctuation: fixRussianPunctuation, profile: profile, rule: formatting)
    }
}
