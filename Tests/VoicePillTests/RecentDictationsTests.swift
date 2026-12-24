import Foundation
import Testing
@testable import VoicePill

struct RecentDictationsTests {
    @Test
    func keepsFiveMostRecentMicrophoneDictations() {
        var value = RecentDictations()
        let ids = (1...6).map { _ in UUID() }

        for (index, id) in ids.enumerated() {
            value.record(id: id, text: "Фраза \(index + 1)", source: .microphone, isPrivate: false, partial: false)
        }

        #expect(value.items.map(\.id) == Array(ids.suffix(5).reversed()))
        #expect(value.items.map(\.text) == ["Фраза 6", "Фраза 5", "Фраза 4", "Фраза 3", "Фраза 2"])
    }

    @Test
    func ignoresIneligibleInputsInOrder() {
        var value = RecentDictations()
        let ids = (1...5).map { _ in UUID() }
        let phrase = "Проверь сборку 🚀"
        for id in ids {
            value.record(id: id, text: phrase, source: .microphone, isPrivate: false, partial: false)
        }

        let inputs: [(source: DictationSource, isPrivate: Bool, text: String)] = [
            (.file, false, "Расшифровка файла"),
            (.repeatPaste, false, phrase),
            (.test, false, "Проверка микрофона"),
            (.microphone, true, "Приватная фраза"),
            (.microphone, false, ""),
            (.microphone, false, " \n\t ")
        ]
        let expectedIDs = Array(ids.reversed())
        for input in inputs {
            value.record(
                id: UUID(), text: input.text, source: input.source, isPrivate: input.isPrivate, partial: false
            )
            #expect(value.items.map(\.id) == expectedIDs, "Источник: \(input.source), приватность: \(input.isPrivate)")
            #expect(value.items.first?.text == phrase)
        }
    }

    @Test
    func updatesAnExistingDictationWithoutDuplicatingIt() {
        var value = RecentDictations()
        let id = UUID()
        value.record(id: id, text: "Начало", source: .microphone, isPrivate: false, partial: true)
        #expect(value.items.first?.partial == true)

        value.record(id: id, text: "Готовая фраза", source: .microphone, isPrivate: false, partial: false)

        #expect(value.items.map(\.id) == [id])
        #expect(value.items.first?.text == "Готовая фраза")
        #expect(value.items.first?.partial == false)
    }

    @Test
    func removesAndClearsDictations() {
        var value = RecentDictations()
        #expect(value.items.isEmpty)
        let removed = UUID()
        let kept = UUID()
        let next = UUID()
        value.record(id: removed, text: "Удалить", source: .microphone, isPrivate: false, partial: false)
        value.record(id: kept, text: "Оставить", source: .microphone, isPrivate: false, partial: false)

        value.remove(id: removed)
        #expect(value.items.map(\.id) == [kept])

        value.record(id: UUID(), text: "Удалить", source: .repeatPaste, isPrivate: false, partial: false)
        value.record(id: next, text: "Новая фраза", source: .microphone, isPrivate: false, partial: false)
        #expect(value.items.map(\.id) == [next, kept])

        value.clear()
        #expect(value.items.isEmpty)
    }
}
