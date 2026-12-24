import Foundation

enum PunctuationFixer {
    private static let wbLeft = #"(?<![\p{L}\p{N}_-])"#
    private static let wbRight = #"(?![\p{L}\p{N}_-])"#

    // MARK: - A. Compound subordinating & explanatory conjunctions

    /// Longest-first compound conjunctions that take a comma BEFORE the first word
    /// when preceded by a word character and whitespace (never split internally).
    private static let compoundConjunctions: [String] = [
        "несмотря на то что",
        "благодаря тому что",
        "вследствие того что",
        "по мере того как",
        "ввиду того что",
        "для того чтобы",
        "с тех пор как",
        "в то время как",
        "из-за того что",
        "после того как",
        "перед тем как",
        "тем более что",
        "до того как",
        "лишь только",
        "прежде чем",
        "потому что",
        "оттого что",
        "в частности",
        "в том числе",
        "при том что",
        "притом что",
        "как только",
        "как будто",
        "тем более",
        "поскольку",
        "будто бы",
        "даже если",
        "такие как",
        "а именно",
        "а также",
        "так как",
        "так что",
        "если бы",
        "то есть",
        "причём",
        "причем",
        "словно",
        "будто",
    ]

    private static let compoundConjunctionsRegex: NSRegularExpression? = {
        let branches = compoundConjunctions.map { phrase -> String in
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
                .replacingOccurrences(of: " ", with: #"[ \t]+"#)
            if phrase == "будто бы" || phrase == "будто" {
                return #"(?<!"# + wbLeft + #"как[ \t])"# + escaped
            }
            if phrase == "так как" {
                return escaped + #"(?![ \t]+будто"# + wbRight + #")"#
            }
            return escaped
        }.joined(separator: "|")
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"не[ \t])((?:"# + branches + #")"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - B. Paired conjunctions (same sentence/clause)

    private static let pairedKakTakIRegex: NSRegularExpression? = {
        let pattern = wbLeft + #"((?<!"# + wbLeft + #"так[ \t])как"# + wbRight + #"[^.!?\n…]+?[\p{L}\p{N}])([ \t]+)(так[ \t]+и"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let pairedNeStolkoSkolkoRegex: NSRegularExpression? = {
        let pattern = wbLeft + #"(не[ \t]+столько"# + wbRight + #"[^.!?\n…]+?[\p{L}\p{N}])([ \t]+)(сколько"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let pairedChemTemRegex: NSRegularExpression? = {
        let pattern = wbLeft + #"((?<!"# + wbLeft + #"прежде[ \t])чем"# + wbRight + #"[^.!?\n…]+?[\p{L}\p{N}])([ \t]+)(тем"# + wbRight + #"(?![ \t]+(?:более|не[ \t]+менее|самым|временем)"# + wbRight + #"))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let pairedIfWhenToRegex: NSRegularExpression? = {
        let excludedBeforeTo = "не|на|за|в|во|про|через|по|о|об|обо|к|ко|с|со|из|от|до|для|без|под|над|перед|при|между|у|из-за|после"
        let excludedBeforeRaz = "один|два|три|четыре|пять|шесть|семь|восемь|девять|десять|несколько|много|мало|столько|каждый|первый|второй|третий|последний|следующий|прошлый|этот|тот|другой|лишний|еще|ещё"
        let razBranch = #"(?<!"# + wbLeft + #"(?:"# + excludedBeforeRaz + #")[ \t])(?<!\d[ \t])раз"#
        let pattern = wbLeft + #"((?:если|когда|"# + razBranch + #")"# + wbRight + #"[^.!?\n…]+?[\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + excludedBeforeTo + #")[ \t])(то"# + wbRight + #"(?![ \t]+(?:есть|же|ли|самое)"# + wbRight + #")(?=[ \t]+[\p{L}\p{N}]))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - C. Adversative conjunctions

    private static let adversativeNoOdnakoZatoRegex: NSRegularExpression? = {
        let pattern = #"([\p{L}\p{N}])([ \t]+)((?:но|однако|зато)"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let adversativeARegex: NSRegularExpression? = {
        let labelBefore = "и|но|или|из|от|пункт|пункта|пункте|пункту|подпункт|подпункта|вариант|варианта|варианте|план|плана|плане|группа|группы|группе|группу|класс|класса|классе|категория|категории|раздел|раздела|часть|части|блок|блока|сектор|сектора|корпус|корпуса|витамин|витамина|зона|зоны|точка|точки|точке|точку|буква|буквы|букву|букве|буквой|тип|типа|серия|серии"
        let enumAfter = #"(?![ \t]+(?:и|или|в|до)[ \t]+(?:б|я)"# + wbRight + #"|,[ \t]*б"# + wbRight + #")"#
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + labelBefore + #")[ \t])(а"# + wbRight + enumAfter + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - D. Relative pronoun "который" (with and without preposition)

    private static let kotoryiForms = "который|которая|которое|которые|которого|которой|которых|которому|которым|которую|которыми|котором"

    private static let kotoryiPrepositions = "из-за|из-под|вокруг|внутри|вместо|против|между|перед|через|после|среди|кроме|ради|для|без|под|над|обо|про|во|со|об|ко|от|до|из|по|на|за|в|с|о|к|у|при"

    private static let prepKotoryiRegex: NSRegularExpression? = {
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:и|или)[ \t])((?:"# + kotoryiPrepositions + #")[ \t]+(?:"# + kotoryiForms + #")"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let bareKotoryiRegex: NSRegularExpression? = {
        let blockedBefore = kotoryiPrepositions + "|и|или"
        let alreadyTimeExpr = #"(?!(?<="# + wbLeft + #"уже[ \t])(?:"# + kotoryiForms + #")[ \t]+(?:час|раз|день|год|месяц)"# + wbRight + #")"#
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + blockedBefore + #")[ \t])"# + alreadyTimeExpr + #"((?:"# + kotoryiForms + #")"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - E. Single subordinating conjunctions

    private static let chtobyRegex: NSRegularExpression? = {
        let excludedBefore = #"для[ \t]того|ради[ \t]того|вместо[ \t]того|до[ \t]того|не[ \t]то|так"#
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + excludedBefore + #")[ \t])((?:чтобы|чтоб)"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let hotyaRegex: NSRegularExpression? = {
        let excludedAfter = #"бы|куда|убей|раз|немного|чуть|сколько|какой|какая|какое|какие|что|кто|где|когда"#
        let pattern = #"([\p{L}\p{N}])([ \t]+)((?:хотя|хоть)"# + wbRight + #"(?![ \t]+(?:"# + excludedAfter + #")(?![\p{L}\p{N}_])))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let esliRegex: NSRegularExpression? = {
        let excludedBefore = "даже|а|и|но|или|только|лишь|разве|как"
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + excludedBefore + #")[ \t])(если"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let kogdaRegex: NSRegularExpression? = {
        let excludedBefore = "даже|а|и|но|или|только|лишь|именно|разве"
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + excludedBefore + #")[ \t])(когда"# + wbRight + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let chtoRegex: NSRegularExpression? = {
        let excludedParts = #"несмотря[ \t]на[ \t]то|благодаря[ \t]тому|тем[ \t]более|вряд[ \t]ли|не[ \t]то|потому|так|оттого|того|том|притом|разве|только|лишь|чуть|пока|почти|вроде|даром|мало|ну|и|а|но|да|же|вот|или|как|если|хоть|ли"#
        let excludedPreps = "на|за|в|во|про|через|по|о|об|к|с|со|из|от|до|для|без|под|над|перед|при|между|у|из-за|после"
        let excludedBefore = excludedParts + "|" + excludedPreps
        let excludedAfter = #"ли"# + wbRight + #"|бы[ \t]+то[ \t]+ни[ \t]+стало"# + wbRight
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + excludedBefore + #")[ \t])(что"# + wbRight + #"(?![ \t]+(?:"# + excludedAfter + #")))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let whSubordinatorRegex: NSRegularExpression? = {
        let excludedBefore = "и|а|но|или|даже|только|лишь|вот|именно|хоть|есть|мало|много|равно|неизвестно|непонятно|я|ты|он|она|оно|мы|вы|они|это|ну|же|ведь|разве|неужели"
        let kudaExcludedAfter = #"ни|бы|лучше|больше|меньше|проще|быстрее|важнее|интереснее|там|уж"#
        let kudaBranch = #"куда"# + wbRight + #"(?![ \t]+(?:"# + kudaExcludedAfter + #")"# + wbRight + #")"#
        let otherBranch = #"(?:где|откуда|почему|зачем)"# + wbRight
        let pattern = #"([\p{L}\p{N}])([ \t]+)(?<!"# + wbLeft + #"(?:"# + excludedBefore + #")[ \t])("# + kudaBranch + #"|"# + otherBranch + #")"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - F. Unambiguous parentheticals (вводные слова)

    private static let parentheticals: [String] = [
        "собственно говоря",
        "по правде говоря",
        "к слову сказать",
        "по крайней мере",
        "другими словами",
        "главным образом",
        "короче говоря",
        "честно говоря",
        "таким образом",
        "кстати говоря",
        "разумеется же",
        "мягко говоря",
        "строго говоря",
        "проще говоря",
        "иначе говоря",
        "следовательно",
        "между прочим",
        "скорее всего",
        "прежде всего",
        "к удивлению",
        "к сожалению",
        "в-четвёртых",
        "в-четвертых",
        "по-видимому",
        "предположим",
        "если честно",
        "так сказать",
        "конечно же",
        "несомненно",
        "безусловно",
        "пожалуйста",
        "разумеется",
        "скажем так",
        "более того",
        "кроме того",
        "к счастью",
        "во-первых",
        "во-вторых",
        "в-третьих",
        "по-твоему",
        "по-вашему",
        "по-нашему",
        "знаешь ли",
        "по-моему",
        "видишь ли",
        "в-пятых",
        "наверное",
        "например",
        "допустим",
        "наверно",
        "конечно",
        "пожалуй",
        "к слову",
        "кстати",
        "видимо",
    ]

    private static let parentheticalBranches: String = {
        parentheticals.map { phrase -> String in
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
                .replacingOccurrences(of: " ", with: #"[ \t]+"#)
            switch phrase {
            case "кстати":
                return #"(?<!"# + wbLeft + #"(?:очень|весьма|нельзя|не)[ \t])"# + escaped + #"(?![ \t]+говоря"# + wbRight + #")"#
            case "к слову":
                return escaped + #"(?![ \t]+сказать"# + wbRight + #")"#
            case "конечно", "разумеется":
                return escaped + #"(?![ \t]+же"# + wbRight + #")"#
            case "допустим":
                return #"(?<!"# + wbLeft + #"(?:не|мы|вы|они)[ \t])"# + escaped
            default:
                return escaped
            }
        }.joined(separator: "|")
    }()

    private static let parentheticalBeforeRegex: NSRegularExpression? = {
        let pattern = #"([\p{L}\p{N}])([ \t]+)((?:"# + parentheticalBranches + #")"# + wbRight + #")(?=[ \t]*(?:[,.;:!?…\n]|$)|[ \t]+[^\s])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static let parentheticalAfterRegex: NSRegularExpression? = {
        let pattern = #"(^|\n|[.!?…][ \t]*|,[ \t]*|[—–(«"][ \t]*)((?:"# + parentheticalBranches + #")"# + wbRight + #")([ \t]+)([\p{L}\p{N}])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - G. Greetings & discourse starters at sentence start

    private static let greetingsRegex: NSRegularExpression? = {
        let simpleGreetings = [
            "добрый день",
            "добрый вечер",
            "доброе утро",
            "доброй ночи",
            "здравствуйте",
            "здравствуй",
            "привет",
            "окей",
            "ок",
        ].map {
            NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"[ \t]+"#)
        }.joined(separator: "|")

        let ladnoBranch = #"ладно"# + wbRight + #"(?![ \t]+(?:бы|хоть)"# + wbRight + #")"#
        let starterBranch = #"(?:"# + simpleGreetings + #")"# + wbRight + #"|"# + ladnoBranch
        let pattern = #"(^|\n|[.!?…][ \t]*)("# + starterBranch + #")([ \t]+)(?!(?:и|или)"# + wbRight + #")([\p{L}\p{N}])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - H. Punctuation normalization regexes

    private static let multiSpaceRegex = try? NSRegularExpression(pattern: #"[ \t]{2,}"#, options: [])
    private static let spaceBeforePunctRegex = try? NSRegularExpression(pattern: #"[ \t]+([,.!?:;…])"#, options: [])
    private static let duplicateCommaRegex = try? NSRegularExpression(pattern: #"(?:,[ \t]*){2,}"#, options: [])
    private static let commaBeforeTerminalRegex = try? NSRegularExpression(pattern: #",[ \t]*([.!?…])"#, options: [])
    private static let leadingCommaRegex = try? NSRegularExpression(pattern: #"(^|\n)[ \t]*[,;:][ \t]*"#, options: [])
    private static let terminalThenCommaRegex = try? NSRegularExpression(pattern: #"([.!?…])[ \t]*,[ \t]*"#, options: [])
    private static let spaceAfterCommaLetterRegex = try? NSRegularExpression(pattern: #"(,)([\p{L}])"#, options: [])

    // MARK: - Public API

    static func fix(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var text = trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Normalize multiple spaces up front so fixed-width lookbehinds stay exact.
        if let regex = multiSpaceRegex {
            text = replaceAll(regex, in: text, with: " ")
        }
        let lower = text.lowercased()

        // A. Compound subordinating & explanatory conjunctions
        if let regex = compoundConjunctionsRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }

        // B. Paired conjunctions
        if lower.contains("как"), lower.contains("так"), let regex = pairedKakTakIRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("столько"), lower.contains("сколько"), let regex = pairedNeStolkoSkolkoRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("чем"), lower.contains("тем"), let regex = pairedChemTemRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("то"),
           (lower.contains("если") || lower.contains("когда") || lower.contains("раз")),
           let regex = pairedIfWhenToRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }

        // C. Adversative conjunctions
        if (lower.contains("но") || lower.contains("однако") || lower.contains("зато")),
           let regex = adversativeNoOdnakoZatoRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("а"), let regex = adversativeARegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }

        // D. Preposition + relative pronoun "который", then bare "который"
        if lower.contains("котор") {
            if let regex = prepKotoryiRegex {
                text = replaceAll(regex, in: text, with: "$1, $3")
            }
            if let regex = bareKotoryiRegex {
                text = replaceAll(regex, in: text, with: "$1, $3")
            }
        }

        // E. Single subordinating conjunctions
        if lower.contains("чтоб"), let regex = chtobyRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if (lower.contains("хотя") || lower.contains("хоть")), let regex = hotyaRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("если"), let regex = esliRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("когда"), let regex = kogdaRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if lower.contains("что"), let regex = chtoRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }
        if (lower.contains("куда") || lower.contains("где") || lower.contains("откуда") || lower.contains("почему") || lower.contains("зачем")),
           let regex = whSubordinatorRegex {
            text = replaceAll(regex, in: text, with: "$1, $3")
        }

        // F. Unambiguous parentheticals (iterate up to 3x for adjacent parentheticals)
        for _ in 0..<3 {
            let before = text
            if let regex = parentheticalBeforeRegex {
                text = replaceAll(regex, in: text, with: "$1, $3")
            }
            if let regex = parentheticalAfterRegex {
                text = replaceAll(regex, in: text, with: "$1$2, $4")
            }
            if text == before { break }
        }

        // G. Greetings & discourse starters at sentence start
        if let regex = greetingsRegex {
            text = replaceAll(regex, in: text, with: "$1$2, $4")
        }

        // H. Final punctuation normalization
        return normalizePunctuation(text)
    }

    private static func replaceAll(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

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
        if let regex = spaceAfterCommaLetterRegex {
            text = replaceAll(regex, in: text, with: "$1 $2")
        }
        if let regex = multiSpaceRegex {
            text = replaceAll(regex, in: text, with: " ")
        }
        let lines = text.components(separatedBy: "\n").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
