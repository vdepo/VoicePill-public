import Foundation
import Testing
@testable import VoicePill

@Suite("Профили приложений")
struct ProfileRulesTests {
    @Test(arguments: [
        "com.google.antigravity",
        "com.mitchellh.ghostty",
        "com.todesktop.230313mzl4w4u92",
    ])
    func developmentApps(_ bundleID: String) {
        let context = AppContextResolver.resolve(bundleID: bundleID, enabled: true, fallbackStyle: .formal)
        #expect(context.profile == .ide)
        #expect(context.style == .informal)
    }

    @Test(arguments: ["ru.keepcoder.Telegram", "org.telegram.desktop", "org.telegram.TelegramDesktop"])
    func telegramVariants(_ bundleID: String) {
        let context = AppContextResolver.resolve(bundleID: bundleID, enabled: true, fallbackStyle: .formal)
        #expect(context.profile == .messenger)
        #expect(context.style == .informal)
    }

    @Test func explicitOptionsAreIndependentOfAutomaticCategory() {
        let explicit = AppProfileRule(period: true, smooth: false, privateMode: true, fillers: false)
        let rules = ["RU.Keepcoder.Telegram": explicit]
        let automatic = AppContextResolver.resolve(
            bundleID: " ru.keepcoder.telegram ", enabled: true, fallbackStyle: .formal, rules: rules
        )
        let manual = AppContextResolver.resolve(
            bundleID: "ru.keepcoder.telegram", enabled: false, fallbackStyle: .formal, rules: rules
        )
        #expect(automatic.rule == explicit)
        #expect(manual.rule == explicit)
        #expect(automatic.profile == .messenger)
        #expect(manual.profile == .general)
        #expect(manual.matchedCategory == nil)
        #expect(TextFormatter.format("Скоро буду", style: automatic.style, rule: automatic.rule) == "скоро буду.")
        #expect(TextFormatter.format("скоро буду", style: manual.style, rule: manual.rule) == "Скоро буду.")
    }

    @Test func inheritedStyleAndExplicitOptionsProduceDistinctResults() {
        let bundleRules = ["ru.keepcoder.telegram": AppProfileRule(capital: false, period: false)]
        let source = "Скоро буду."
        let telegram = AppContextResolver.resolve(
            bundleID: "ru.keepcoder.Telegram", enabled: true, fallbackStyle: .formal, rules: bundleRules
        )
        let antigravity = AppContextResolver.resolve(
            bundleID: "com.google.antigravity", enabled: true, fallbackStyle: .formal, rules: bundleRules
        )
        let notes = AppContextResolver.resolve(
            bundleID: "com.apple.Notes", enabled: true, fallbackStyle: .informal, rules: bundleRules
        )
        #expect(TextFormatter.format(source, style: telegram.style, rule: telegram.rule) == "скоро буду")
        #expect(TextFormatter.format(source, style: antigravity.style, rule: antigravity.rule) == "скоро буду")
        #expect(TextFormatter.format(source, style: notes.style, rule: notes.rule) == "Скоро буду.")
        #expect(TextFormatter.format("скоро буду.", style: .informal, rule: AppProfileRule(capital: true)) == "Скоро буду")
    }

    @Test func protectedFormatting() {
        let add = AppProfileRule(capital: true, period: true)
        let remove = AppProfileRule(capital: false, period: false)
        #expect(add.apply(to: "как дела?") == "Как дела?")
        #expect(remove.apply(to: "Как дела?") == "как дела?")
        #expect(remove.apply(to: "Страницы и т. д.") == "страницы и т. д.")
        #expect(remove.apply(to: "Приду позже…") == "приду позже…")
        #expect(add.apply(to: "https://example.com/AbC") == "https://example.com/AbC")
        #expect(add.apply(to: "alice@example.com") == "alice@example.com")
        #expect(add.apply(to: "example.com") == "example.com")
        #expect(add.apply(to: "read_me.swift") == "read_me.swift")
        #expect(add.apply(to: "macOS работает") == "macOS работает.")
        #expect(remove.apply(to: "API работает. iPhone проверен.") == "API работает. iPhone проверен")
        #expect(add.apply(to: "до н. э. в этом городе") == "До н. э. в этом городе.")
    }

    @Test func appReplacementsOverrideCategoryAndKeepOtherAliasesAndSnippets() {
        let entries = [
            SmartDictionaryEntry(triggers: ["название", "алиас"], replacement: "Category", scope: .ide),
            SmartDictionaryEntry(triggers: ["ссылка"], replacement: "https://example.com/AbC", mode: .snippet),
        ]
        let rule = AppProfileRule(capital: true, period: true, replacements: "название = MyApp")
        #expect(TextFormatter.format(
            "название. алиас. ссылка", style: .informal,
            smartDictionaryEntries: entries, profile: .ide, rule: rule
        ) == "MyApp. Category. https://example.com/AbC")
        #expect(TextFormatter.format(
            "название", style: .informal, smartDictionaryEntries: entries, profile: .ide,
            rule: AppProfileRule(dictionary: false, replacements: "название = MyApp")
        ) == "название")
    }

    @Test func explicitFalseSurvivesPersistence() throws {
        let data = Data(#"{"capital":false,"smooth":true}"#.utf8)
        let rule = try JSONDecoder().decode(AppProfileRule.self, from: data)
        #expect(rule == AppProfileRule(capital: false, smooth: true))
        let encoded = try JSONEncoder().encode(rule)
        #expect(try JSONDecoder().decode(AppProfileRule.self, from: encoded) == rule)
    }
}
