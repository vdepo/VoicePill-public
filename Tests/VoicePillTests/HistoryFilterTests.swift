import Foundation
import Testing
@testable import VoicePill

@Suite
@MainActor
struct HistoryFilterTests {
    @Test
    func findsCyrillicSubstringInProcessedAndRawText() {
        let filter = HistoryFilterModel()
        filter.searchText = "  проект\n"
        let processed = DictationHistoryItem(text: "Запустили Проект", modelName: "Whisper")
        var rawMatch = DictationHistoryItem(text: "Запустили работу", modelName: "Whisper")
        rawMatch.raw = "Запустили ПРОЕКТ"
        let unrelated = DictationHistoryItem(text: "Отчёт", modelName: "Whisper")

        #expect(filter.matchingItems([unrelated, processed, rawMatch]).map(\.id) == [processed.id, rawMatch.id])
    }

    @Test
    func combinesPeriodSourceAndApplicationAndKeepsFavoritesFirst() {
        let filter = HistoryFilterModel()
        filter.period = .week
        filter.source = .microphone
        filter.bundle = "com.example.notes"
        let calendar = testCalendar()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firstDay = calendar.startOfDay(for: now).addingTimeInterval(-6 * 86_400)

        var newest = DictationHistoryItem(text: "Свежая", timestamp: now, modelName: "Whisper")
        newest.source = .microphone
        newest.bundle = filter.bundle
        var favorite = DictationHistoryItem(text: "Избранная", timestamp: firstDay, modelName: "Whisper")
        favorite.source = .microphone
        favorite.bundle = filter.bundle
        favorite.favorite = true
        var tooOld = DictationHistoryItem(
            text: "Старая", timestamp: firstDay.addingTimeInterval(-1), modelName: "Whisper"
        )
        tooOld.source = .microphone
        tooOld.bundle = filter.bundle
        var file = DictationHistoryItem(text: "Аудиофайл", timestamp: now, modelName: "Whisper")
        file.source = .file
        file.bundle = filter.bundle
        var otherApp = DictationHistoryItem(text: "Браузер", timestamp: now, modelName: "Whisper")
        otherApp.source = .microphone
        otherApp.bundle = "com.example.browser"
        let legacy = DictationHistoryItem(text: "Без источника и приложения", timestamp: now, modelName: "Whisper")
        let items = [newest, file, otherApp, legacy, favorite, tooOld]

        #expect(filter.matchingItems(items, now: now, calendar: calendar).map(\.id) == [favorite.id, newest.id])
        filter.favoritesOnly = true
        #expect(filter.matchingItems(items, now: now, calendar: calendar).map(\.id) == [favorite.id])
    }

    @Test
    func groupsAvailableDatesAndEstimatesPaceFromTimedMicrophoneRecords() {
        let calendar = testCalendar()
        let date = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        var microphone = DictationHistoryItem(text: "раз два три четыре", timestamp: date, modelName: "Whisper")
        microphone.source = .microphone
        microphone.duration = 12
        var file = DictationHistoryItem(text: "текст файла", timestamp: date.addingTimeInterval(60), modelName: "Whisper")
        file.source = .file
        file.duration = 300
        var repeated = DictationHistoryItem(
            text: "раз два три четыре", timestamp: date.addingTimeInterval(86_400), modelName: "Whisper"
        )
        repeated.source = .repeatPaste
        repeated.duration = 120
        var withoutTiming = DictationHistoryItem(
            text: "без длительности", timestamp: repeated.timestamp, modelName: "Whisper"
        )
        withoutTiming.source = .microphone

        let stats = HistoryStatistics(items: [repeated, file, microphone, withoutTiming], calendar: calendar)

        #expect(stats.days.map(\.date) == [date, calendar.startOfDay(for: repeated.timestamp)])
        #expect(stats.days.map(\.count) == [2, 2])
        #expect(stats.wordsPerMinute == 20)
        #expect(stats.estimatedMinutesSaved(typingWordsPerMinute: 0) == nil)
        #expect(stats.estimatedMinutesSaved(typingWordsPerMinute: 10) == 0.2)
        #expect(stats.estimatedMinutesSaved(typingWordsPerMinute: 30) == 0)
    }

    private func testCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}
