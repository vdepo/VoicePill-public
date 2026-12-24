import Testing
@testable import VoicePill

@Test func preparedPipeline() {
    let snippet = SmartDictionaryEntry(triggers: ["пример кода"], replacement: "let x = {date}", mode: .snippet)
    let template = SmartDictionaryEntry(triggers: ["моя вставка"], replacement: "Код {selection}", mode: .snippet, isTemplate: true)
    let input = "пример кода команда новый абзац моя вставка"
    let output = DictationTextPipeline.prepare(input, style: .formal, smartDictionaryEntries: [snippet, template], commands: true)
    #expect(output.preview.contains("let x = {date}"))
    #expect(output.preview.contains("‹Шаблон›"))
    #expect(!output.preview.contains("{selection}"))
    #expect(output.templates.count == 1)
    #expect(output.literalStart)
    for raw in ["тест", "в пятницу, ой, в субботу", "команда новый абзац", "JSON 🚀", "пример кода"] {
        let baseline = ParakeetEngine.postProcess(raw, style: .formal, smartDictionaryEntries: [snippet])
        #expect(DictationTextPipeline.prepare(raw, style: .formal, smartDictionaryEntries: [snippet]).preview == baseline)
    }
}

@Test("BH-09: reverting self-correction uses ordinary post-processing without SelfCorrectionResolver")
func revertingSelfCorrectionPreservesPostProcessing() {
    let dict = SmartDictionaryEntry(triggers: ["гит"], replacement: "git")
    let raw = "ну гит в пятницу, ой, в субботу"
    let corrected = DictationTextPipeline.prepare(
        raw,
        style: .formal,
        smartDictionaryEntries: [dict],
        removeFillerWords: true,
        corrections: true
    )
    let reverted = DictationTextPipeline.prepare(
        raw,
        style: .formal,
        smartDictionaryEntries: [dict],
        removeFillerWords: true,
        corrections: false
    )
    #expect(corrected.corrected)
    #expect(!reverted.corrected)
    #expect(reverted.preview.localizedCaseInsensitiveContains("git"))
    #expect(!reverted.preview.localizedCaseInsensitiveContains("ну"))
    #expect(reverted.preview.contains("пятницу"))
    #expect(reverted.preview.contains("субботу"))
}

@MainActor
@Test("BH-10: confirmTemplateDialog triggers onAbort only when confirmed and target/phase invalidated")
func templateDialogAbortCallback() {
    var aborted = 0
    #expect(AppState.confirmTemplateDialog(confirm: { false }, isStillValid: { false }, onAbort: { aborted += 1 }) == false)
    #expect(aborted == 0)

    #expect(AppState.confirmTemplateDialog(confirm: { true }, isStillValid: { false }, onAbort: { aborted += 1 }) == false)
    #expect(aborted == 1)

    #expect(AppState.confirmTemplateDialog(confirm: { true }, isStillValid: { true }, onAbort: { aborted += 1 }) == true)
    #expect(aborted == 1)
}
