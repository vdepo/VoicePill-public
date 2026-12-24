import Testing
@testable import VoicePill
@Test func correctionBounds() {
    #expect(CorrectionDiff.word("Открой антигравити.", "Открой Antigravity.")?.1 == "Antigravity")
    #expect(CorrectionDiff.word("Открой проект.", "Открой проект!") == nil)
    #expect(CorrectionDiff.word("Открой проект", "Закрой файл") == nil)
    #expect(CorrectionDiff.word("код 123", "код 456") == nil)
    #expect(CorrectionDiff.word("сайт https://example.com", "сайт https://example.org") == nil)
}
