import Foundation

enum FillerWordCleaner {
    /// Preserve the units in measurements such as "5 мм"; remove standalone hesitations.
    private static let hesitationPattern =
        #"(?<=\p{N})(\h+мм)(?![\p{L}\p{N}_-])|(?<![\p{L}\p{N}_-])(?:ээ+|мм+|амм+|эм+|кхм+|гм+|нуу+|uhh*|umm+|erm+|hmm+)(?![\p{L}\p{N}_-])"#

    /// 2. Multi-word and unambiguous conversational fillers removed even WITHOUT surrounding commas
    /// (Parakeet TDT v3 often omits commas in casual speech).
    private static let freeFillers: [String] = [
        "короче говоря",
        "собственно говоря",
        "грубо говоря",
        "как говорится",
        "так сказать",
        "скажем так",
        "если честно",
        "по сути дела",
        "в общем-то",
        "в принципе",
        "в целом",
        "типа того",
        "типо того",
        "знаешь ли",
        "ну типо",
        "ну типа",
        "вот так вот",
        "ну вот",
        "ё-моё",
        "ёмаё",
        "емае",
        "блин",
    ]

    /// 3. Contextual parenthetical fillers removed when separated by punctuation.
    /// Includes `freeFillers` and `"как бы"` so comma-wrapped occurrences (`, как бы, `) drop BOTH commas cleanly.
    private static let contextualFillers: [String] = freeFillers + [
        "на самом деле",
        "в общем",
        "давай так",
        "по сути",
        "в плане",
        "как бы",
        "ну там",
        "ну это",
        "получается",
        "понимаешь",
        "знаешь",
        "you know",
        "i mean",
        "короче",
        "капец",
        "типа",
        "типо",
        "значит",
        "слушай",
        "смотри",
        "вот",
        "ну",
    ]

    private static let compiledHesitationRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: hesitationPattern, options: [.caseInsensitive])
    }()

    private static let compiledFreeFillersRegex: NSRegularExpression? = {
        let joined = freeFillers
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"\s+"#) }
            .joined(separator: "|")
        let pattern = #"(?<![\p{L}\p{N}_-])(?:"# + joined + #")(?![\p{L}\p{N}_-])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Matches "как бы" only when NOT followed by "не" or "ни" ("как бы не забыть" stays intact).
    private static let compiledKakByRegex: NSRegularExpression? = {
        let pattern = #"(?<![\p{L}\p{N}_-])как\s+бы(?![\p{L}\p{N}_-])(?!\s+(?:не|ни)(?![\p{L}\p{N}_-]))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Matches unpunctuated filler "в общем" while protecting adjective + prepositional noun phrases
    /// ("в общем чате", "в общем случае", "в общем доступе", "в общем списке", etc.).
    private static let compiledVObshemRegex: NSRegularExpression? = {
        let protectedAfter = "(?:чате|случае|доступе|списке|виде|смысле|итоге|файле|канале|проекте|зале|доме|потоке|порядке|плане|контексте|коде|окне|меню|кругу|обсуждении|репозитории|собрании|здании|помещении|отчёте|отчете|документе|тексте|счёте|счете|зачёте|зачете|рейтинге|бюджете|разделе|каталоге|вагоне|дворе|коридоре|холле|котле|поле|слое|модуле|классе|методе|блоке|разговоре|деле|ряду|приложении|описании|сообщении|расписании|и\\s+целом)"
        let pattern = #"(?<![\p{L}\p{N}_-])в\s+общем(?![\p{L}\p{N}_-])(?!\s+"# + protectedAfter + #"(?![\p{L}\p{N}_-]))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Matches filler "типа"/"типо" even without commas, while protecting genitive noun usage
    /// ("два типа данных", "такого типа", "типа файла", etc.).
    private static let compiledTipaRegex: NSRegularExpression? = {
        let protectedBefore = "(?:два|три|четыре|одного|такого|этого|того|другого|нового|разного|какого|любого|данного|первого|второго|основного|своего|нашего|общего|выбор|без|для|из|от|до|проверка|имя|название)"
        let protectedAfter = "(?:данных|файла|файлов|объекта|объектов|значения|значений|строки|ошибки|поля|элемента|модели|запроса|ответа|устройства|аккаунта|задачи|документа)"
        let pattern = #"(?<!\b"# + protectedBefore + #"\s)(?<![\p{L}\p{N}_-])(?:типа|типо)(?![\p{L}\p{N}_-])(?!\s+"# + protectedAfter + #"(?![\p{L}\p{N}_-]))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Matches filler "ну" at sentence/clause start or mid-sentence even without commas,
    /// while protecting "да ну" ("да ну брось" / "ну и ладно" -> "и ладно" is avoided for "ну и").
    private static let compiledNuRegex: NSRegularExpression? = {
        let pattern = #"(?<!\bда\s)(?<![\p{L}\p{N}_-])ну(?![\p{L}\p{N}_-])(?!\s+(?:и|да|нет)(?![\p{L}\p{N}_-]))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Matches filler "короче" at sentence start without comma ("Короче я пошёл") or at clause end
    /// when not used as comparative adjective ("короче на", "короче чем", "путь короче", "ответ короче").
    private static let compiledKorocheStartRegex: NSRegularExpression? = {
        let pattern = #"(^|[\n.!?…][ \t]*|,[ \t]*)короче(?=[ \t]+(?!(?:на|чем|в|стало|стал|стала|стали|будет|быть)\b)[\p{L}])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Matches mid-sentence filler "короче," followed by comma even when the opening comma is absent
    /// ("сейчас короче, много" -> "сейчас много"), while protecting comparative "короче, чем".
    private static let compiledKorocheCommaRegex: NSRegularExpression? = {
        let pattern = #"(?<![\p{L}\p{N}_-])короче[ \t]*,(?![ \t]*чем(?![\p{L}\p{N}_-]))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let compiledLeadingFillerRegex: NSRegularExpression? = {
        let joined = contextualFillers
            .filter { $0 != "короче" } // Handled by compiledKorocheCommaRegex with comparative "короче, чем" guard
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"\s+"#) }
            .joined(separator: "|")
        let pattern = #"(^|[\n.!?…][ \t]*)(?:"# + joined + #")[ \t]*,[ \t]*"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let compiledMidFillerRegex: NSRegularExpression? = {
        let joined = contextualFillers
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"\s+"#) }
            .joined(separator: "|")
        let pattern = #",[ \t]*(?:"# + joined + #")[ \t]*,"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let compiledTrailingFillerRegex: NSRegularExpression? = {
        let joined = contextualFillers
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"\s+"#) }
            .joined(separator: "|")
        let pattern = #",[ \t]*(?:"# + joined + #")(?=[ \t]*(?:[.!?…]|\n|$))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Removes accidental consecutive word stutters ("я я хочу" -> "я хочу"), skipping comma-separated repetitions ("да, да"), hyphenated words & numbers.
    private static let compiledDuplicateWordRegex: NSRegularExpression? = {
        let pattern = #"(?<![\p{L}\p{N}_-])([\p{L}]{1,20})[ \t]+\1(?![\p{L}\p{N}_-])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Parses user-defined filler words separated by commas or newlines (ignoring empty entries and `#` comments).
    static func parseCustomFillers(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var seen: Set<String> = []
        var items: [String] = []

        for rawLine in normalized.components(separatedBy: "\n") {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty, !trimmedLine.hasPrefix("#") else { continue }

            for part in trimmedLine.components(separatedBy: ",") {
                let candidate = part
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                guard !candidate.isEmpty else { continue }
                let key = candidate.localizedLowercase
                if seen.insert(key).inserted {
                    items.append(candidate)
                }
            }
        }

        // Longest phrases first so multi-word custom fillers match before single words
        return items.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0 < $1
        }
    }

    static func clean(_ raw: String, customFillersText: String = "") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var text = trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let customFillers = parseCustomFillers(customFillersText)
        let customJoined: String? = customFillers.isEmpty ? nil : customFillers
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"\s+"#) }
            .joined(separator: "|")

        // Only a measurement has capture 1; hesitation sounds have an empty replacement.
        if let regex = compiledHesitationRegex {
            text = replaceAll(regex, in: text, with: "$1")
        }

        // 2. Remove contextual parenthetical fillers first (cleanly removes surrounding commas together)
        let customRegexes = customJoined.map { Self.cachedCustomFillerRegexes(for: $0) }
        let customLeadingRegex = customRegexes?.leading
        let customMidRegex = customRegexes?.mid
        let customTrailingRegex = customRegexes?.trailing
        let customFreeRegex = customRegexes?.free

        for _ in 0..<4 {
            let before = text
            if let regex = compiledLeadingFillerRegex {
                text = replaceAll(regex, in: text, with: "$1")
            }
            if let regex = customLeadingRegex {
                text = replaceAll(regex, in: text, with: "$1")
            }
            if let regex = compiledMidFillerRegex {
                text = replaceAll(regex, in: text, with: " ")
            }
            if let regex = customMidRegex {
                text = replaceAll(regex, in: text, with: " ")
            }
            if let regex = compiledTrailingFillerRegex {
                text = replaceAll(regex, in: text, with: "")
            }
            if let regex = customTrailingRegex {
                text = replaceAll(regex, in: text, with: "")
            }
            text = normalizePunctuation(text)
            if text == before { break }
        }

        // 3. Remove unambiguous conversational fillers + user custom fillers even without commas
        if let regex = compiledFreeFillersRegex {
            text = replaceAll(regex, in: text, with: "")
        }
        if let regex = compiledVObshemRegex {
            text = replaceAll(regex, in: text, with: "")
        }
        if let regex = compiledKakByRegex {
            text = replaceAll(regex, in: text, with: "")
        }
        if let regex = compiledTipaRegex {
            text = replaceAll(regex, in: text, with: "")
        }
        if let regex = compiledNuRegex {
            text = replaceAll(regex, in: text, with: "")
        }
        if let regex = compiledKorocheStartRegex {
            text = replaceAll(regex, in: text, with: "$1")
        }
        if let regex = compiledKorocheCommaRegex {
            text = replaceAll(regex, in: text, with: "")
        }
        if let regex = customFreeRegex {
            text = replaceAll(regex, in: text, with: "")
        }

        // Clean any leftover commas after step 3 (e.g. ", типа я" -> ", я")
        text = normalizePunctuation(text)

        // 4. Deduplicate accidental word stutters ("я я хочу" -> "я хочу")
        var didDeduplicate = false
        if let regex = compiledDuplicateWordRegex {
            for _ in 0..<3 {
                let before = text
                text = replaceAll(regex, in: text, with: "$1")
                if text == before { break }
                didDeduplicate = true
            }
        }

        if didDeduplicate {
            text = normalizePunctuation(text)
        }

        let strippedOfPunctuation = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !strippedOfPunctuation.isEmpty else { return "" }

        let bareLower = strippedOfPunctuation.localizedLowercase
        if bareLower == "ну" || bareLower == "ээ" || bareLower == "мм" || bareLower == "uh" || bareLower == "um" {
            return ""
        }

        return text
    }

    private static func replaceAll(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private struct CustomFillerRegexSet {
        let leading: NSRegularExpression?
        let mid: NSRegularExpression?
        let trailing: NSRegularExpression?
        let free: NSRegularExpression?
    }

    private static let customFillerCacheLock = NSLock()
    private static var customFillerCache: [String: CustomFillerRegexSet] = [:]
    private static let maxCustomFillerCacheCount = 32

    private static func cachedCustomFillerRegexes(for joinedPattern: String) -> CustomFillerRegexSet {
        customFillerCacheLock.lock()
        if let cached = customFillerCache[joinedPattern] {
            customFillerCacheLock.unlock()
            return cached
        }
        customFillerCacheLock.unlock()

        let compiled = CustomFillerRegexSet(
            leading: try? NSRegularExpression(pattern: #"(^|[\n.!?…][ \t]*)(?:"# + joinedPattern + #")[ \t]*,[ \t]*"#, options: [.caseInsensitive]),
            mid: try? NSRegularExpression(pattern: #",[ \t]*(?:"# + joinedPattern + #")[ \t]*,"#, options: [.caseInsensitive]),
            trailing: try? NSRegularExpression(pattern: #",[ \t]*(?:"# + joinedPattern + #")(?=[ \t]*(?:[.!?…]|\n|$))"#, options: [.caseInsensitive]),
            free: try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_-])(?:"# + joinedPattern + #")(?![\p{L}\p{N}_-])"#, options: [.caseInsensitive])
        )

        customFillerCacheLock.lock()
        if customFillerCache.count >= maxCustomFillerCacheCount {
            customFillerCache.removeAll(keepingCapacity: true)
        }
        customFillerCache[joinedPattern] = compiled
        customFillerCacheLock.unlock()
        return compiled
    }

    private static let multiSpaceRegex = try? NSRegularExpression(pattern: #"[ \t]{2,}"#, options: [])
    private static let spaceBeforePunctRegex = try? NSRegularExpression(pattern: #"[ \t]+([,.!?:;…])"#, options: [])
    private static let duplicateCommaRegex = try? NSRegularExpression(pattern: #"(?:,[ \t]*){2,}"#, options: [])
    private static let commaBeforeTerminalRegex = try? NSRegularExpression(pattern: #",[ \t]*([.!?…])"#, options: [])
    private static let leadingCommaRegex = try? NSRegularExpression(pattern: #"(^|\n)[ \t]*[,;:][ \t]*"#, options: [])
    private static let terminalThenCommaRegex = try? NSRegularExpression(pattern: #"([.!?…])[ \t]*,[ \t]*"#, options: [])
    private static let spaceAfterPunctLetterRegex = try? NSRegularExpression(pattern: #"([,;:!?])([\p{L}])"#, options: [])
    private static let preservedAbbreviations: Set<String> = [
        "т.д.", "т.п.", "т.е.", "т.к.", "т.н.", "и.о.",
        "др.", "пр.", "руб.", "коп.", "ул.", "кв.", "стр.",
        "сек.", "мин.", "тыс.", "млн.", "млрд.", "см.",
        "г.", "гг.", "в.", "р.", "ч.", "д.", "п.", "с.", "обл.", "тел.", "рис.",
        "etc.", "e.g.", "i.e.", "vs.", "mr.", "mrs.", "ms.", "dr.",
    ]

    private static func removeTerminalThenComma(in text: String) -> String {
        guard let regex = terminalThenCommaRegex else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let leadingTrim = CharacterSet(charactersIn: "\"'«“„‘([—–-")
        var result = text
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let punctRange = Range(match.range(at: 1), in: result) else {
                continue
            }
            if result[punctRange.lowerBound] == "." {
                var start = punctRange.lowerBound
                while start > result.startIndex {
                    let prev = result.index(before: start)
                    if result[prev].isWhitespace { break }
                    start = prev
                }
                let token = String(result[start...punctRange.lowerBound])
                    .trimmingCharacters(in: leadingTrim)
                    .localizedLowercase
                if preservedAbbreviations.contains(token) {
                    continue
                }
                var prevEnd = start
                while prevEnd > result.startIndex {
                    let prev = result.index(before: prevEnd)
                    if !result[prev].isWhitespace { break }
                    prevEnd = prev
                }
                if prevEnd < start && prevEnd > result.startIndex {
                    var prevStart = prevEnd
                    while prevStart > result.startIndex {
                        let prev = result.index(before: prevStart)
                        if result[prev].isWhitespace { break }
                        prevStart = prev
                    }
                    let prevToken = String(result[prevStart..<prevEnd])
                        .trimmingCharacters(in: leadingTrim)
                        .localizedLowercase
                    if preservedAbbreviations.contains(prevToken + token) {
                        continue
                    }
                }
            }
            let punct = String(result[punctRange])
            result.replaceSubrange(fullRange, with: punct + " ")
        }
        return result
    }

    private static func normalizePunctuation(_ input: String) -> String {
        var text = input
        if let regex = multiSpaceRegex {
            text = replaceAll(regex, in: text, with: " ")
        }
        if let regex = spaceBeforePunctRegex {
            text = replaceAll(regex, in: text, with: "$1")
        }
        if let regex = duplicateCommaRegex {
            text = replaceAll(regex, in: text, with: ", ")
        }
        if let regex = commaBeforeTerminalRegex {
            text = replaceAll(regex, in: text, with: "$1")
        }
        if let regex = leadingCommaRegex {
            text = replaceAll(regex, in: text, with: "$1")
        }
        text = removeTerminalThenComma(in: text)
        // Ensure a single space after comma/period/etc. if missing before a letter
        if let regex = spaceAfterPunctLetterRegex {
            text = replaceAll(regex, in: text, with: "$1 $2")
        }
        let lines = text.components(separatedBy: "\n").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
