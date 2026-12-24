import Foundation

enum TextStyle: String, CaseIterable, Identifiable, Sendable {
    case formal
    case informal

    var id: String { rawValue }

    static func fromPersisted(_ rawValue: String) -> TextStyle? {
        if rawValue == "telegram" {
            return .informal
        }
        return TextStyle(rawValue: rawValue)
    }

    var title: String {
        switch self {
        case .formal:
            return "Формальный"
        case .informal:
            return "Неформальный"
        }
    }

    var examplePreview: String {
        switch self {
        case .formal:
            return "Привет, как дела. Буду через 10 минут."
        case .informal:
            return "привет, как дела. буду через 10 минут"
        }
    }
}

enum TextFormatter {
    private static let preservedAbbreviations: Set<String> = [
        "т.д.", "т.п.", "т.е.", "т.к.", "т.н.", "и.о.", "н.э.",
        "др.", "пр.", "руб.", "коп.", "ул.", "кв.", "стр.",
        "сек.", "мин.", "тыс.", "млн.", "млрд.", "см.",
        "г.", "гг.", "в.", "р.", "ч.", "д.", "п.", "с.", "обл.", "тел.", "рис.",
        "etc.", "e.g.", "i.e.", "vs.", "mr.", "mrs.", "ms.", "dr.",
    ]

    static func format(
        _ raw: String,
        style: TextStyle,
        customEnglishDictionary: String = "",
        smartDictionaryEntries: [SmartDictionaryEntry] = [],
        removeFillerWords: Bool = false,
        customFillerWords: String = "",
        fixRussianPunctuation: Bool = false,
        profile: AppContextProfile = .general,
        rule: AppProfileRule = .init()
    ) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Extract snippets FIRST so filler removal, punctuation rules, RU→EN rules, and style casing
        // never break snippet triggers or alter verbatim URL/email/multiline snippet content.
        let entries = rule.dictionaryEntries(over: smartDictionaryEntries)
        let snippetExtract = SmartDictionary.extractSnippets(
            in: trimmed,
            entries: entries,
            profile: profile
        )

        let cleaned = (rule.fillers ?? removeFillerWords)
            ? FillerWordCleaner.clean(snippetExtract.text, customFillersText: customFillerWords)
            : snippetExtract.text
        guard !cleaned.isEmpty else { return "" }

        let punctuated = fixRussianPunctuation ? PunctuationFixer.fix(cleaned) : cleaned
        guard !punctuated.isEmpty else { return "" }

        let base = rule.dictionary == false ? punctuated : SmartDictionary.applyReplacements(
            to: punctuated,
            entries: entries,
            legacyRulesText: customEnglishDictionary,
            profile: profile
        )

        let styled: String
        if rule.capital != nil || rule.period != nil || rule.replacements?.isEmpty == false {
            let protectedTokens = Set(snippetExtract.placeholders.map(\.token))
            let formatted = applyProfileFormatting(
                to: base,
                capital: rule.capital ?? (style == .formal),
                period: rule.period,
                protectedTokens: protectedTokens
            )
            styled = rule.period == nil && style == .informal ? stripTrailingPeriods(formatted) : formatted
        } else {
            switch style {
            case .formal:
                styled = capitalizeSentences(ensureLeadingCapital(base))
            case .informal:
                styled = stripTrailingPeriods(base.lowercased())
            }
        }

        return SmartDictionary.restoreSnippets(in: styled, placeholders: snippetExtract.placeholders)
    }

    private static let profileSentenceStart = try? NSRegularExpression(
        pattern: #"(?:^|([.!?…])\s+)\s*["'«“„‘(\[—–-]*(\p{L})"#
    )
    private static let tokenWrappers = CharacterSet(charactersIn: "\"'«»“”„‘’()[]{}<>.,!?…;:")
    private static let technicalTokenCharacters = CharacterSet(charactersIn: ".@/\\_#+:")

    static func applyProfileFormatting(
        to text: String,
        capital: Bool?,
        period: Bool?,
        protectedTokens: Set<String> = []
    ) -> String {
        var formatted = text
        if let capital, let regex = profileSentenceStart {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).reversed() {
                guard let range = Range(match.range(at: 2), in: formatted) else { continue }
                if let punctuation = Range(match.range(at: 1), in: formatted),
                   formatted[punctuation.lowerBound] == "." {
                    if isAbbreviationEnding(at: punctuation.lowerBound, in: formatted)
                        || isAbbreviationEnding(at: range.upperBound, in: formatted) {
                        continue
                    }
                }

                let rawToken = formatted[range.lowerBound...].prefix { !$0.isWhitespace }
                let token = String(rawToken).trimmingCharacters(in: tokenWrappers)
                guard !protectedTokens.contains(token),
                      token.rangeOfCharacter(from: technicalTokenCharacters) == nil,
                      !token.dropFirst().contains(where: \.isUppercase) else { continue }

                let initial = String(formatted[range])
                formatted.replaceSubrange(range, with: capital ? initial.localizedUppercase : initial.localizedLowercase)
            }
        }

        guard let period, let end = formatted.lastIndex(where: { !$0.isWhitespace }) else { return formatted }
        let trailingToken = formatted[...end].reversed().prefix { !$0.isWhitespace }.reversed()
        let token = String(trailingToken).trimmingCharacters(in: tokenWrappers)
        guard !protectedTokens.contains(token), token.rangeOfCharacter(from: technicalTokenCharacters) == nil else {
            return formatted
        }

        if period {
            if formatted[end].isLetter || formatted[end].isNumber {
                formatted.insert(".", at: formatted.index(after: end))
            }
        } else if formatted[end] == ".", !formatted[..<end].hasSuffix("."), !isAbbreviationEnding(at: end, in: formatted) {
            formatted.remove(at: end)
        }
        return formatted
    }

    private static let capitalizeSentencesRegex = try? NSRegularExpression(pattern: #"([.!?…]\s+)([\p{Ll}])"#, options: [])
    private static let trailingHorizontalWhitespaceRegex = try? NSRegularExpression(pattern: #"[ \t]+$"#, options: [])
    private static let dottedAbbreviationRegex = try? NSRegularExpression(pattern: #"^[a-zа-яё]\.[a-zа-яё]\.$"#, options: [])

    private static func capitalizeSentences(_ text: String) -> String {
        guard let regex = capitalizeSentencesRegex else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        var result = text
        for match in matches.reversed() {
            let punctNSRange = match.range(at: 1)
            let letterNSRange = match.range(at: 2)
            guard let punctRange = Range(punctNSRange, in: result),
                  let range = Range(letterNSRange, in: result) else {
                continue
            }
            if result[punctRange.lowerBound] == ".",
               isAbbreviationEnding(at: punctRange.lowerBound, in: result) {
                continue
            }
            // Don't touch URLs, emails, or intentional camelCase/brand words like macOS, iPhone
            let rest = result[range.lowerBound...]
            let token = rest.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let lowerToken = token.lowercased()
            if lowerToken.hasPrefix("http://") || lowerToken.hasPrefix("https://") || lowerToken.hasPrefix("www.") {
                continue
            }
            if lowerToken.contains("@"), lowerToken.contains(".") {
                continue
            }
            let trimmedToken = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«“„‘([—–-"))
            if trimmedToken.dropFirst().contains(where: { $0.isUppercase }) {
                continue
            }
            let upper = String(result[range]).localizedUppercase
            result.replaceSubrange(range, with: upper)
        }
        return result
    }

    static func isAbbreviationEnding(at dotIndex: String.Index, in text: String) -> Bool {
        guard dotIndex < text.endIndex, text[dotIndex] == "." else { return false }
        let leadingTrim = CharacterSet(charactersIn: "\"'«“„‘([—–-")
        var start = dotIndex
        while start > text.startIndex {
            let prev = text.index(before: start)
            if text[prev].isWhitespace { break }
            start = prev
        }
        let token = String(text[start...dotIndex]).trimmingCharacters(in: leadingTrim).localizedLowercase
        if preservedAbbreviations.contains(token) {
            return true
        }
        // Check spaced two-part abbreviations like "т. д." -> "т.д."
        var prevEnd = start
        while prevEnd > text.startIndex {
            let prev = text.index(before: prevEnd)
            if !text[prev].isWhitespace { break }
            prevEnd = prev
        }
        if prevEnd < start && prevEnd > text.startIndex {
            var prevStart = prevEnd
            while prevStart > text.startIndex {
                let prev = text.index(before: prevStart)
                if text[prev].isWhitespace { break }
                prevStart = prev
            }
            let prevToken = String(text[prevStart..<prevEnd]).trimmingCharacters(in: leadingTrim).localizedLowercase
            if preservedAbbreviations.contains(prevToken + token) {
                return true
            }
        }
        return false
    }

    private static func ensureLeadingCapital(_ text: String) -> String {
        let rawFirstToken = text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? text
        let trimmedToken = rawFirstToken.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«»“”„‘([—–-"))
        // Don't touch URLs or emails (even when wrapped in leading quotes/parentheses)
        let lowerTrimmed = trimmedToken.lowercased()
        if lowerTrimmed.hasPrefix("http://") || lowerTrimmed.hasPrefix("https://") || lowerTrimmed.hasPrefix("www.") {
            return text
        }
        if lowerTrimmed.contains("@"), lowerTrimmed.contains(".") {
            return text
        }
        // Preserve intentional camelCase / brand names like macOS, iPhone, iOS, iPad
        if trimmedToken.dropFirst().contains(where: { $0.isUppercase }) {
            return text
        }

        guard let firstLetterIndex = text.firstIndex(where: { $0.isLetter }) else {
            return text
        }

        // Only capitalize if the first letter is at the very start (ignoring leading quotes/brackets)
        let prefix = text[..<firstLetterIndex]
        let allowedLeadingPunctuation = CharacterSet(charactersIn: "\"'«“„‘([—–- ")
        let onlyAllowedPrefix = prefix.unicodeScalars.allSatisfy { allowedLeadingPunctuation.contains($0) }
        guard onlyAllowedPrefix else { return text }

        let ch = text[firstLetterIndex]
        let upper = String(ch).localizedUppercase
        if upper == String(ch) {
            return text
        }

        var result = text
        let nextIndex = result.index(after: firstLetterIndex)
        result.replaceSubrange(firstLetterIndex..<nextIndex, with: upper)
        return result
    }

    private static func stripTrailingPeriods(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let processed = lines.map { stripTrailingPeriodFromLine($0) }
        return processed.joined(separator: "\n")
    }

    private static func stripTrailingPeriodFromLine(_ line: String) -> String {
        let trimmedEnd: String
        if let trailingRegex = trailingHorizontalWhitespaceRegex {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            trimmedEnd = trailingRegex.stringByReplacingMatches(in: line, options: [], range: range, withTemplate: "")
        } else {
            trimmedEnd = line.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
        }
        guard trimmedEnd.hasSuffix(".") else { return trimmedEnd }

        // Keep ellipsis ("..." or "..")
        if trimmedEnd.hasSuffix("..") {
            return trimmedEnd
        }

        // Preserve abbreviations including spaced two-part ones like "и т. д.", "до н. э."
        let dotIndex = trimmedEnd.index(before: trimmedEnd.endIndex)
        if isAbbreviationEnding(at: dotIndex, in: trimmedEnd) {
            return trimmedEnd
        }

        // Preserve dotted abbreviations like "н.э." or "a.m." (short letter-dot-letter-dot pattern)
        let lastToken = trimmedEnd.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? trimmedEnd
        let cleanedToken = lastToken.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«»“„‘()[]")).localizedLowercase
        if let abbrRegex = dottedAbbreviationRegex,
           abbrRegex.firstMatch(in: cleanedToken, options: [], range: NSRange(cleanedToken.startIndex..<cleanedToken.endIndex, in: cleanedToken)) != nil {
            return trimmedEnd
        }

        return String(trimmedEnd.dropLast())
    }
}
