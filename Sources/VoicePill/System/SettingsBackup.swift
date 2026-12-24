import Foundation

enum SettingsBackupError: LocalizedError, Equatable {
    case unsupportedSchemaVersion(Int)

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            return "Неподдерживаемая версия формата настроек (schemaVersion: \(version))."
        }
    }
}

struct VoicePillSettingsBackup: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var exportedAt: String? = nil
    var textStyle: String?
    var autoTelegramStyle: Bool? = nil
    var autoIDEMode: Bool? = nil
    var englishWordsEnabled: Bool? = nil
    var customEnglishDictionary: String?
    var smartDictionaryEntries: [SmartDictionaryEntry]?
    var vocabularyBoostingEnabled: Bool?
    var removeFillerWords: Bool?
    var customFillerWords: String?
    var smoothPasteEnabled: Bool?
    var fixRussianPunctuation: Bool?
    var soundEffectsEnabled: Bool?
    var startSoundVolume: Double?
    var stopSoundVolume: Double?
    var inputHealthEnabled: Bool?
    var autoDuckMedia: Bool?
    var overlayPosition: String?
    var hotkeyPreset: String?
    var hotkeyMode: String?
    var selectedDeviceUID: String?
    var showLiveTranscript: Bool?
    var animateLiveText: Bool?
    var showInDock: Bool?
    var selectedASRModel: String?
    var appAwareEnabled: Bool?
    var appRules: [String: AppProfileRule]?
    var autoStopOnSilenceEnabled: Bool?
    var appTheme: String?
    var winterThemeEnabled: Bool?
    var accentTheme: String?
    var glassStyle: String?
    var glassIntensity: Double?
    var overlayPreferences: OverlayPreferences?
    var pillAppearance: PillAppearance?
    var discardedSmartDictionaryEntriesCount: Int = 0

    static let currentSchemaVersion = 3

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    private struct LossyDecodableEntry: Decodable {
        let value: SmartDictionaryEntry?
        init(from decoder: Decoder) {
            self.value = try? SmartDictionaryEntry(from: decoder)
        }
    }

    init(
        schemaVersion: Int,
        exportedAt: String? = nil,
        textStyle: String? = nil,
        autoTelegramStyle: Bool? = nil,
        autoIDEMode: Bool? = nil,
        englishWordsEnabled: Bool? = nil,
        customEnglishDictionary: String? = nil,
        smartDictionaryEntries: [SmartDictionaryEntry]? = nil,
        vocabularyBoostingEnabled: Bool? = nil,
        removeFillerWords: Bool? = nil,
        customFillerWords: String? = nil,
        smoothPasteEnabled: Bool? = nil,
        fixRussianPunctuation: Bool? = nil,
        soundEffectsEnabled: Bool? = nil,
        startSoundVolume: Double? = nil,
        stopSoundVolume: Double? = nil,
        inputHealthEnabled: Bool? = nil,
        autoDuckMedia: Bool? = nil,
        overlayPosition: String? = nil,
        hotkeyPreset: String? = nil,
        hotkeyMode: String? = nil,
        selectedDeviceUID: String? = nil,
        showLiveTranscript: Bool? = nil,
        animateLiveText: Bool? = nil,
        showInDock: Bool? = nil,
        selectedASRModel: String? = nil,
        appAwareEnabled: Bool? = nil,
        appRules: [String: AppProfileRule]? = nil,
        autoStopOnSilenceEnabled: Bool? = nil,
        appTheme: String? = nil,
        winterThemeEnabled: Bool? = nil,
        accentTheme: String? = nil,
        glassStyle: String? = nil,
        glassIntensity: Double? = nil,
        overlayPreferences: OverlayPreferences? = nil,
        pillAppearance: PillAppearance? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.textStyle = textStyle
        self.autoTelegramStyle = autoTelegramStyle
        self.autoIDEMode = autoIDEMode
        self.englishWordsEnabled = englishWordsEnabled
        self.customEnglishDictionary = customEnglishDictionary
        self.smartDictionaryEntries = smartDictionaryEntries
        self.vocabularyBoostingEnabled = vocabularyBoostingEnabled
        self.removeFillerWords = removeFillerWords
        self.customFillerWords = customFillerWords
        self.smoothPasteEnabled = smoothPasteEnabled
        self.fixRussianPunctuation = fixRussianPunctuation
        self.soundEffectsEnabled = soundEffectsEnabled
        self.startSoundVolume = startSoundVolume
        self.stopSoundVolume = stopSoundVolume
        self.inputHealthEnabled = inputHealthEnabled
        self.autoDuckMedia = autoDuckMedia
        self.overlayPosition = overlayPosition
        self.hotkeyPreset = hotkeyPreset
        self.hotkeyMode = hotkeyMode
        self.selectedDeviceUID = selectedDeviceUID
        self.showLiveTranscript = showLiveTranscript
        self.animateLiveText = animateLiveText
        self.showInDock = showInDock
        self.selectedASRModel = selectedASRModel
        self.appAwareEnabled = appAwareEnabled
        self.appRules = appRules
        self.autoStopOnSilenceEnabled = autoStopOnSilenceEnabled
        self.appTheme = appTheme
        self.winterThemeEnabled = winterThemeEnabled
        self.accentTheme = accentTheme
        self.glassStyle = glassStyle
        self.glassIntensity = glassIntensity
        self.overlayPreferences = overlayPreferences
        self.pillAppearance = pillAppearance
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.exportedAt = try? container.decodeIfPresent(String.self, forKey: .exportedAt)
        self.textStyle = try? container.decodeIfPresent(String.self, forKey: .textStyle)
        self.autoTelegramStyle = try? container.decodeIfPresent(Bool.self, forKey: .autoTelegramStyle)
        self.autoIDEMode = try? container.decodeIfPresent(Bool.self, forKey: .autoIDEMode)
        self.englishWordsEnabled = try? container.decodeIfPresent(Bool.self, forKey: .englishWordsEnabled)
        self.customEnglishDictionary = try? container.decodeIfPresent(String.self, forKey: .customEnglishDictionary)
        if let lossyEntries = try? container.decodeIfPresent([LossyDecodableEntry].self, forKey: .smartDictionaryEntries) {
            let decoded = lossyEntries.compactMap(\.value)
            let discarded = lossyEntries.count - decoded.count
            self.discardedSmartDictionaryEntriesCount = discarded
            if decoded.isEmpty && discarded > 0 {
                self.smartDictionaryEntries = nil
            } else {
                self.smartDictionaryEntries = decoded
            }
        } else {
            self.smartDictionaryEntries = nil
            if (try? container.decodeNil(forKey: .smartDictionaryEntries)) == false {
                self.discardedSmartDictionaryEntriesCount = 1
            }
        }
        self.vocabularyBoostingEnabled = try? container.decodeIfPresent(Bool.self, forKey: .vocabularyBoostingEnabled)
        self.removeFillerWords = try? container.decodeIfPresent(Bool.self, forKey: .removeFillerWords)
        self.customFillerWords = try? container.decodeIfPresent(String.self, forKey: .customFillerWords)
        self.smoothPasteEnabled = try? container.decodeIfPresent(Bool.self, forKey: .smoothPasteEnabled)
        self.fixRussianPunctuation = try? container.decodeIfPresent(Bool.self, forKey: .fixRussianPunctuation)
        self.soundEffectsEnabled = try? container.decodeIfPresent(Bool.self, forKey: .soundEffectsEnabled)
        self.startSoundVolume = try? container.decodeIfPresent(Double.self, forKey: .startSoundVolume)
        self.stopSoundVolume = try? container.decodeIfPresent(Double.self, forKey: .stopSoundVolume)
        self.inputHealthEnabled = try? container.decodeIfPresent(Bool.self, forKey: .inputHealthEnabled)
        self.autoDuckMedia = try? container.decodeIfPresent(Bool.self, forKey: .autoDuckMedia)
        self.overlayPosition = try? container.decodeIfPresent(String.self, forKey: .overlayPosition)
        self.hotkeyPreset = try? container.decodeIfPresent(String.self, forKey: .hotkeyPreset)
        self.hotkeyMode = try? container.decodeIfPresent(String.self, forKey: .hotkeyMode)
        self.selectedDeviceUID = try? container.decodeIfPresent(String.self, forKey: .selectedDeviceUID)
        self.showLiveTranscript = try? container.decodeIfPresent(Bool.self, forKey: .showLiveTranscript)
        self.animateLiveText = try? container.decodeIfPresent(Bool.self, forKey: .animateLiveText)
        self.showInDock = try? container.decodeIfPresent(Bool.self, forKey: .showInDock)
        self.selectedASRModel = try? container.decodeIfPresent(String.self, forKey: .selectedASRModel)
        self.appRules = try? container.decodeIfPresent([String: AppProfileRule].self, forKey: .appRules)
        self.appAwareEnabled = try? container.decodeIfPresent(Bool.self, forKey: .appAwareEnabled)
        self.autoStopOnSilenceEnabled = try? container.decodeIfPresent(Bool.self, forKey: .autoStopOnSilenceEnabled)
        self.appTheme = try? container.decodeIfPresent(String.self, forKey: .appTheme)
        self.winterThemeEnabled = try? container.decodeIfPresent(Bool.self, forKey: .winterThemeEnabled)
        self.accentTheme = try? container.decodeIfPresent(String.self, forKey: .accentTheme)
        self.glassStyle = try? container.decodeIfPresent(String.self, forKey: .glassStyle)
        self.pillAppearance = try? container.decodeIfPresent(PillAppearance.self, forKey: .pillAppearance)
        self.overlayPreferences = try? container.decodeIfPresent(OverlayPreferences.self, forKey: .overlayPreferences)
        self.glassIntensity = try? container.decodeIfPresent(Double.self, forKey: .glassIntensity)
    }

    /// nil means keep the current dictionary; [] is an explicitly empty backup.
    func dictionaryReplacement() -> (entries: [SmartDictionaryEntry]?, emptyCount: Int) {
        if let entries = smartDictionaryEntries {
            let valid = entries.filter { entry in
                !entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && entry.triggers.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
            return (entries.isEmpty || !valid.isEmpty ? valid : nil, entries.count - valid.count)
        }
        guard discardedSmartDictionaryEntriesCount == 0,
              let legacy = customEnglishDictionary, !legacy.isEmpty else { return (nil, 0) }
        let migrated = SmartDictionary.migrateFromLegacyText(legacy)
        return (migrated.isEmpty ? nil : migrated, 0)
    }

    func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decodeJSON(_ data: Data) throws -> VoicePillSettingsBackup {
        let decoder = JSONDecoder()
        let header = try decoder.decode(SchemaHeader.self, from: data)
        guard (1...currentSchemaVersion).contains(header.schemaVersion) else {
            throw SettingsBackupError.unsupportedSchemaVersion(header.schemaVersion)
        }
        return try decoder.decode(VoicePillSettingsBackup.self, from: data)
    }
}
