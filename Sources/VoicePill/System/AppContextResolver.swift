import Foundation

struct AppProfileRule: Codable, Equatable, Sendable {
    var capital: Bool?
    var period: Bool?
    var smooth: Bool?
    var privateMode: Bool?
    var fillers: Bool?
    var dictionary: Bool?
    var replacements: String?

    func apply(to text: String) -> String {
        TextFormatter.applyProfileFormatting(to: text, capital: capital, period: period)
    }

    func dictionaryEntries(over entries: [SmartDictionaryEntry]) -> [SmartDictionaryEntry] {
        guard dictionary != false else { return [] }
        guard let replacements, !replacements.isEmpty else { return entries }

        let appEntries = SmartDictionary.migrateFromLegacyText(replacements)
        let appTriggers = Set(appEntries.flatMap(\.triggers).map { $0.localizedLowercase })
        guard !appTriggers.isEmpty else { return entries }

        // Let app rules replace individual triggers while keeping unrelated aliases and snippets.
        let inheritedEntries = entries.compactMap { entry -> SmartDictionaryEntry? in
            var inherited = entry
            inherited.triggers.removeAll { appTriggers.contains($0.localizedLowercase) }
            return inherited.triggers.isEmpty ? nil : inherited
        }
        return inheritedEntries + appEntries
    }
}

/// Результат определения контекста активного приложения.
struct AppContextResolution: Equatable, Sendable {
    let style: TextStyle
    let profile: AppContextProfile
    let matchedCategory: String?
    let rule: AppProfileRule

    init(style: TextStyle, profile: AppContextProfile, matchedCategory: String?, rule: AppProfileRule = .init()) {
        self.style = style
        self.profile = profile
        self.matchedCategory = matchedCategory
        self.rule = rule
    }
}

/// Определяет стиль форматирования и профиль словаря по `bundleIdentifier` активного приложения.
enum AppContextResolver {
    private static let ideBundleIDs: Set<String> = [
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.apple.terminal"
    ]

    private static let ideTokens = [
        "xcode", "vscode", "cursor", "windsurf",
        "jetbrains", "intellij", "pycharm", "webstorm", "goland", "clion", "rider",
        "antigravity", "zed", "sublimetext", "iterm", "warp", "ghostty", "alacritty", "kitty", "nova"
    ]

    private static let messengerTokens = [
        "telegram", "whatsapp", "slack", "discord", "mobilesms",
        "signal", "viber", "mattermost", "teams", "zoom", "skype"
    ]

    private static let formalBundleIDs: Set<String> = [
        "com.apple.mail",
        "com.microsoft.outlook",
        "notion.id",
        "com.apple.iwork.pages",
        "com.microsoft.word",
        "md.obsidian",
        "com.apple.notes"
    ]

    static func normalizeBundleID(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func resolve(
        bundleID: String?,
        enabled: Bool,
        fallbackStyle: TextStyle,
        fallbackProfile: AppContextProfile = .general,
        rules: [String: AppProfileRule] = [:]
    ) -> AppContextResolution {
        guard let id = bundleID.map(normalizeBundleID), !id.isEmpty else {
            return AppContextResolution(style: fallbackStyle, profile: fallbackProfile, matchedCategory: nil)
        }

        let rule = rules[id]
            ?? rules.first(where: { normalizeBundleID($0.key) == id })?.value
            ?? .init()
        guard enabled else {
            return AppContextResolution(style: fallbackStyle, profile: fallbackProfile, matchedCategory: nil, rule: rule)
        }

        if ideBundleIDs.contains(id) || ideTokens.contains(where: { id.contains($0) }) {
            return AppContextResolution(style: .informal, profile: .ide, matchedCategory: "IDE / Dev", rule: rule)
        }

        if messengerTokens.contains(where: { id.contains($0) }) {
            return AppContextResolution(style: .informal, profile: .messenger, matchedCategory: "Мессенджер", rule: rule)
        }

        if formalBundleIDs.contains(id) {
            return AppContextResolution(style: .formal, profile: .general, matchedCategory: "Почта / Документы", rule: rule)
        }

        return AppContextResolution(style: fallbackStyle, profile: fallbackProfile, matchedCategory: nil, rule: rule)
    }

    /// Умная стыковка вставляемого текста с 1–2 символами перед курсором.
    /// - Добавляет ведущий пробел, если перед курсором буква/цифра/знак препинания (не пробел/перенос/открывающая скобка).
    /// - Понижает первую заглавную букву в середине предложения (после запятой/дефиса/буквы),
    ///   не трогая аббревиатуры (2+ заглавные подряд, например `API`, `PR`, `iOS`).
    static func adjustTextForCursor(_ text: String, preceding: String?) -> String {
        guard !text.isEmpty, let preceding, let lastChar = preceding.last else {
            return text
        }

        var result = text

        // 1. Понижение регистра в середине предложения
        let midSentenceTriggers: Set<Character> = [",", ";", ":", "-", "—", "–"]
        let isMidSentence = midSentenceTriggers.contains(lastChar)
            || lastChar.isLetter
            || lastChar.isNumber
            || (lastChar == " " && preceding.dropLast().last.map { midSentenceTriggers.contains($0) || $0.isLetter || $0.isNumber } == true)

        if isMidSentence, let first = result.first, first.isUppercase {
            let secondIsUpper = result.dropFirst().first?.isUppercase ?? false
            if !secondIsUpper {
                result = first.lowercased() + result.dropFirst()
            }
        }

        // 2. Ведущий пробел, если текст идёт вплотную
        let noSpaceAfter: Set<Character> = [" ", "\t", "\n", "\r", "(", "[", "{", "«", "\"", "'", "/", "—", "–", "-"]
        if !noSpaceAfter.contains(lastChar) && !result.hasPrefix(" ") {
            let punctuationStarts: Set<Character> = [".", ",", "!", "?", ":", ";", ")", "]", "}", "»"]
            if let first = result.first, !punctuationStarts.contains(first) {
                result = " " + result
            }
        }

        return result
    }
}
