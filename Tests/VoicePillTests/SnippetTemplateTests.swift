import Foundation
import Testing
@testable import VoicePill

@Suite("Шаблоны сниппетов")
struct SnippetTemplateTests {
    @Test func rendersValuesLiterallyAndCountsCursorInUTF16() throws {
        let selection = "  let title = \"🌍\"\n  {clipboard}"
        let clipboard = "Команда начни список {date}"
        let prefix = "Проверь этот код\n\(selection)\n"
        let template = try SnippetTemplate("Проверь этот код\n{selection}\n{cursor}{clipboard}")

        #expect(template.needsSelection)
        #expect(template.needsClipboard)
        #expect(template.hasCursor)
        let result = try template.render(date: Date(), clipboard: clipboard, selection: selection)
        #expect(result.text == prefix + clipboard)
        #expect(result.cursor == prefix.utf16.count)
        #expect(result.cursor != prefix.count)
    }

    @Test func rendersLocalDateAndTimeAndEscapesBraces() throws {
        let date = Date(timeIntervalSince1970: 1_767_268_800)
        let template = try SnippetTemplate("{{date}}: {{{date}}} {time} {{selection}}")
        let expectedDate = date.formatted(date: .numeric, time: .omitted)
        let expectedTime = date.formatted(date: .omitted, time: .shortened)
        let result = try template.render(date: date, clipboard: nil, selection: nil)

        #expect(!template.needsSelection)
        #expect(!template.needsClipboard)
        #expect(!template.hasCursor)
        #expect(result.text == "{date}: {\(expectedDate)} \(expectedTime) {selection}")
        #expect(result.cursor == nil)
    }

    @Test func reportsInvalidVariablesAndBraces() {
        #expect(throws: SnippetTemplate.Failure.unknownVariable("name")) {
            try SnippetTemplate("{name}")
        }
        #expect(throws: SnippetTemplate.Failure.invalidBraces) { try SnippetTemplate("{date") }
        #expect(throws: SnippetTemplate.Failure.invalidBraces) { try SnippetTemplate("date}") }
        #expect(throws: SnippetTemplate.Failure.invalidBraces) { try SnippetTemplate("{a{time}}") }
        #expect(throws: SnippetTemplate.Failure.duplicateCursor) {
            try SnippetTemplate("{cursor}текст{cursor}")
        }
    }

    @Test func distinguishesMissingSourcesFromEmptyClipboardText() throws {
        let date = Date()
        let clipboard = try SnippetTemplate("До{clipboard}После")
        #expect(throws: SnippetTemplate.Failure.unavailableClipboard) {
            try clipboard.render(date: date, clipboard: nil, selection: nil)
        }
        let result = try clipboard.render(date: date, clipboard: "", selection: nil)
        #expect(result.text == "ДоПосле")
        let selection = try SnippetTemplate("{selection}")
        #expect(throws: SnippetTemplate.Failure.unavailableSelection) {
            try selection.render(date: date, clipboard: nil, selection: nil)
        }
        #expect(throws: SnippetTemplate.Failure.unavailableSelection) {
            try selection.render(date: date, clipboard: nil, selection: "")
        }
    }

    @Test func legacyDictionarySnippetsStayLiteralAndTemplatesRoundTrip() throws {
        let legacy = Data(#"[{"triggers":["код"],"replacement":"{date}","mode":"snippet"}]"#.utf8)
        let entries = try SmartDictionary.decodeEntriesJSON(legacy)
        let entry = try #require(entries.first)
        #expect(!entry.isTemplate)
        #expect(SmartDictionary.applySnippets(to: "код", entries: entries) == "{date}")

        let template = SmartDictionaryEntry(
            triggers: ["дата"], replacement: "{date}", mode: .snippet, isTemplate: true
        )
        let saved = try SmartDictionary.encodeEntriesJSON([template])
        #expect(try SmartDictionary.decodeEntriesJSON(saved) == [template])
    }
}
