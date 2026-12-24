import Foundation

enum SelfCorrectionResolver {
    private static let day = "понедельник|вторник|среду|четверг|пятницу|субботу|воскресенье"
    private static let colorForms: [String: Int] = {
        let stems = ["бел", "жёлт", "желт", "зелён", "зелен", "красн", "сер", "чёрн", "черн"]
        let endings = [
            ("ая", "яя"), ("ую", "юю"), ("ой", "ей"), ("ою", "ею"),
            ("ый", "ий"), ("ым", "им"), ("ого", "его"), ("ому", "ему"),
            ("ом", "ем"), ("ое", "ее"), ("ые", "ие"), ("ых", "их"), ("ыми", "ими"),
        ]
        var forms: [String: Int] = [:]
        for (index, (hard, soft)) in endings.enumerated() {
            for stem in stems { forms[stem + hard] = index }
            forms["син" + soft] = index
        }
        return forms
    }()

    private static let candidates = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{M}\p{N}_])(?:([Вв](?:о)?[ \t]+(\#(day))),[ \t]*(?:ой|Ой),[ \t]*(в(?:о)?[ \t]+(\#(day)))|([а-яё]+),[ \t]*(?:нет|Нет),[ \t]*точнее,?[ \t]+([а-яё]+))(?![\p{L}\p{M}\p{N}_])"#
    )
    private static let markers = try! NSRegularExpression(pattern: #",[ \t]*(?:ой\s*,|нет\s*,\s*точнее\b)"#, options: .caseInsensitive)
    private static let literal = try! NSRegularExpression(pattern: VoiceCommandParser.literalSpans)
    private static let technicalOrAddress = try! NSRegularExpression(
        pattern: #"[A-Za-z\d{}<>\[\]#=@_/\\|]|\b(?:ул\.|улиц[а-яё]*|пер\.|переул[а-яё]*|проспект[а-яё]*|набережн[а-яё]*|шоссе)"#,
        options: .caseInsensitive
    )
    private static let sentenceSeparators = CharacterSet(charactersIn: ".!?…\r\n")

    static func resolve(_ text: String) -> String {
        guard text.range(of: ",") != nil,
              text.range(of: "ой,", options: .caseInsensitive) != nil
                || text.range(of: "точнее", options: .caseInsensitive) != nil else { return text }

        let fullRange = NSRange(text.startIndex..., in: text)
        let matches = candidates.matches(in: text, range: fullRange)
        guard !matches.isEmpty else { return text }
        let protected = literal.matches(in: text, range: fullRange)
        let nsText = text as NSString
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            guard !protected.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
                  technicalOrAddress.firstMatch(in: text, range: nsText.lineRange(for: match.range)) == nil,
                  let range = Range(match.range, in: text) else { continue }
            let start = text[..<range.lowerBound].rangeOfCharacter(from: sentenceSeparators, options: .backwards)?.upperBound
                ?? text.startIndex
            let end = text[range.upperBound...].rangeOfCharacter(from: sentenceSeparators)?.lowerBound
                ?? text.endIndex
            let sentence = NSRange(start..<end, in: text)
            guard markers.numberOfMatches(in: text, range: sentence) == 1,
                  let replacement = replacement(for: match, in: nsText) else { continue }
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    private static func replacement(for match: NSTextCheckingResult, in text: NSString) -> String? {
        if match.range(at: 1).location != NSNotFound {
            guard text.substring(with: match.range(at: 2)) != text.substring(with: match.range(at: 4)) else { return nil }
            let before = text.substring(with: match.range(at: 1))
            let after = text.substring(with: match.range(at: 3))
            return before.hasPrefix("В") ? "В" + after.dropFirst() : after
        }
        let before = text.substring(with: match.range(at: 5))
        let after = text.substring(with: match.range(at: 6))
        guard before != after, let form = colorForms[before], form == colorForms[after] else { return nil }
        return after
    }
}
