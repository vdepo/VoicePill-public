import Testing
@testable import VoicePill

@Suite("Dictation draft")
struct DraftTests {
    @Test func buildsListAfterChunksAreJoined() {
        let fragments = [
            "План команда начни", "список купить чай команда следующий пункт",
            "купить кофе команда заверши список",
        ]
        let raw = fragments.joined(separator: " ")
        #expect(VoiceCommandParser.render(raw) { $0 } == "План\n• купить чай\n• купить кофе")
        #expect(VoiceCommandParser.render(raw + " Готово") { $0 } == "План\n• купить чай\n• купить кофе\nГотово")
    }

    @Test func recognizesCasePunctuationAndPauses() {
        let raw = "Заголовок. КОМАНДА: Новый,\n абзац. Дальше"
        #expect(VoiceCommandParser.render(raw) { $0 } == "Заголовок.\n\nДальше")
    }

    @Test func formatsOrdinaryTextBeforeApplyingCase() {
        let raw = "начало команда всё заглавными айфон команда обычный регистр конец"
        let rendered = VoiceCommandParser.render(raw) { text in
            text.replacingOccurrences(of: "айфон", with: "iPhone")
        }
        #expect(rendered == "начало IPHONE конец")
    }

    @Test func preservesUnknownAndLiteralPhrases() {
        let raw = "Напиши слова новый абзац, команда напиши письмо и «команда удали последнее предложение»"
        #expect(VoiceCommandParser.render(raw) { $0 } == raw)
        #expect(VoiceCommandParser.render("Скажи буквально команда новый абзац тут") { $0 } == "Скажи команда новый абзац тут")
        #expect(VoiceCommandParser.render("Скажи буквально команда тут") { $0 } == "Скажи команда тут")
        #expect(VoiceCommandParser.render("`команда новый абзац`") { $0 } == "`команда новый абзац`")
    }

    @Test func emptyDraftAndEmptyListProduceNoText() {
        let raw = "команда удали последнее предложение команда верни команда начни список команда заверши список"
        #expect(VoiceCommandParser.render(raw) { $0 } == "")
    }

    @Test func deletePreservesEarlierSentencesAndHandlesAbbreviations() {
        let raw = "Бумага, скрепки и т. д. для офиса. Напомни завтра. команда удали последнее предложение"
        #expect(VoiceCommandParser.render(raw) { $0 } == "Бумага, скрепки и т. д. для офиса.")
        let onlySentence = "Бумага, скрепки и т. д. для офиса команда удали последнее предложение"
        #expect(VoiceCommandParser.render(onlySentence) { $0 } == "")
    }

    @Test func undoRestoresDeletedTextRestartAndCase() {
        #expect(VoiceCommandParser.render("Первое. Второе. команда удали последнее предложение команда верни") { $0 } == "Первое. Второе.")
        #expect(VoiceCommandParser.render("Черновик команда начать заново Заново") { $0 } == "Заново")
        #expect(VoiceCommandParser.render("Черновик команда начать заново команда верни") { $0 } == "Черновик")
        #expect(VoiceCommandParser.render("команда всё заглавными команда верни слово") { $0 } == "слово")
    }

    @Test func resolvesWeekdayPairsAndKeepsTheReplacementPreposition() {
        #expect(SelfCorrectionResolver.resolve("В пятницу, ой, в субботу начнём.") == "В субботу начнём.")
        #expect(SelfCorrectionResolver.resolve("Встреча в пятницу, ой, во вторник.") == "Встреча во вторник.")
        #expect(SelfCorrectionResolver.resolve("В пятницу или в субботу") == "В пятницу или в субботу")
        #expect(SelfCorrectionResolver.resolve("В пятницу, ой, в субботу, ой, в среду.") == "В пятницу, ой, в субботу, ой, в среду.")
    }

    @Test func resolvesOnlyMatchingColorForms() {
        #expect(SelfCorrectionResolver.resolve("На красной, нет, точнее синей карточке.") == "На синей карточке.")
        #expect(SelfCorrectionResolver.resolve("Выбираем зелёную, нет, точнее, синюю коробку.") == "Выбираем синюю коробку.")
        #expect(SelfCorrectionResolver.resolve("красной, нет, точнее синюю") == "красной, нет, точнее синюю")
        #expect(SelfCorrectionResolver.resolve("Красной, нет, точнее Синей") == "Красной, нет, точнее Синей")
    }

    @Test(arguments: [
        "Нет, я не согласен",
        "скажи точнее",
        "«в пятницу, ой, в субботу»",
        "`красной, нет, точнее синей`",
        "цвет = красной, нет, точнее синей",
        "на красной, нет, точнее синей улице",
        "5, нет, точнее 7",
        "• в пятницу, ой,\n• в субботу",
        "в пятницу, ой,\nв субботу",
        "в пятницу, ой, в {date}",
    ])
    func preservesProtectedText(_ raw: String) {
        #expect(SelfCorrectionResolver.resolve(raw) == raw)
    }
}
