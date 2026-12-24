import Foundation

/// Phonetic and fuzzy RU-translit -> EN matcher that catches Parakeet transcription
/// distortions (word splits like "апп стор" / "яндекс гоу", vowel/consonant confusions
/// е/э, и/ы, о/а, в/ф, д/т, к/г, soft sign, doubled letters, and Russian case endings)
/// without enumerating every misspelling manually.
enum PhoneticEnglishMatcher {
    private struct FuzzyEntry {
        let phoneticKey: String
        let chars: [Character]
        let target: String
    }

    private struct PhoneticIndex {
        let exactSingle: [String: String]
        let exactMulti: [String: String]
        let exactAny: [String: String]
        let fuzzySingleByFirst: [Character: [FuzzyEntry]]
        let fuzzyMultiByFirst: [Character: [FuzzyEntry]]
    }

    private struct WordSpan {
        let text: String
        let range: Range<String.Index>
        let hasCyrillic: Bool
    }

    /// Common Russian words that phonetically resemble English brands/terms and must never be replaced.
    private static let russianStopList: Set<String> = [
        // Near Password / Support / Safari / Music / Clock / Mail / Settings / App Store
        "паспорт", "паспорта", "паспорту", "паспортом", "паспорте", "паспортов",
        "сапёр", "сапер", "сапёра", "сапера", "сапог", "сапоги", "сапогом", "сапогах",
        "сахар", "сахара", "сахару", "сахаром", "сахаре",
        "музыка", "музыки", "музыке", "музыку", "музыкой", "музыкант", "музыканты",
        "сетка", "сетки", "сетке", "сетку", "сеткой", "сеть", "сети", "сетью", "сетях",
        "мало", "мыло", "мыла", "мылом", "мыле", "мило", "милый", "милая", "мел", "мела", "мелом", "мель", "мели", "медью", "нянь",
        "клок", "клока", "клоки", "клоун", "клоуна", "блок", "блока", "блоки", "блог", "блога", "блоги",
        "слог", "слога", "слоги", "плот", "плота", "флот", "флота", "плод", "плода",
        "настройка", "настройки", "настройке", "настройку", "настройкой", "настройках", "настроек",
        "пароль", "пароля", "паролю", "паролем", "пароле", "пароли", "паролей",
        "поддержка", "поддержки", "поддержке", "поддержку", "поддержкой",
        "часы", "часов", "часам", "часами", "часах", "почта", "почты", "почте", "почту", "почтой",
        // Near IT/Brand terms (Doctor/Docker, React/Reaction, Telegram/Telegraph, Redis/Radish, Reddit/Credit, etc.)
        "доктор", "доктора", "доктору", "доктором", "докторе", "доклад", "доклада", "документ", "документы",
        "реакция", "реакции", "реакцию", "реактор", "реактора", "реакторы",
        "телеграф", "телеграфа", "телеграфе", "телеграмма", "телеграммы", "телеграмму", "телеграмме", "телеграммой", "телеграмм",
        "суд", "суда", "суду", "судом", "суде", "суды",
        "злак", "злака", "злаки", "злаков", "слёг", "слег",
        "институт", "института", "институте", "инструкция", "инструкции", "инструмент", "инструменты", "инстанция",
        "редиска", "редиски", "редиску", "редиской", "редиске",
        "кредит", "кредита", "кредиту", "кредитом", "кредите", "кредиты", "вердикт", "вердикта",
        "антигравитация", "антигравитации", "антигравитацию",
        "свитер", "свитера", "свитере", "свита", "свиты", "свиту", "свист", "свиста", "свисток",
        "слава", "славы", "славе", "славу", "слово", "слова", "слову", "словом", "слове",
        "след", "следа", "следу", "следом", "следы", "слёт", "слет", "слёта", "слета",
        "фига", "фигу", "фигура", "фигуры", "фигуру", "фигурой", "фигуре",
        "ноша", "ноши", "ношу", "ношей", "ношение",
        "диск", "диска", "диску", "диском", "диске", "диски", "дисков",
        "винт", "винта", "винты", "винтовка", "вино", "вина", "вине", "вином",
        "линия", "линии", "линию", "линейка", "линейки", "линейку",
        "клад", "клада", "кладу", "класть", "клод",
        "команда", "команды", "команде", "команду", "комитет", "комитета", "комментарий", "комментарии",
        "питон", "питона", "питоны",
        "поиск", "поиска", "поиске", "пост", "поста", "посте", "посты", "мост", "моста", "рост", "роста",
        "порт", "порта", "порту", "порты", "сорт", "сорта", "торт", "торта", "борт", "борта", "спорт", "спорта",
        "код", "кода", "коду", "кодом", "коде", "год", "года", "году", "годом", "годе", "ход", "хода", "ходу",
        "курсор", "курсора", "курсору", "курсором", "курсоре",
        "окно", "окна", "окне", "окном", "окон",
        "хром", "хрома", "хромом",
        "зум", "зума", "зумом",
        "стимул", "стимула", "стимулы",
        "тихо", "тихий", "тихая", "тихое",
        "макет", "макета", "макеты", "маркет", "маркета",
        "аппарат", "аппарата", "аппараты", "аптека", "аптеки",
        "яндекс", "яндекса", "яндексу", "яндексом", "яндексе",
        "почта", "файлы", "файл", "файла", "файлу", "файлом", "файле",
        "система", "системы", "системе", "систему", "системой", "системою", "систем", "системам", "системами", "системах",
    ]

    /// Russian function words that should never be glued as the leading word of a multi-word phonetic match.
    private static let leadingFunctionWords: Set<String> = [
        "в", "во", "на", "с", "со", "к", "ко", "о", "об", "у", "и", "а", "но", "не", "ни",
        "по", "за", "из", "от", "до", "я", "ты", "он", "она", "оно", "мы", "вы", "они",
        "это", "как", "что", "где", "кто", "или", "для", "при", "без", "про", "под", "над",
        "между", "через", "после", "перед", "если", "когда", "чтобы", "уже", "еще", "ещё",
        "тут", "там", "вот", "так", "все", "всё", "весь", "вся", "мой", "моя", "моё", "мои", "твой", "наш", "ваш",
        "система", "систему", "системе", "системой", "системы",
    ]

    /// Inflectional/derivational Russian suffixes indicating regular Russian words rather than English brand names.
    private static let blockedRussianSuffixes: [String] = [
        "овать", "ировать", "аться", "яться", "ться",
        "ение", "ация", "ость", "ости", "остью",
        "ский", "ская", "ское", "ские", "ских", "ским",
        "ный", "ная", "ное", "ные", "ных", "ным", "ную",
    ]

    /// Typical Russian case endings stripped when testing inflected forms of foreign brands (e.g. "в инстаграме").
    private static let russianCaseEndings: [String] = [
        "ом", "ем", "ой", "ей", "ов", "ах", "ях", "ам", "ям", "е", "а", "у", "ы", "и",
    ]

    private static let generalBuiltInIndex: PhoneticIndex = buildIndex(
        from: EnglishDictionary.builtInRules(for: .general)
    )
    private static let ideBuiltInIndex: PhoneticIndex = buildIndex(
        from: EnglishDictionary.builtInRules(for: .ide)
    )
    private static let messengerBuiltInIndex: PhoneticIndex = buildIndex(
        from: EnglishDictionary.builtInRules(for: .messenger)
    )

    private static func builtInIndex(for profile: AppContextProfile) -> PhoneticIndex {
        switch profile {
        case .general:
            return generalBuiltInIndex
        case .ide:
            return ideBuiltInIndex
        case .messenger:
            return messengerBuiltInIndex
        }
    }

    private static let wordRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"[\p{L}\p{N}]+(?:-[\p{L}\p{N}]+)*"#,
        options: []
    )

    /// Computes a normalized Russian phonetic skeleton for fuzzy matching:
    /// - lowercases, maps ё->е, strips soft/hard signs & hyphens
    /// - collapses phonetic confusion pairs: е/э, и/ы/й, о/а, в/ф, д/т, к/г, з/с
    /// - collapses consecutive duplicate letters
    static func phoneticKey(_ raw: String) -> String {
        let lower = raw.localizedLowercase
        var result = ""
        result.reserveCapacity(lower.count)
        var lastChar: Character?

        for ch in lower {
            let mapped: Character?
            switch ch {
            case " ", "\t", "\n", "\r", "-", "_", "'", "’", "ь", "ъ":
                mapped = nil
            case "ё", "э", "е":
                mapped = "е"
            case "ы", "й", "и":
                mapped = "и"
            case "о", "а":
                mapped = "а"
            case "ф", "в":
                mapped = "в"
            case "д", "т":
                mapped = "т"
            case "г", "к":
                mapped = "к"
            case "з", "с":
                mapped = "с"
            default:
                mapped = ch
            }

            if let c = mapped {
                if c != lastChar {
                    result.append(c)
                    lastChar = c
                }
            }
        }
        return result
    }

    static func apply(
        to text: String,
        extraRules: [EnglishReplacementRule] = [],
        profile: AppContextProfile = .general
    ) -> String {
        guard !text.isEmpty, let regex = wordRegex else { return text }

        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        guard !matches.isEmpty else { return text }

        var spans: [WordSpan] = []
        spans.reserveCapacity(matches.count)
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            let token = String(text[range])
            spans.append(WordSpan(text: token, range: range, hasCyrillic: containsCyrillic(token)))
        }
        guard spans.contains(where: \.hasCyrillic) else { return text }

        let profileBuiltIn = builtInIndex(for: profile)
        let extraIndex: PhoneticIndex? = extraRules.isEmpty ? nil : buildIndex(from: extraRules)
        var prevBuffer: [Int] = []
        var currBuffer: [Int] = []

        var replacements: [(range: Range<String.Index>, replacement: String)] = []
        var i = 0
        while i < spans.count {
            let current = spans[i]
            guard current.hasCyrillic else {
                i += 1
                continue
            }

            // 1) Try 3-word window (only if separated by whitespace only)
            if i + 2 < spans.count,
               spans[i + 1].hasCyrillic,
               spans[i + 2].hasCyrillic,
               !leadingFunctionWords.contains(current.text.localizedLowercase),
               !leadingFunctionWords.contains(spans[i + 2].text.localizedLowercase),
               isWhitespaceOnly(text[current.range.upperBound..<spans[i + 1].range.lowerBound]),
               isWhitespaceOnly(text[spans[i + 1].range.upperBound..<spans[i + 2].range.lowerBound]) {
                let phrase = current.text + " " + spans[i + 1].text + " " + spans[i + 2].text
                if let target = matchMultiWord(phrase, wordCount: 3, primary: extraIndex, fallback: profileBuiltIn, prev: &prevBuffer, curr: &currBuffer) {
                    replacements.append((current.range.lowerBound..<spans[i + 2].range.upperBound, target))
                    i += 3
                    continue
                }
            }

            // 2) Try 2-word window (catches split words like "апп стор", "яндекс гоу", "ват сап", "теле грам")
            if i + 1 < spans.count,
               spans[i + 1].hasCyrillic,
               !leadingFunctionWords.contains(current.text.localizedLowercase),
               !leadingFunctionWords.contains(spans[i + 1].text.localizedLowercase),
               isWhitespaceOnly(text[current.range.upperBound..<spans[i + 1].range.lowerBound]) {
                let phrase = current.text + " " + spans[i + 1].text
                if let target = matchMultiWord(phrase, wordCount: 2, primary: extraIndex, fallback: profileBuiltIn, prev: &prevBuffer, curr: &currBuffer) {
                    replacements.append((current.range.lowerBound..<spans[i + 1].range.upperBound, target))
                    i += 2
                    continue
                }
            }

            // 3) Try single word
            if let target = matchSingleWord(current.text, primary: extraIndex, fallback: profileBuiltIn, prev: &prevBuffer, curr: &currBuffer) {
                replacements.append((current.range, target))
            }

            i += 1
        }

        guard !replacements.isEmpty else { return text }

        var output = text
        for item in replacements.reversed() {
            output.replaceSubrange(item.range, with: item.replacement)
        }
        return output
    }

    private static func lookupExact(
        _ key: String,
        primary: PhoneticIndex?,
        fallback: PhoneticIndex,
        keyPath: KeyPath<PhoneticIndex, [String: String]>
    ) -> String? {
        if let primary, let hit = primary[keyPath: keyPath][key] {
            return hit
        }
        return fallback[keyPath: keyPath][key]
    }

    private static func matchMultiWord(
        _ phrase: String,
        wordCount: Int,
        primary: PhoneticIndex?,
        fallback: PhoneticIndex,
        prev: inout [Int],
        curr: inout [Int]
    ) -> String? {
        let lower = phrase.localizedLowercase
        let key = phoneticKey(lower)
        guard key.count >= 4, let first = key.first else { return nil }

        // Exact phonetic match against multi-word rules (length >= 4) or fused single-word rules (length >= 5)
        if key.count >= 5 {
            if let hit = lookupExact(key, primary: primary, fallback: fallback, keyPath: \.exactAny) {
                return hit
            }
        } else if let hit = lookupExact(key, primary: primary, fallback: fallback, keyPath: \.exactMulti) {
            return hit
        }

        // Try stripping a Russian case ending from the last word (only if last word >= 4 chars)
        let lastWord = lower.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        if lastWord.count >= 4 {
            for ending in russianCaseEndings {
                if lastWord.hasSuffix(ending), lastWord.count - ending.count >= 3, lower.count - ending.count >= 5 {
                    let stemmed = String(lower.dropLast(ending.count))
                    let stemKey = phoneticKey(stemmed)
                    guard stemKey.count >= 5 else { continue }
                    let path: KeyPath<PhoneticIndex, [String: String]> = stemKey.count >= 6 ? \.exactAny : \.exactMulti
                    if let hit = lookupExact(stemKey, primary: primary, fallback: fallback, keyPath: path) {
                        return hit
                    }
                }
            }
        }

        // Fuzzy match (Levenshtein distance <= 1) only against multi-word rules with sufficient length
        guard key.count >= 6 else { return nil }
        let keyChars = Array(key)
        let maxDist = (keyChars.count >= 9 && wordCount >= 2) ? 2 : 1
        var bestTarget: String?
        var bestDistance = Int.max
        var bestLenDiff = Int.max

        func scan(_ bucket: [FuzzyEntry]?) {
            guard let bucket else { return }
            for entry in bucket {
                let lenDiff = abs(entry.chars.count - keyChars.count)
                guard lenDiff <= maxDist else { continue }
                let dist = levenshtein(keyChars, entry.chars, maxDistance: maxDist, prev: &prev, curr: &curr)
                if dist <= maxDist {
                    if dist < bestDistance || (dist == bestDistance && lenDiff < bestLenDiff) {
                        bestDistance = dist
                        bestLenDiff = lenDiff
                        bestTarget = entry.target
                    }
                }
            }
        }

        if let primary {
            scan(primary.fuzzyMultiByFirst[first])
        }
        scan(fallback.fuzzyMultiByFirst[first])
        return bestTarget
    }

    private static func matchSingleWord(
        _ rawWord: String,
        primary: PhoneticIndex?,
        fallback: PhoneticIndex,
        prev: inout [Int],
        curr: inout [Int]
    ) -> String? {
        let lower = rawWord.localizedLowercase
        guard lower.count >= 4 else { return nil }
        guard !russianStopList.contains(lower) else { return nil }
        guard !hasBlockedRussianSuffix(lower) else { return nil }

        let key = phoneticKey(lower)
        guard key.count >= 4, let first = key.first else { return nil }

        // 1) Exact phonetic key match against single-word entries (catches е/э, и/ы, о/а, в/ф, д/т, к/г, з/с, doubles, ь/ъ)
        if let hit = lookupExact(key, primary: primary, fallback: fallback, keyPath: \.exactSingle) {
            return hit
        }

        // 2) Inflected form: strip Russian case ending and check exact phonetic match on stem (>= 5 chars)
        for ending in russianCaseEndings {
            if lower.hasSuffix(ending), lower.count - ending.count >= 5 {
                let stem = String(lower.dropLast(ending.count))
                guard !russianStopList.contains(stem) else { continue }
                let stemKey = phoneticKey(stem)
                guard stemKey.count >= 5 else { continue }
                if let hit = lookupExact(stemKey, primary: primary, fallback: fallback, keyPath: \.exactSingle) {
                    return hit
                }
            }
        }

        // 3) Fuzzy Levenshtein match against single-word entries with strict length and boundary guards
        // Require >= 9 phonetic chars so 6-8 char Russian words (e.g. "система", "фабрика") never collide at dist=1.
        guard key.count >= 9 else { return nil }
        let keyChars = Array(key)
        let maxAllowedDist = keyChars.count >= 10 ? 2 : 1

        var bestTarget: String?
        var bestDistance = Int.max
        var bestLenDiff = Int.max

        func scan(_ bucket: [FuzzyEntry]?) {
            guard let bucket else { return }
            for entry in bucket {
                let lenDiff = abs(entry.chars.count - keyChars.count)
                guard lenDiff <= maxAllowedDist else { continue }
                let dist = levenshtein(keyChars, entry.chars, maxDistance: maxAllowedDist, prev: &prev, curr: &curr)
                if dist <= maxAllowedDist {
                    if dist < bestDistance || (dist == bestDistance && lenDiff < bestLenDiff) {
                        bestDistance = dist
                        bestLenDiff = lenDiff
                        bestTarget = entry.target
                    }
                }
            }
        }

        if let primary {
            scan(primary.fuzzySingleByFirst[first])
        }
        scan(fallback.fuzzySingleByFirst[first])
        return bestTarget
    }

    private static func buildIndex(from rules: [EnglishReplacementRule]) -> PhoneticIndex {
        var seen: Set<String> = []
        var exactSingle: [String: String] = [:]
        var exactMulti: [String: String] = [:]
        var exactAny: [String: String] = [:]
        var fuzzySingleByFirst: [Character: [FuzzyEntry]] = [:]
        var fuzzyMultiByFirst: [Character: [FuzzyEntry]] = [:]

        for rule in rules {
            guard containsCyrillic(rule.source) else { continue }
            let key = phoneticKey(rule.source)
            guard key.count >= 4, let first = key.first else { continue }
            let words = rule.source.split(whereSeparator: \.isWhitespace).count
            let dedupeKey = "\(key)|\(words)"
            guard seen.insert(dedupeKey).inserted else { continue }

            if exactAny[key] == nil {
                exactAny[key] = rule.target
            }
            if words == 1 {
                if exactSingle[key] == nil {
                    exactSingle[key] = rule.target
                }
                if key.count >= 8 {
                    fuzzySingleByFirst[first, default: []].append(
                        FuzzyEntry(phoneticKey: key, chars: Array(key), target: rule.target)
                    )
                }
            } else if words >= 2 {
                if exactMulti[key] == nil {
                    exactMulti[key] = rule.target
                }
                fuzzyMultiByFirst[first, default: []].append(
                    FuzzyEntry(phoneticKey: key, chars: Array(key), target: rule.target)
                )
            }
        }
        return PhoneticIndex(
            exactSingle: exactSingle,
            exactMulti: exactMulti,
            exactAny: exactAny,
            fuzzySingleByFirst: fuzzySingleByFirst,
            fuzzyMultiByFirst: fuzzyMultiByFirst
        )
    }

    private static func containsCyrillic(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if (0x0400...0x04FF).contains(scalar.value) {
                return true
            }
        }
        return false
    }

    private static func isWhitespaceOnly(_ substring: Substring) -> Bool {
        !substring.isEmpty && substring.allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func hasBlockedRussianSuffix(_ lower: String) -> Bool {
        for suffix in blockedRussianSuffixes where lower.count > suffix.count + 2 {
            if lower.hasSuffix(suffix) {
                return true
            }
        }
        return false
    }

    /// Bounded Levenshtein distance; returns `maxDistance + 1` early if exceeded.
    static func levenshtein(_ a: String, _ b: String, maxDistance: Int) -> Int {
        var prev: [Int] = []
        var curr: [Int] = []
        return levenshtein(Array(a), Array(b), maxDistance: maxDistance, prev: &prev, curr: &curr)
    }

    private static func levenshtein(
        _ aChars: [Character],
        _ bChars: [Character],
        maxDistance: Int,
        prev: inout [Int],
        curr: inout [Int]
    ) -> Int {
        let n = aChars.count
        let m = bChars.count
        if abs(n - m) > maxDistance { return maxDistance + 1 }
        if n == 0 { return m }
        if m == 0 { return n }

        let needed = m + 1
        if prev.count < needed {
            prev = [Int](repeating: 0, count: needed)
            curr = [Int](repeating: 0, count: needed)
        }
        for j in 0...m {
            prev[j] = j
        }

        for i in 1...n {
            curr[0] = i
            var rowMin = curr[0]
            for j in 1...m {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                let del = prev[j] + 1
                let ins = curr[j - 1] + 1
                let sub = prev[j - 1] + cost
                let val = min(del, min(ins, sub))
                curr[j] = val
                if val < rowMin { rowMin = val }
            }
            if rowMin > maxDistance {
                return maxDistance + 1
            }
            swap(&prev, &curr)
        }
        return prev[m]
    }
}
