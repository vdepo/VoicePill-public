import Foundation
import Testing
@testable import VoicePill

@Suite("Text Pipeline")
struct TextPipelineTests {

    // MARK: - FillerWordCleaner

    @Suite("FillerWordCleaner")
    struct FillerWordCleanerTests {
        @Test("Removes common Russian fillers and custom fillers")
        func removesCommonAndCustomFillers() {
            #expect(FillerWordCleaner.clean("Короче я пошёл домой") == "я пошёл домой")
            #expect(FillerWordCleaner.clean("сейчас короче, много дел") == "сейчас много дел")
            #expect(FillerWordCleaner.clean("я типа хотел сказать") == "я хотел сказать")
            #expect(FillerWordCleaner.clean("это как бы важно") == "это важно")
            #expect(FillerWordCleaner.clean("Вот, я пришёл") == "я пришёл")
            #expect(FillerWordCleaner.clean("ну вот я пришёл") == "я пришёл")

            let custom = """
            # комментарий
            этсамое, на самом дельце
            """
            #expect(
                FillerWordCleaner.clean("я, блин, пошел этсамое домой", customFillersText: custom)
                    == "я пошел домой"
            )
            #expect(
                FillerWordCleaner.clean("это на самом дельце важно", customFillersText: custom)
                    == "это важно"
            )
        }

        @Test("Protects homonyms and idiomatic phrases")
        func protectsHomonyms() {
            #expect(FillerWordCleaner.clean("два типа данных") == "два типа данных")
            #expect(FillerWordCleaner.clean("да ну брось") == "да ну брось")
            #expect(FillerWordCleaner.clean("короче, чем раньше") == "короче, чем раньше")
            #expect(FillerWordCleaner.clean("ну и ладно") == "ну и ладно")
            #expect(FillerWordCleaner.clean("как бы не забыть") == "как бы не забыть")
            #expect(FillerWordCleaner.clean("напиши в общем чате") == "напиши в общем чате")
            #expect(FillerWordCleaner.clean("в общем случае это работает") == "в общем случае это работает")
            #expect(FillerWordCleaner.clean("файл в общем доступе") == "файл в общем доступе")
            #expect(FillerWordCleaner.clean("В общем, я пошёл домой") == "я пошёл домой")
            #expect(FillerWordCleaner.clean("в общем я пошёл домой") == "я пошёл домой")
        }

        @Test("Regression: removes mid-sentence filler 'ну' in 'когда ну я пошел'")
        func removesMidSentenceNuRegression() {
            #expect(FillerWordCleaner.clean("когда ну я пошел") == "когда я пошел")
        }

        @Test("Handles empty, whitespace, emoji, and punctuation-only inputs safely")
        func handlesEdgeInputsSafely() {
            #expect(FillerWordCleaner.clean("") == "")
            #expect(FillerWordCleaner.clean("   \n\t  ") == "")
            #expect(FillerWordCleaner.clean("...,,,!!!") == "")
            #expect(FillerWordCleaner.clean("😀🔥") == "😀🔥")
        }
    }

    // MARK: - PunctuationFixer

    @Suite("PunctuationFixer")
    struct PunctuationFixerTests {
        @Test("Adds commas before adversative and subordinating conjunctions")
        func addsRussianCommas() {
            #expect(
                PunctuationFixer.fix("я хотел пойти но передумал")
                    == "я хотел пойти, но передумал"
            )
            #expect(
                PunctuationFixer.fix("я не пришел потому что заболел")
                    == "я не пришел, потому что заболел"
            )
            #expect(
                PunctuationFixer.fix("дом который построил Джек")
                    == "дом, который построил Джек"
            )
            #expect(
                PunctuationFixer.fix("человек с которым мы говорили")
                    == "человек, с которым мы говорили"
            )
        }

        @Test("Preserves already-punctuated text without duplicating commas")
        func preservesAlreadyPunctuatedText() {
            let input1 = "Я хотел пойти, но передумал."
            #expect(PunctuationFixer.fix(input1) == input1)

            let input2 = "Дом, который построил Джек."
            #expect(PunctuationFixer.fix(input2) == input2)
        }

        @Test("Avoids false commas in simple pronoun questions and letter enumerations")
        func avoidsFalseCommasInSimpleQuestionsAndLetterEnumerations() {
            #expect(PunctuationFixer.fix("Ты где был?") == "Ты где был?")
            #expect(PunctuationFixer.fix("Вы куда идёте?") == "Вы куда идёте?")
            #expect(PunctuationFixer.fix("Он откуда приехал?") == "Он откуда приехал?")
            #expect(PunctuationFixer.fix("Она почему молчит?") == "Она почему молчит?")
            #expect(PunctuationFixer.fix("Они зачем пришли?") == "Они зачем пришли?")
            #expect(PunctuationFixer.fix("Пункт а и б") == "Пункт а и б")
            #expect(PunctuationFixer.fix("Вариант а или б") == "Вариант а или б")
            #expect(PunctuationFixer.fix("Из точки а в точку б") == "Из точки а в точку б")
            // True subordinate & adversative clauses still get commas
            #expect(PunctuationFixer.fix("Я знаю где ты") == "Я знаю, где ты")
            #expect(PunctuationFixer.fix("Я хотел пойти а он отказался") == "Я хотел пойти, а он отказался")
        }

        @Test("Handles empty, whitespace, emoji, and punctuation-only inputs safely")
        func handlesEdgeInputsSafely() {
            #expect(PunctuationFixer.fix("") == "")
            #expect(PunctuationFixer.fix("   \n\t ") == "")
            #expect(PunctuationFixer.fix("😀👍") == "😀👍")
            #expect(PunctuationFixer.fix("...") == "...")
            #expect(PunctuationFixer.fix("!?") == "!?")
            _ = PunctuationFixer.fix("...,!?")
        }
    }

    // MARK: - EnglishDictionary & PhoneticEnglishMatcher

    @Suite("EnglishDictionary & PhoneticEnglishMatcher")
    struct EnglishAndPhoneticTests {
        @Test("Applies built-in RU->EN rules including inflected forms")
        func builtInRulesAndInflections() {
            #expect(EnglishDictionary.apply(to: "открой гитхаб") == "открой GitHub")
            #expect(EnglishDictionary.apply(to: "посмотри на гитхабе") == "посмотри на GitHub")
            #expect(EnglishDictionary.apply(to: "запусти докер") == "запусти Docker")
            #expect(EnglishDictionary.apply(to: "крутится в докере") == "крутится в Docker")
        }

        @Test("Regression: literal 'vprep0tok' in input or replacement target is never clobbered")
        func placeholderTokenLiteralSafety() {
            let inputResult = EnglishDictionary.apply(to: "маркер vprep0tok и гитхаб")
            #expect(inputResult == "маркер vprep0tok и GitHub")

            let customRuleResult = EnglishDictionary.apply(
                to: "маркер и гитхаб",
                customRulesText: "маркер -> vprep0tok"
            )
            #expect(customRuleResult == "vprep0tok и GitHub")
        }

        @Test("Regression: protects Russian phonetic homonyms from false EN replacement")
        func protectsPhoneticHomonyms() {
            #expect(PhoneticEnglishMatcher.apply(to: "решение суда") == "решение суда")
            #expect(EnglishDictionary.apply(to: "решение суда") == "решение суда")

            #expect(PhoneticEnglishMatcher.apply(to: "он слёг") == "он слёг")
            #expect(PhoneticEnglishMatcher.apply(to: "полезный злак") == "полезный злак")
            #expect(EnglishDictionary.apply(to: "полезный злак") == "полезный злак")

            #expect(PhoneticEnglishMatcher.apply(to: "пять телеграмм") == "пять телеграмм")
            #expect(PhoneticEnglishMatcher.apply(to: "пять телеграмм") == "пять телеграмм")
            #expect(PhoneticEnglishMatcher.apply(to: "телеграмме") == "телеграмме")

            #expect(PhoneticEnglishMatcher.apply(to: "весь код") == "весь код")
            #expect(EnglishDictionary.apply(to: "весь код") == "весь код")

            #expect(PhoneticEnglishMatcher.apply(to: "система") == "система")
            #expect(EnglishDictionary.apply(to: "система") == "система")
            #expect(EnglishDictionary.apply(to: "системы и в системе работает") == "системы и в системе работает")
            #expect(EnglishDictionary.apply(to: "решение сапора и сетинга") == "решение сапора и сетинга")
            #expect(EnglishDictionary.apply(to: "перезапусти системд и систем ди") == "перезапусти systemd и systemd")
        }

        @Test("Phonetic key normalization and bounded Levenshtein basics")
        func phoneticKeyAndLevenshteinBasics() {
            #expect(
                PhoneticEnglishMatcher.phoneticKey("доккер")
                    == PhoneticEnglishMatcher.phoneticKey("докер")
            )
            #expect(
                PhoneticEnglishMatcher.phoneticKey("тэст-фотка")
                    == PhoneticEnglishMatcher.phoneticKey("тествьотка")
            )
            #expect(PhoneticEnglishMatcher.levenshtein("abc", "abc", maxDistance: 2) == 0)
            #expect(PhoneticEnglishMatcher.levenshtein("abc", "abd", maxDistance: 2) == 1)
            #expect(PhoneticEnglishMatcher.levenshtein("abc", "xyz", maxDistance: 1) == 2)
        }
    }

    // MARK: - SmartDictionary

    @Suite("SmartDictionary")
    struct SmartDictionaryTests {
        @Test("Regression: profile-specific entry overrides .all on exact and inflected/phonetic matches")
        func profileOverridePrecedence() {
            let entries = [
                SmartDictionaryEntry(
                    triggers: ["дискорд"],
                    replacement: "DiscordAll",
                    mode: .replacement,
                    scope: .all
                ),
                SmartDictionaryEntry(
                    triggers: ["дискорд"],
                    replacement: "DiscordIDE",
                    mode: .replacement,
                    scope: .ide
                ),
            ]

            #expect(
                SmartDictionary.applyReplacements(to: "дискорд", entries: entries, profile: .ide)
                    == "DiscordIDE"
            )
            #expect(
                SmartDictionary.applyReplacements(to: "в дискорде", entries: entries, profile: .ide)
                    == "в DiscordIDE"
            )
            #expect(
                SmartDictionary.applyReplacements(to: "в дискорде", entries: entries, profile: .general)
                    == "в DiscordAll"
            )
        }

        @Test("Regression: user replacement target is protected from PhoneticEnglishMatcher re-replacement")
        func userReplacementTargetProtected() {
            let entries = [
                SmartDictionaryEntry(
                    triggers: ["гугл драйв"],
                    replacement: "Гугл Диск",
                    mode: .replacement,
                    scope: .all
                )
            ]

            let result = SmartDictionary.applyReplacements(
                to: "открой гугл драйв",
                entries: entries,
                profile: .general
            )
            #expect(result == "открой Гугл Диск")
        }

        @Test("Extracts and restores snippets verbatim and avoids placeholder collisions")
        func snippetExtractionAndPlaceholderCollision() {
            let snippet = SmartDictionaryEntry(
                triggers: ["моя почта"],
                replacement: "User@Example.com\nvpsnip0tok vpsnip1tok",
                mode: .snippet,
                scope: .all
            )

            let formatted = TextFormatter.format(
                "напиши на моя почта vpsnip0tok и vpsnip1tok.",
                style: .informal,
                smartDictionaryEntries: [snippet]
            )
            #expect(
                formatted == "напиши на User@Example.com\nvpsnip0tok vpsnip1tok vpsnip0tok и vpsnip1tok"
            )
        }

        @Test("parseTriggers, migrateFromLegacyText, upsertQuickCorrection, and JSON round-trip")
        func dictionaryHelpersAndRoundTrip() throws {
            let parsed = SmartDictionary.parseTriggers("  гит , ГИТ , гит   хаб , , ")
            #expect(parsed == ["гит", "гит хаб"])

            let legacy = """
            # comment
            слово = Word
            фраза один, фраза два -> Русская Цель
            невалидная строка
            """
            let migrated = SmartDictionary.migrateFromLegacyText(legacy)
            #expect(migrated.count == 2)
            #expect(migrated[0].triggers == ["слово"])
            #expect(migrated[0].replacement == "Word")
            #expect(migrated[0].boostAcoustically == true)
            #expect(migrated[1].triggers == ["фраза один", "фраза два"])
            #expect(migrated[1].replacement == "Русская Цель")
            #expect(migrated[1].boostAcoustically == false)

            #expect(SmartDictionary.upsertQuickCorrection(entries: migrated, source: " ", target: "X") == nil)
            #expect(SmartDictionary.upsertQuickCorrection(entries: migrated, source: "a", target: " ") == nil)

            let merged = try #require(
                SmartDictionary.upsertQuickCorrection(entries: migrated, source: "слова, СЛОВО", target: "word")
            )
            #expect(merged.count == 2)
            #expect(merged[0].triggers == ["слово", "слова"])

            let added = try #require(
                SmartDictionary.upsertQuickCorrection(entries: merged, source: "кубер", target: "Kubernetes")
            )
            #expect(added.count == 3)
            #expect(added[2].replacement == "Kubernetes")
            #expect(added[2].boostAcoustically == true)

            let json = try SmartDictionary.encodeEntriesJSON(added)
            let decoded = try SmartDictionary.decodeEntriesJSON(json)
            #expect(decoded == added)
        }
    }

    // MARK: - TextFormatter

    @Suite("TextFormatter")
    struct TextFormatterTests {
        @Test("Applies formal vs informal casing, trailing period removal, and ellipsis preservation")
        func formalVsInformal() {
            #expect(
                TextFormatter.format("привет. как дела? отлично!", style: .formal)
                    == "Привет. Как дела? Отлично!"
            )
            #expect(
                TextFormatter.format("Привет мир.", style: .informal)
                    == "привет мир"
            )
            #expect(
                TextFormatter.format("Привет...", style: .informal)
                    == "привет..."
            )
        }

        @Test("Regression: quoted URL keeps lowercase in formal style")
        func quotedURLPreservedInFormal() {
            #expect(
                TextFormatter.format("\"https://example.com\"", style: .formal)
                    == "\"https://example.com\""
            )
        }

        @Test("Regression: spaced abbreviations keep trailing period in informal style")
        func spacedAbbreviationsKeepPeriodInInformal() {
            #expect(TextFormatter.format("до н. э.", style: .informal) == "до н. э.")
            #expect(TextFormatter.format("и т. е.", style: .informal) == "и т. е.")
        }

        @Test("Preserves brand camelCase and handles empty, whitespace, and emoji safely")
        func brandCamelCaseAndEdgeInputs() {
            #expect(
                TextFormatter.format("macOS работает отлично. iPhone тоже", style: .formal)
                    == "macOS работает отлично. iPhone тоже"
            )
            #expect(TextFormatter.format("", style: .formal) == "")
            #expect(TextFormatter.format("   \n\t ", style: .informal) == "")
            #expect(TextFormatter.format("😀🔥", style: .formal) == "😀🔥")
            #expect(TextFormatter.format("😀🔥", style: .informal) == "😀🔥")
        }
    }
}
