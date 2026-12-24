import Foundation

enum VoiceCommandParser {
    enum Command: String, CaseIterable {
        case paragraph = "новый абзац"
        case startList = "начни список"
        case nextItem = "следующий пункт"
        case endList = "заверши список"
        case uppercase = "все заглавными"
        case normalCase = "обычный регистр"
        case deleteSentence = "удали последнее предложение"
        case restart = "начать заново"
        case undo = "верни"
    }

    // Only the explicit prefix turns a phrase into a command. Quoted and code spans
    // take priority when both alternatives start at the same position.
    static let literalSpans = #"```[\s\S]*?(?:```|\z)|`[^`\r\n]*(?:`|(?=\r|\n|\z))|«[^»]*(?:»|\z)|“[^”]*(?:”|\z)|„[^“]*(?:“|\z)|"[^"]*(?:"|\z)|‘[^’]*(?:’|\z)|(?<![\p{L}\p{N}])'[^'\r\n]*(?:'|(?=\r|\n|\z))"#
    private static let pause = #"[\s,.:;!?…—–-]+"#
    private static let wordBoundary = #"(?![\p{L}\p{M}\p{N}_/@-])"#
    private static let commandPattern: NSRegularExpression = {
        let phrases = Command.allCases.map { command in
            command.rawValue.replacingOccurrences(of: " ", with: pause)
                .replacingOccurrences(of: "все", with: "вс[её]")
        }.joined(separator: "|")
        let prefix = #"(?<![\p{L}\p{M}\p{N}_/@-])"#
        return try! NSRegularExpression(
            pattern: "\(literalSpans)|\(prefix)(?:(буквально\(pause))?команда\(pause)(\(phrases))\(wordBoundary)[.,:;!?…]*|(буквально\(pause))(?=команда\(wordBoundary)))",
            options: .caseInsensitive
        )
    }()

    static func render(_ raw: String, format: (String) -> String) -> String {
        guard raw.range(of: "команда", options: .caseInsensitive) != nil else { return format(raw) }
        var draft = DictationDraft()
        var start = raw.startIndex
        var pending = ""
        var handledCommand = false
        for match in commandPattern.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
            guard let matchRange = Range(match.range, in: raw) else { continue }
            if let escape = Range(match.range(at: 1), in: raw) ?? Range(match.range(at: 3), in: raw) {
                pending += raw[start..<escape.lowerBound]
                pending += raw[escape.upperBound..<matchRange.upperBound]
            } else if let phrase = Range(match.range(at: 2), in: raw) {
                let words = raw[phrase].lowercased().replacingOccurrences(of: "ё", with: "е")
                    .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
                guard let command = Command(rawValue: words.joined(separator: " ")) else { continue }
                pending += raw[start..<matchRange.lowerBound]
                draft.append(pending)
                pending = ""
                draft.apply(command)
            } else {
                continue
            }
            handledCommand = true
            start = matchRange.upperBound
        }
        guard handledCommand else { return format(raw) }
        pending += raw[start...]
        draft.append(pending)
        return draft.render(format: format)
    }
}
