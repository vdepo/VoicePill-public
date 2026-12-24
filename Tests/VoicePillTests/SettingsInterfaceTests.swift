import Foundation
import Testing
@testable import VoicePill

@MainActor struct SettingsInterfaceTests {
    @Test func dictionaryPreviewUsesOnlyExamplesAndRespectsScope() throws {
        let template = SmartDictionaryEntry(triggers: ["пример", "демо"],
            replacement: "🌐 {selection} и {clipboard}", mode: .snippet, isTemplate: true)
        let replacement = SmartDictionaryEntry(triggers: ["привет"], replacement: "Hello", scope: .ide)
        let rules = [template, replacement]
        #expect(DictionaryDemo.evaluate("демо", entries: rules, profile: .general) == "🌐 Пример выделения и Пример буфера")
        #expect(DictionaryDemo.evaluate("привет", entries: rules, profile: .general) == "привет")
        #expect(DictionaryDemo.evaluate("привет", entries: rules, profile: .ide) == "Hello")
        let long = String(repeating: "код🌐 ", count: 620)
        #expect(String(DictionaryDemo.highlighted(long, original: "пример").characters) == long)
        let old = try SmartDictionary.decodeEntriesJSON(Data(#"[{"triggers":["пример"],"replacement":"{selection}"}]"#.utf8))
        #expect(old.first?.isTemplate == false)
    }

    @Test func conflictsOnlyAcrossOverlappingActiveScopesAndEditIsADraft() {
        let a = SmartDictionaryEntry(triggers: ["тест"], replacement: "IDE", scope: .ide)
        let b = SmartDictionaryEntry(triggers: ["Тест"], replacement: "Chat", scope: .messenger)
        var c = SmartDictionaryEntry(triggers: ["тест"], replacement: "All")
        #expect(DictionaryDemo.conflicts(in: [a,b]).isEmpty)
        #expect(DictionaryDemo.conflicts(in: [a,b,c]) == Set([a.id,b.id,c.id]))
        c.isEnabled = false
        #expect(DictionaryDemo.conflicts(in: [a,b,c]).isEmpty)
        let model = DictionaryEditorModel()
        model.beginEdit(b)
        model.activeForm?.replacementText = "Изменено"
        model.closeForm()
        model.beginEdit(b)
        #expect(model.activeForm?.replacementText == "Chat")
    }

    @Test func changingHistorySelectionClearsManualFragment() {
        let model = HistoryFilterModel()
        model.selectedID = UUID()
        model.fragment = "тест"
        model.selectedID = UUID()
        #expect(model.fragment == nil)
    }
    @Test func searchAndPersistenceUseOnlyTheSection() throws {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let nav = SettingsNavigationModel(defaults: store)
        #expect(nav.selectedSection == .general)
        #expect(SettingsTarget.matches("  ").isEmpty)
        #expect(SettingsTarget.matches("БЭКАП") == [.backup])
        #expect(SettingsTarget.matches("живой аним") == [.live])
        #expect(SettingsTarget.matches("абракадабра").isEmpty)
        nav.query = "пробный поиск"
        nav.open(.notices)
        #expect(nav.selectedSection == .modelsAndDictation && nav.destination == .notices)
        #expect(nav.query.isEmpty)
        let reopened = SettingsNavigationModel(defaults: store)
        #expect(reopened.selectedSection == .modelsAndDictation && reopened.destination == nil)
        #expect(reopened.query.isEmpty)
    }

    @Test func knownShortcutPairsAreDistinctAndSpoken() {
        let check = ShortcutWarning(systemKeys: { [] })
        for preset in HotkeyPreset.allCases {
            for repeatKey in RepeatKey.allCases {
                #expect(!check.rejects(preset, repeatKey: repeatKey))
                #expect(!preset.spoken.isEmpty && !repeatKey.spoken.isEmpty)
            }
        }
    }
    @Test func systemConflictRejectsOnlyChosenAction() throws {
        let reserved = try #require(ShortcutChord(HotkeyPreset.controlSpace))
        let repeatKey = try #require(ShortcutChord(RepeatKey.controlCommandShiftF6))
        let check = ShortcutWarning(systemKeys: { [reserved, repeatKey] })
        #expect(check.rejects(.controlSpace, repeatKey: .off))
        #expect(check.refusal != nil)
        #expect(!check.rejects(.optionSpace, repeatKey: .controlCommandShiftF6))
        #expect(check.refusal == nil)
        #expect(check.rejects(.optionSpace, repeatKey: .controlCommandShiftF6, changingRepeat: true))
        #expect(!check.rejects(.controlSpace, repeatKey: .off, changingRepeat: true))
    }

    @Test func privateModeBlocksRepeatWithoutDeletingEarlierItems() {
        var recent = RecentDictations()
        recent.record(id: UUID(), text: "Синтетическая фраза", source: .microphone, isPrivate: false, partial: false)
        #expect(!recent.canOfferRepeat(whilePrivate: true, idle: true, keyboardLocked: false))
        #expect(!recent.canOfferRepeat(whilePrivate: false, idle: false, keyboardLocked: false))
        #expect(!recent.canOfferRepeat(whilePrivate: false, idle: true, keyboardLocked: true))
        #expect(recent.canOfferRepeat(whilePrivate: false, idle: true, keyboardLocked: false))
    }
}
