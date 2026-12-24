import Foundation
import SwiftUI

@MainActor
final class SettingsStore: ObservableObject {
    enum Keys {
        static let selectedASRModel = ModelStore.selectedASRModelKey
        static let lowercaseEnabled = "lowercaseEnabled"
        static let textStyle = "textStyle"
        static let appAwareEnabled = "appAwareEnabled"
        static let autoStopOnSilenceEnabled = "autoStopOnSilenceEnabled"
        static let autoStopSilenceSeconds = "autoStopSilenceSeconds"
        static let customEnglishDictionary = "customEnglishDictionary"
        static let smartDictionaryEntries = "smartDictionaryEntries"
        static let smartDictionaryEntriesBackup = "smartDictionaryEntries.corruptedBackup"
        static let removeFillerWords = "removeFillerWords"
        static let customFillerWords = "customFillerWords"
        static let soundEffectsEnabled = "soundEffectsEnabled"
        static let startSoundVolume = "startSoundVolume"
        static let stopSoundVolume = "stopSoundVolume"
        static let autoDuckMedia = "autoDuckMedia"
        static let smoothPasteEnabled = "smoothPasteEnabled"
        static let fixRussianPunctuation = "fixRussianPunctuation"
        static let overlayPosition = "overlayPosition"
        static let hotkeyPreset = "hotkeyPreset"
        static let hotkeyMode = "hotkeyMode"
        static let selectedDeviceUID = "selectedDeviceUID"
        static let showLiveTranscript = "showLiveTranscript"
        static let animateLiveText = "animateLiveText"
        static let showInDock = "showInDock"
        static let appTheme = "appTheme"
        static let winterThemeEnabled = "winterThemeEnabled"
        static let accentTheme = "accentTheme"
        static let glassStyle = "glassStyle"
        static let glassIntensity = "glassIntensity"
        static let appRules = "appRules"
        static let learnEdits = "learnEdits"
        static let commands = "commands"
        static let selfCorrections = "selfCorrections"
        static let inputHealth = "inputHealth"
        static let privateMode = "privateMode"
        static let repeatKey = "repeatKey"
    }

    static let smartDictionaryBackupKey = Keys.smartDictionaryEntriesBackup

    static func loadSmartDictionaryEntries(
        from defaults: UserDefaults,
        key: String = Keys.smartDictionaryEntries,
        backupKey: String = smartDictionaryBackupKey
    ) -> [SmartDictionaryEntry] {
        if let rawDictData = defaults.data(forKey: key) {
            if let decoded = try? SmartDictionary.decodeEntriesJSON(rawDictData) {
                return decoded
            }
            defaults.set(rawDictData, forKey: backupKey)
            NSLog("[VoicePill] Failed to decode smartDictionaryEntries; backed up raw UserDefaults data to \(backupKey)")
            return []
        }
        let legacy = defaults.string(forKey: Keys.customEnglishDictionary) ?? ""
        let migrated = SmartDictionary.migrateFromLegacyText(legacy)
        if let encoded = try? SmartDictionary.encodeEntriesJSON(migrated) {
            defaults.set(encoded, forKey: key)
        }
        return migrated
    }

    let settingsModel: SettingsModel
    private let defaults: UserDefaults
    private var smartDictionaryEncodeGeneration: UInt64 = 0
    private var appRulesEncodeGeneration: UInt64 = 0

    var onOverlayPreferencesChanged: ((OverlayPreferences) -> Void)?
    var onLearnEditsChanged: ((Bool) -> Void)?
    var onSmartDictionaryChanged: (([SmartDictionaryEntry]) -> Void)?
    var onAutoDuckMediaChanged: ((Bool) -> Void)?
    var onOverlayPositionChanged: ((OverlayPosition) -> Void)?
    var onHotkeyPresetChanged: ((HotkeyPreset) -> Void)?
    var onHotkeyModeChanged: ((HotkeyMode) -> Void)?
    var onShowLiveTranscriptChanged: ((Bool) -> Void)?
    var onShowInDockChanged: ((Bool) -> Void)?
    var onAppThemeChanged: ((AppTheme) -> Void)?
    var onPrivateModeChanged: ((Bool) -> Void)?
    var onRepeatKeyChanged: ((RepeatKey) -> Void)?

    @Published var pillAppearance = PillAppearance.load() {
        didSet { pillAppearance.save() }
    }

    @Published var overlayPreferences = OverlayPreferences.load() {
        didSet {
            overlayPreferences.save()
            onOverlayPreferencesChanged?(overlayPreferences)
        }
    }

    @Published var textStyle: TextStyle {
        didSet {
            defaults.set(textStyle.rawValue, forKey: Keys.textStyle)
        }
    }

    @Published var appRules: [String: AppProfileRule] {
        didSet {
            appRulesEncodeGeneration &+= 1
            let generation = appRulesEncodeGeneration
            let snapshot = appRules
            Task.detached(priority: .utility) { [weak self] in
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                await MainActor.run {
                    guard let self, self.appRulesEncodeGeneration == generation else { return }
                    self.settingsModel.setDebounced(data, forKey: Keys.appRules)
                }
            }
        }
    }

    @Published var appAwareEnabled: Bool {
        didSet {
            defaults.set(appAwareEnabled, forKey: Keys.appAwareEnabled)
        }
    }

    @Published var autoStopOnSilenceEnabled: Bool {
        didSet {
            defaults.set(autoStopOnSilenceEnabled, forKey: Keys.autoStopOnSilenceEnabled)
        }
    }

    @Published var autoStopSilenceSeconds: Double {
        didSet {
            settingsModel.setDebounced(autoStopSilenceSeconds, forKey: Keys.autoStopSilenceSeconds)
        }
    }

    @Published var customEnglishDictionary: String {
        didSet {
            defaults.set(customEnglishDictionary, forKey: Keys.customEnglishDictionary)
        }
    }

    @Published var learnEdits: Bool {
        didSet {
            defaults.set(learnEdits, forKey: Keys.learnEdits)
            onLearnEditsChanged?(learnEdits)
        }
    }

    @Published var commandsEnabled: Bool {
        didSet {
            defaults.set(commandsEnabled, forKey: Keys.commands)
        }
    }

    @Published var correctionsEnabled: Bool {
        didSet {
            defaults.set(correctionsEnabled, forKey: Keys.selfCorrections)
        }
    }

    @Published var smartDictionaryEntries: [SmartDictionaryEntry] {
        didSet {
            onSmartDictionaryChanged?(smartDictionaryEntries)
            smartDictionaryEncodeGeneration &+= 1
            let generation = smartDictionaryEncodeGeneration
            let snapshot = smartDictionaryEntries
            Task.detached(priority: .utility) { [weak self] in
                guard let data = try? SmartDictionary.encodeEntriesJSON(snapshot) else { return }
                await MainActor.run {
                    guard let self, self.smartDictionaryEncodeGeneration == generation else { return }
                    self.settingsModel.setDebounced(data, forKey: Keys.smartDictionaryEntries)
                }
            }
        }
    }

    @Published var removeFillerWords: Bool {
        didSet {
            defaults.set(removeFillerWords, forKey: Keys.removeFillerWords)
        }
    }

    @Published var customFillerWords: String {
        didSet {
            defaults.set(customFillerWords, forKey: Keys.customFillerWords)
        }
    }

    @Published var soundEffectsEnabled: Bool {
        didSet {
            defaults.set(soundEffectsEnabled, forKey: Keys.soundEffectsEnabled)
        }
    }

    @Published var startSoundVolume: Double {
        didSet {
            let clamped = min(max(startSoundVolume, 0.0), 1.0)
            if clamped != startSoundVolume {
                startSoundVolume = clamped
            }
            settingsModel.setDebounced(clamped, forKey: Keys.startSoundVolume)
        }
    }

    @Published var stopSoundVolume: Double {
        didSet {
            let clamped = min(max(stopSoundVolume, 0.0), 1.0)
            if clamped != stopSoundVolume {
                stopSoundVolume = clamped
            }
            settingsModel.setDebounced(clamped, forKey: Keys.stopSoundVolume)
        }
    }

    @Published var autoDuckMedia: Bool {
        didSet {
            defaults.set(autoDuckMedia, forKey: Keys.autoDuckMedia)
            onAutoDuckMediaChanged?(autoDuckMedia)
        }
    }

    @Published var smoothPasteEnabled: Bool {
        didSet {
            defaults.set(smoothPasteEnabled, forKey: Keys.smoothPasteEnabled)
        }
    }

    @Published var fixRussianPunctuation: Bool {
        didSet {
            defaults.set(fixRussianPunctuation, forKey: Keys.fixRussianPunctuation)
        }
    }

    @Published var overlayPosition: OverlayPosition {
        didSet {
            defaults.set(overlayPosition.rawValue, forKey: Keys.overlayPosition)
            onOverlayPositionChanged?(overlayPosition)
        }
    }

    @Published var hotkeyPreset: HotkeyPreset {
        didSet {
            defaults.set(hotkeyPreset.rawValue, forKey: Keys.hotkeyPreset)
            onHotkeyPresetChanged?(hotkeyPreset)
        }
    }

    @Published var hotkeyMode: HotkeyMode {
        didSet {
            defaults.set(hotkeyMode.rawValue, forKey: Keys.hotkeyMode)
            onHotkeyModeChanged?(hotkeyMode)
        }
    }

    @Published var selectedDeviceUID: String {
        didSet {
            defaults.set(selectedDeviceUID, forKey: Keys.selectedDeviceUID)
        }
    }

    @Published var showLiveTranscript: Bool {
        didSet {
            defaults.set(showLiveTranscript, forKey: Keys.showLiveTranscript)
            onShowLiveTranscriptChanged?(showLiveTranscript)
        }
    }

    @Published var animateLiveText: Bool {
        didSet {
            defaults.set(animateLiveText, forKey: Keys.animateLiveText)
        }
    }

    @Published var showInDock: Bool {
        didSet {
            defaults.set(showInDock, forKey: Keys.showInDock)
            onShowInDockChanged?(showInDock)
        }
    }

    @Published var appTheme: AppTheme {
        didSet {
            defaults.set(appTheme.rawValue, forKey: Keys.appTheme)
            onAppThemeChanged?(appTheme)
        }
    }

    @Published var winterThemeEnabled: Bool {
        didSet {
            defaults.set(winterThemeEnabled, forKey: Keys.winterThemeEnabled)
        }
    }

    @Published var accentTheme: AccentTheme {
        didSet {
            defaults.set(accentTheme.rawValue, forKey: Keys.accentTheme)
        }
    }

    @Published var glassIntensity: Double {
        didSet {
            let clamped = min(max(glassIntensity, 0.0), 1.0)
            if clamped != glassIntensity {
                glassIntensity = clamped
            }
            settingsModel.setDebounced(clamped, forKey: Keys.glassIntensity)
        }
    }

    @Published var inputHealthEnabled: Bool {
        didSet {
            defaults.set(inputHealthEnabled, forKey: Keys.inputHealth)
        }
    }

    @Published var privateMode: Bool {
        didSet {
            defaults.set(privateMode, forKey: Keys.privateMode)
            onPrivateModeChanged?(privateMode)
        }
    }

    @Published var repeatKey: RepeatKey {
        didSet {
            defaults.set(repeatKey.rawValue, forKey: Keys.repeatKey)
            onRepeatKeyChanged?(repeatKey)
        }
    }

    var controlTint: Color {
        winterThemeEnabled ? WinterSnowOverlay.accentColor : accentTheme.tint
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.settingsModel = SettingsModel(defaults: defaults)

        if let data = defaults.data(forKey: Keys.appRules),
           let decoded = try? JSONDecoder().decode([String: AppProfileRule].self, from: data) {
            self.appRules = decoded
        } else {
            self.appRules = [:]
        }

        if let savedStyle = defaults.string(forKey: Keys.textStyle),
           let parsed = TextStyle.fromPersisted(savedStyle) {
            self.textStyle = parsed
        } else {
            let legacyInformal = defaults.bool(forKey: Keys.lowercaseEnabled)
                || defaults.bool(forKey: "autoTelegramStyle")
            let migratedStyle: TextStyle = legacyInformal ? .informal : .formal
            self.textStyle = migratedStyle
            defaults.set(migratedStyle.rawValue, forKey: Keys.textStyle)
        }

        // Clean up legacy UserDefaults keys once textStyle has been migrated
        for legacyKey in ["autoTelegramStyle", "englishWordsEnabled", "liveTypingEnabled", Keys.lowercaseEnabled] {
            if defaults.object(forKey: legacyKey) != nil {
                defaults.removeObject(forKey: legacyKey)
            }
        }

        self.customEnglishDictionary = defaults.string(forKey: Keys.customEnglishDictionary) ?? ""
        self.learnEdits = defaults.bool(forKey: Keys.learnEdits)
        self.commandsEnabled = defaults.bool(forKey: Keys.commands)
        self.correctionsEnabled = defaults.bool(forKey: Keys.selfCorrections)
        self.smartDictionaryEntries = Self.loadSmartDictionaryEntries(from: defaults)
        if defaults.object(forKey: Keys.removeFillerWords) == nil {
            self.removeFillerWords = true
        } else {
            self.removeFillerWords = defaults.bool(forKey: Keys.removeFillerWords)
        }
        self.customFillerWords = defaults.string(forKey: Keys.customFillerWords) ?? ""
        if defaults.object(forKey: Keys.soundEffectsEnabled) == nil {
            self.soundEffectsEnabled = true
        } else {
            self.soundEffectsEnabled = defaults.bool(forKey: Keys.soundEffectsEnabled)
        }
        if defaults.object(forKey: Keys.startSoundVolume) == nil {
            self.startSoundVolume = 0.785
        } else {
            self.startSoundVolume = min(max(defaults.double(forKey: Keys.startSoundVolume), 0.0), 1.0)
        }
        if defaults.object(forKey: Keys.stopSoundVolume) == nil {
            self.stopSoundVolume = 0.34
        } else {
            self.stopSoundVolume = min(max(defaults.double(forKey: Keys.stopSoundVolume), 0.0), 1.0)
        }
        if defaults.object(forKey: Keys.autoDuckMedia) == nil {
            self.autoDuckMedia = true
        } else {
            self.autoDuckMedia = defaults.bool(forKey: Keys.autoDuckMedia)
        }
        if defaults.object(forKey: Keys.smoothPasteEnabled) == nil {
            self.smoothPasteEnabled = false
        } else {
            self.smoothPasteEnabled = defaults.bool(forKey: Keys.smoothPasteEnabled)
        }
        if defaults.object(forKey: Keys.fixRussianPunctuation) == nil {
            self.fixRussianPunctuation = true
        } else {
            self.fixRussianPunctuation = defaults.bool(forKey: Keys.fixRussianPunctuation)
        }
        if defaults.object(forKey: Keys.appAwareEnabled) == nil {
            self.appAwareEnabled = true
        } else {
            self.appAwareEnabled = defaults.bool(forKey: Keys.appAwareEnabled)
        }
        self.autoStopOnSilenceEnabled = defaults.bool(forKey: Keys.autoStopOnSilenceEnabled)
        let savedSilence = defaults.double(forKey: Keys.autoStopSilenceSeconds)
        self.autoStopSilenceSeconds = savedSilence > 0 ? savedSilence : 5.0
        self.overlayPosition = OverlayPosition(rawValue: defaults.string(forKey: Keys.overlayPosition) ?? "") ?? .bottom
        self.hotkeyPreset = HotkeyPreset(rawValue: defaults.string(forKey: Keys.hotkeyPreset) ?? "") ?? .optionSpace
        self.hotkeyMode = HotkeyMode(rawValue: defaults.string(forKey: Keys.hotkeyMode) ?? "") ?? .hybrid
        self.selectedDeviceUID = defaults.string(forKey: Keys.selectedDeviceUID) ?? ""
        if defaults.object(forKey: Keys.showLiveTranscript) == nil {
            self.showLiveTranscript = true
        } else {
            self.showLiveTranscript = defaults.bool(forKey: Keys.showLiveTranscript)
        }
        if defaults.object(forKey: Keys.animateLiveText) == nil {
            self.animateLiveText = true
        } else {
            self.animateLiveText = defaults.bool(forKey: Keys.animateLiveText)
        }
        self.showInDock = defaults.bool(forKey: Keys.showInDock)
        self.appTheme = defaults.string(forKey: Keys.appTheme).flatMap(AppTheme.init(rawValue:)) ?? .system
        self.winterThemeEnabled = defaults.bool(forKey: Keys.winterThemeEnabled)
        self.accentTheme = defaults.string(forKey: Keys.accentTheme).flatMap(AccentTheme.init(rawValue:)) ?? .monochrome
        if defaults.object(forKey: Keys.glassIntensity) != nil {
            self.glassIntensity = min(max(defaults.double(forKey: Keys.glassIntensity), 0.0), 1.0)
        } else if let legacyStyle = defaults.string(forKey: Keys.glassStyle).flatMap(GlassStyle.init(rawValue:)) {
            self.glassIntensity = legacyStyle.intensityValue
        } else {
            self.glassIntensity = 0.5
        }
        self.inputHealthEnabled = defaults.bool(forKey: Keys.inputHealth)
        self.privateMode = defaults.bool(forKey: Keys.privateMode)
        self.repeatKey = RepeatKey(rawValue: defaults.string(forKey: Keys.repeatKey) ?? "") ?? .off
    }
}
