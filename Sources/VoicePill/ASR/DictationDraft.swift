import Foundation

struct DictationDraft {
    private enum Fragment: Equatable {
        case text(String, uppercase: Bool)
        case paragraph
        case listItem
        case listEnd

        var text: String? {
            guard case .text(let value, _) = self else { return nil }
            return value
        }
    }

    private struct State: Equatable {
        var fragments: [Fragment] = []
        var isInList = false
        var uppercase = false
    }

    private static let sentenceEnd = try! NSRegularExpression(pattern: #"[.!?…]+["»”’)\]]*(?=\s|\z)\s*"#)
    private var current = State()
    private var undoHistory: [State] = []

    mutating func append(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        undoHistory.append(current)
        current.fragments.append(.text(text, uppercase: current.uppercase))
    }

    mutating func apply(_ command: VoiceCommandParser.Command) {
        if command == .undo {
            if let previous = undoHistory.popLast() { current = previous }
            return
        }
        let previous = current
        switch command {
        case .paragraph:
            current.fragments.append(.paragraph)
            current.isInList = false
        case .startList:
            guard !current.isInList else { return }
            current.fragments.append(.listItem)
            current.isInList = true
        case .nextItem:
            guard current.isInList else { return }
            current.fragments.append(.listItem)
        case .endList:
            guard current.isInList else { return }
            current.fragments.append(.listEnd)
            current.isInList = false
        case .uppercase:
            current.uppercase = true
        case .normalCase:
            current.uppercase = false
        case .deleteSentence:
            deleteLastSentence()
        case .restart:
            current = State()
        case .undo:
            return
        }
        if current != previous { undoHistory.append(previous) }
    }

    func render(format: (String) -> String) -> String {
        var output = ""
        var separator = ""
        var bullet = ""
        for fragment in current.fragments {
            switch fragment {
            case .paragraph:
                separator = "\n\n"
                bullet = ""
            case .listItem:
                if separator != "\n\n" { separator = "\n" }
                bullet = "• "
            case .listEnd:
                if separator != "\n\n" { separator = "\n" }
                bullet = ""
            case .text(let raw, let uppercase):
                let text = format(raw)
                guard !text.isEmpty else { continue }
                if !output.isEmpty { output += separator }
                output += bullet + (uppercase ? text.uppercased() : text)
                separator = " "
                bullet = ""
            }
        }
        return output
    }

    private mutating func deleteLastSentence() {
        guard let lastText = current.fragments.lastIndex(where: { $0.text != nil }) else { return }
        let preceding = current.fragments[..<lastText].lastIndex { $0.text == nil }
        let firstText = preceding.map { $0 + 1 } ?? 0
        let textRange = firstText...lastText
        let text = current.fragments[textRange].compactMap(\.text).joined(separator: " ")
        let matches = Self.sentenceEnd.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let boundary = matches.reversed().compactMap { Range($0.range, in: text) }.first { range in
            Self.isSentenceBoundary(range, in: text)
        }
        guard let boundary else {
            current.fragments.removeSubrange(textRange)
            return
        }

        let kept = text[..<boundary.upperBound].trimmingCharacters(in: .whitespacesAndNewlines)
        var remaining = kept.count
        for index in textRange {
            guard case .text(let raw, let uppercase) = current.fragments[index] else { continue }
            if remaining <= raw.count {
                current.fragments[index] = .text(String(raw.prefix(remaining)), uppercase: uppercase)
                current.fragments.removeSubrange((index + 1)..<(lastText + 1))
                return
            }
            remaining -= raw.count + 1
        }
    }

    private static func isSentenceBoundary(_ range: Range<String.Index>, in text: String) -> Bool {
        guard range.upperBound < text.endIndex else { return false }
        let punctuation = range.lowerBound
        let afterPunctuation = text.index(after: punctuation)
        if "»\"”’)]".contains(text[afterPunctuation]), text[range.upperBound].isLowercase { return false }
        guard text[punctuation] == ".", text[afterPunctuation] != "." else { return true }
        if TextFormatter.isAbbreviationEnding(at: punctuation, in: text) { return false }

        // The shared matcher recognizes a spaced abbreviation at its final dot.
        // Check the leading dot too, so both parts survive sentence deletion.
        let nextDot = text.index(after: range.upperBound)
        guard nextDot < text.endIndex, text[nextDot] == ".",
              text[range.upperBound].isLetter,
              let previousWord = text[..<punctuation].split(whereSeparator: \.isWhitespace).last,
              previousWord.count == 1, previousWord.first?.isLetter == true else { return true }
        let joined = "\(previousWord).\(text[range.upperBound])."
        return !TextFormatter.isAbbreviationEnding(at: joined.index(before: joined.endIndex), in: joined)
    }
}
