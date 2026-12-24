import Foundation

struct SnippetTemplate: Sendable {
    enum Failure: LocalizedError, Equatable {
        case invalidBraces
        case unknownVariable(String)
        case duplicateCursor
        case unavailableClipboard
        case unavailableSelection

        var errorDescription: String? {
            switch self {
            case .invalidBraces:
                return "Проверьте фигурные скобки. Для обычных скобок используйте {{ и }}."
            case .unknownVariable(let name):
                return "Неизвестная переменная {\(name)}."
            case .duplicateCursor:
                return "{cursor} можно указать только один раз."
            case .unavailableClipboard:
                return "В буфере обмена нет доступного текста."
            case .unavailableSelection:
                return "Выделенный текст недоступен."
            }
        }
    }

    private enum Variable: String, Sendable {
        case date, time, clipboard, selection, cursor
    }

    private enum Part: Sendable {
        case literal(String)
        case variable(Variable)
    }

    private let parts: [Part]
    let needsSelection: Bool
    let needsClipboard: Bool
    let hasCursor: Bool

    init(_ source: String) throws {
        var parts: [Part] = []
        var variables: Set<Variable> = []
        var literal = ""
        var remaining = source.unicodeScalars[...]

        while let scalar = remaining.popFirst() {
            guard scalar == "{" || scalar == "}" else {
                literal.unicodeScalars.append(scalar)
                continue
            }
            if remaining.first == scalar {
                remaining = remaining.dropFirst()
                literal.unicodeScalars.append(scalar)
                continue
            }

            guard scalar == "{",
                  let end = remaining.firstIndex(where: { $0 == "{" || $0 == "}" }),
                  remaining[end] == "}" else {
                throw Failure.invalidBraces
            }
            let name = String(remaining[..<end])
            remaining = remaining[remaining.index(after: end)...]
            guard let variable = Variable(rawValue: name) else {
                throw Failure.unknownVariable(name)
            }
            let firstOccurrence = variables.insert(variable).inserted
            guard variable != .cursor || firstOccurrence else {
                throw Failure.duplicateCursor
            }
            if !literal.isEmpty {
                parts.append(.literal(literal))
                literal = ""
            }
            parts.append(.variable(variable))
        }

        if !literal.isEmpty {
            parts.append(.literal(literal))
        }
        self.parts = parts
        self.needsSelection = variables.contains(.selection)
        self.needsClipboard = variables.contains(.clipboard)
        self.hasCursor = variables.contains(.cursor)
    }

    func render(date: Date, clipboard: String?, selection: String?) throws -> (text: String, cursor: Int?) {
        var text = ""
        var cursor: Int?
        for part in parts {
            switch part {
            case .literal(let literal):
                text += literal
            case .variable(.date):
                text += date.formatted(date: .numeric, time: .omitted)
            case .variable(.time):
                text += date.formatted(date: .omitted, time: .shortened)
            case .variable(.clipboard):
                guard let clipboard else { throw Failure.unavailableClipboard }
                text += clipboard
            case .variable(.selection):
                guard let selection, !selection.isEmpty else { throw Failure.unavailableSelection }
                text += selection
            case .variable(.cursor):
                cursor = text.utf16.count
            }
        }
        return (text, cursor)
    }
}
