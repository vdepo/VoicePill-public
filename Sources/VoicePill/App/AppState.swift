import Carbon
import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct LiveCharEntry: Identifiable {
    let id: String
    let character: Character
    let startTime: TimeInterval
}

@MainActor
final class OverlayLevelsModel: ObservableObject {
    private static let barCount = 9
    private(set) var audioLevels: [Float] = Array(repeating: 0, count: 9)
    private var hasNonZeroLevel = false

    func push(_ level: Float) {
        let clamped = level < 0.001 ? Float(0) : min(1.0, level)
        if clamped == 0 && !hasNonZeroLevel {
            return
        }
        if let last = audioLevels.last,
           abs(clamped - last) < 0.002,
           audioLevels.allSatisfy({ abs($0 - clamped) < 0.002 }) {
            return
        }
        objectWillChange.send()
        var anyNonZero = clamped > 0
        for i in 0..<(Self.barCount - 1) {
            let shifted = audioLevels[i + 1]
            audioLevels[i] = shifted
            if shifted > 0 { anyNonZero = true }
        }
        audioLevels[Self.barCount - 1] = clamped
        hasNonZeroLevel = anyNonZero
    }

    func reset() {
        guard hasNonZeroLevel else { return }
        objectWillChange.send()
        for i in 0..<Self.barCount {
            audioLevels[i] = 0
        }
        hasNonZeroLevel = false
    }
}

@MainActor
final class OverlayMeterModel: ObservableObject {
    let notifications = OverlayNotifications()
    @Published var inputAlert: OverlayEvent?
    var healthTask: Task<Void, Never>?
    @Published var inputNotice: String?
    let levelsModel = OverlayLevelsModel()
    var audioLevels: [Float] { levelsModel.audioLevels }
    @Published var isHiding: Bool = false
    @Published var isMicSilentWarning: Bool = false
    @Published var liveContentHeight: CGFloat = 18
    var lastActivePhase: DictationPhase = .inserting
    @Published var liveText: String = "" {
        didSet {
            syncLiveTokens(from: oldValue, to: liveText)
        }
    }

    private(set) var liveStablePrefix: String = ""
    private(set) var liveAnimatedTail: [LiveCharEntry] = []
    private(set) var liveAnimationEndTime: TimeInterval = 0

    private var liveEntriesByIndex: [LiveCharEntry] = []
    private var liveBatchGeneration: Int = 0
    private var settleAnimationTask: Task<Void, Never>?
    private var silentCheckStartTime: TimeInterval?

    func push(_ level: Float) {
        levelsModel.push(level)
        let now = Date.timeIntervalSinceReferenceDate
        if level > 0.004 {
            silentCheckStartTime = nil
            if isMicSilentWarning {
                isMicSilentWarning = false
            }
        } else {
            if let started = silentCheckStartTime {
                if !isMicSilentWarning && (now - started) >= 1.5 {
                    isMicSilentWarning = true
                }
            } else {
                silentCheckStartTime = now
            }
        }
    }

    func resetLevels() {
        levelsModel.reset()
        silentCheckStartTime = nil
        if isMicSilentWarning {
            isMicSilentWarning = false
        }
    }

    func reset() {
        settleAnimationTask?.cancel()
        settleAnimationTask = nil
        resetLevels()
        liveText = ""
        if liveContentHeight != 18 { liveContentHeight = 18 }
    }

    private func syncLiveTokens(from oldValue: String, to newValue: String) {
        settleAnimationTask?.cancel()
        settleAnimationTask = nil

        let normalizedNew = newValue.replacingOccurrences(of: "\n", with: " ")
        if normalizedNew.isEmpty {
            liveStablePrefix = ""
            liveAnimatedTail = []
            liveEntriesByIndex = []
            liveAnimationEndTime = 0
            return
        }

        let now = Date.timeIntervalSinceReferenceDate
        let duration: TimeInterval = 0.22
        let newChars = Array(normalizedNew)
        let oldChars = liveEntriesByIndex.map(\.character)

        // 1. Exact common prefix
        var settledPrefixCount = 0
        let limit = min(oldChars.count, newChars.count)
        while settledPrefixCount < limit && oldChars[settledPrefixCount] == newChars[settledPrefixCount] {
            settledPrefixCount += 1
        }

        // 2. If text shifted left (e.g. bounded 40-word sliding buffer) or early punctuation/case changed,
        //    keep already-visible text settled so only genuinely new trailing characters fade in.
        if settledPrefixCount == 0 && !oldChars.isEmpty {
            let maxShift = min(oldChars.count, 40)
            for shift in 1..<maxShift {
                let remaining = oldChars.count - shift
                guard remaining >= 8, remaining <= newChars.count else { continue }
                var matched = true
                for i in 0..<remaining {
                    if oldChars[shift + i] != newChars[i] {
                        matched = false
                        break
                    }
                }
                if matched {
                    settledPrefixCount = remaining
                    break
                }
            }
        } else if settledPrefixCount < oldChars.count && newChars.count >= oldChars.count {
            // Minor mid-string punctuation/casing tweak: keep up to oldChars.count - 4 already settled
            // so earlier words never flash back to opacity 0.
            let preserveUpTo = max(settledPrefixCount, min(newChars.count, oldChars.count - 4))
            settledPrefixCount = preserveUpTo
        }

        liveBatchGeneration &+= 1
        let gen = liveBatchGeneration

        var updatedEntries: [LiveCharEntry] = []
        updatedEntries.reserveCapacity(newChars.count)

        let alreadySettledStart = now - duration - 0.01
        for i in 0..<settledPrefixCount {
            if i < liveEntriesByIndex.count && liveEntriesByIndex[i].character == newChars[i] {
                updatedEntries.append(liveEntriesByIndex[i])
            } else {
                updatedEntries.append(
                    LiveCharEntry(
                        id: "\(gen)-\(i)",
                        character: newChars[i],
                        startTime: alreadySettledStart
                    )
                )
            }
        }

        for i in settledPrefixCount..<newChars.count {
            let offset = i - settledPrefixCount
            let delay = min(Double(offset) * 0.010, 0.14)
            updatedEntries.append(
                LiveCharEntry(
                    id: "\(gen)-\(i)",
                    character: newChars[i],
                    startTime: now + delay
                )
            )
        }

        liveEntriesByIndex = updatedEntries

        // Fold already-settled prefix characters into a single Text for zero overhead and crisp kerning
        var settledCount = 0
        while settledCount < updatedEntries.count && (updatedEntries[settledCount].startTime + duration) <= now {
            settledCount += 1
        }

        liveStablePrefix = String(newChars.prefix(settledCount))
        liveAnimatedTail = Array(updatedEntries.dropFirst(settledCount))
        if liveAnimatedTail.isEmpty {
            liveAnimationEndTime = 0
        } else {
            let endTime = (liveAnimatedTail.map(\.startTime).max() ?? now) + duration + 0.04
            liveAnimationEndTime = endTime
            let waitSeconds = max(0.05, endTime - now)
            let expectedGeneration = gen
            settleAnimationTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
                guard let self, !Task.isCancelled, self.liveBatchGeneration == expectedGeneration else { return }
                guard !self.liveAnimatedTail.isEmpty else { return }
                self.objectWillChange.send()
                self.liveStablePrefix += String(self.liveAnimatedTail.map(\.character))
                self.liveAnimatedTail = []
                self.liveAnimationEndTime = 0
            }
        }
    }
}

enum ActiveSettingsSheet: String, Identifiable {
    case dictionaryEditor
    case quickLearn

    var id: String { rawValue }
}

private final class LevelUpdateCoalescer: @unchecked Sendable {
    private let lock = NSLock()
    private var latestLevel: Float = 0
    private var scheduled = false

    func submit(_ level: Float, drain: @escaping @Sendable () -> Void) {
        lock.lock()
        latestLevel = level
        let shouldSchedule = !scheduled
        if shouldSchedule { scheduled = true }
        lock.unlock()
        if shouldSchedule {
            DispatchQueue.main.async(execute: drain)
        }
    }

    func consume() -> Float {
        lock.lock()
        let value = latestLevel
        scheduled = false
        lock.unlock()
        return value
    }
}

@MainActor
final class AppState: ObservableObject {
    let settings = SettingsStore()
    let modelStore = ModelStore()
    let dictation = DictationCoordinator()
    private var storeCancellables: Set<AnyCancellable> = []

    private var phaseMirror: AtomicPhaseMirror { dictation.phaseMirror }
    private let levelCoalescer = LevelUpdateCoalescer()
    private let audioControlQueue = DispatchQueue(label: "VoicePill.audioControl", qos: .userInitiated)
    private var recordingGeneration: UInt64 = 0
    private var hasStartedDeferredInit = false
    var settingsModel: SettingsModel { settings.settingsModel }

    var isQuickTestRecording: Bool {
        get { dictation.isQuickTestRecording }
        set { dictation.isQuickTestRecording = newValue }
    }
    private var quickTestTask: Task<Void, Never>?
    private var quickTestGeneration: UInt64 = 0
    var onQuickTestCancelled: (() -> Void)?

    var phase: DictationPhase {
        get { dictation.phase }
        set { dictation.phase = newValue }
    }
    var modelState: ModelLoadState {
        get { modelStore.modelState }
        set { modelStore.modelState = newValue }
    }
    @Published var activeSettingsSheet: ActiveSettingsSheet?
    @Published var lastError: String?
    @Published var audioNotice: String?
    @Published var settingsBackupStatus: String?
    @Published var lastTranscript: String = ""
    var inputDevices: [AudioInputDevice] {
        get { dictation.inputDevices }
        set { dictation.inputDevices = newValue }
    }
    @Published var launchAtLogin: Bool = false

    var pillAppearance: PillAppearance {
        get { settings.pillAppearance }
        set { settings.pillAppearance = newValue }
    }

    var overlayPreferences: OverlayPreferences {
        get { settings.overlayPreferences }
        set { settings.overlayPreferences = newValue }
    }
    let meter = OverlayMeterModel()
    let dictionaryEditorModel = DictionaryEditorModel()
    let quickLearnModel = QuickLearnModel()
    let historyStore = DictationHistoryStore(deferOpen: true)

    var textStyle: TextStyle {
        get { settings.textStyle }
        set { settings.textStyle = newValue }
    }

    var appRules: [String: AppProfileRule] {
        get { settings.appRules }
        set { settings.appRules = newValue }
    }
    var appAwareEnabled: Bool {
        get { settings.appAwareEnabled }
        set { settings.appAwareEnabled = newValue }
    }

    var autoStopOnSilenceEnabled: Bool {
        get { settings.autoStopOnSilenceEnabled }
        set { settings.autoStopOnSilenceEnabled = newValue }
    }

    var autoStopSilenceSeconds: Double {
        get { settings.autoStopSilenceSeconds }
        set { settings.autoStopSilenceSeconds = newValue }
    }

    private var silenceAutoStop = DictationSilenceAutoStop()

    var customEnglishDictionary: String {
        get { settings.customEnglishDictionary }
        set { settings.customEnglishDictionary = newValue }
    }

    let observer = CorrectionObserver()
    let suggestions = CorrectionSuggestions()
    @Published var undoRule: (() -> Void)?
    var learnEdits: Bool {
        get { settings.learnEdits }
        set { settings.learnEdits = newValue }
    }
    let catalog = TemplateCatalog()
    var preparedRepeats: [UUID: PreparedDictation] = [:]
    var commandsEnabled: Bool {
        get { settings.commandsEnabled }
        set { settings.commandsEnabled = newValue }
    }
    var correctionsEnabled: Bool {
        get { settings.correctionsEnabled }
        set { settings.correctionsEnabled = newValue }
    }
    var smartDictionaryEntries: [SmartDictionaryEntry] {
        get { settings.smartDictionaryEntries }
        set { settings.smartDictionaryEntries = newValue }
    }

    var removeFillerWords: Bool {
        get { settings.removeFillerWords }
        set { settings.removeFillerWords = newValue }
    }

    var customFillerWords: String {
        get { settings.customFillerWords }
        set { settings.customFillerWords = newValue }
    }

    var soundEffectsEnabled: Bool {
        get { settings.soundEffectsEnabled }
        set { settings.soundEffectsEnabled = newValue }
    }

    var startSoundVolume: Double {
        get { settings.startSoundVolume }
        set { settings.startSoundVolume = newValue }
    }

    var stopSoundVolume: Double {
        get { settings.stopSoundVolume }
        set { settings.stopSoundVolume = newValue }
    }

    var autoDuckMedia: Bool {
        get { settings.autoDuckMedia }
        set { settings.autoDuckMedia = newValue }
    }

    var smoothPasteEnabled: Bool {
        get { settings.smoothPasteEnabled }
        set { settings.smoothPasteEnabled = newValue }
    }

    var fixRussianPunctuation: Bool {
        get { settings.fixRussianPunctuation }
        set { settings.fixRussianPunctuation = newValue }
    }

    var overlayPosition: OverlayPosition {
        get { settings.overlayPosition }
        set { settings.overlayPosition = newValue }
    }

    var hotkeyPreset: HotkeyPreset {
        get { settings.hotkeyPreset }
        set { settings.hotkeyPreset = newValue }
    }

    var hotkeyMode: HotkeyMode {
        get { settings.hotkeyMode }
        set { settings.hotkeyMode = newValue }
    }

    var selectedDeviceUID: String {
        get { settings.selectedDeviceUID }
        set { settings.selectedDeviceUID = newValue }
    }

    var showLiveTranscript: Bool {
        get { settings.showLiveTranscript }
        set { settings.showLiveTranscript = newValue }
    }

    var animateLiveText: Bool {
        get { settings.animateLiveText }
        set { settings.animateLiveText = newValue }
    }

    var showInDock: Bool {
        get { settings.showInDock }
        set { settings.showInDock = newValue }
    }

    var appTheme: AppTheme {
        get { settings.appTheme }
        set { settings.appTheme = newValue }
    }

    var winterThemeEnabled: Bool {
        get { settings.winterThemeEnabled }
        set { settings.winterThemeEnabled = newValue }
    }

    var accentTheme: AccentTheme {
        get { settings.accentTheme }
        set { settings.accentTheme = newValue }
    }

    var glassIntensity: Double {
        get { settings.glassIntensity }
        set { settings.glassIntensity = newValue }
    }

    var onShowInDockChanged: ((Bool) -> Void)?
    var onAppThemeChanged: ((AppTheme) -> Void)?

    var selectedASRModel: ASRModelOption {
        get { modelStore.selectedASRModel }
        set { modelStore.selectedASRModel = newValue }
    }

    let permissions = PermissionsManager()
    var engine: ASREngineRouter { modelStore.engine }

    private let recorder = AudioRecorder()
    var inputHealthEnabled: Bool {
        get { settings.inputHealthEnabled }
        set { settings.inputHealthEnabled = newValue }
    }
    var afterPaste: (() -> Void)?
    var session: DictationSession?
    var repeatIDs: [UUID] = []
    var repeatTarget: InsertionTarget?
    var repeatTargetTask: Task<InsertionTarget?, Never>?
    var interruptedID: UUID?
    @Published var recent = RecentDictations()
    var privateMode: Bool {
        get { settings.privateMode }
        set { settings.privateMode = newValue }
    }
    var repeatKey: RepeatKey {
        get { settings.repeatKey }
        set { settings.repeatKey = newValue }
    }
    let pasteService = PasteService()
    private let hotkeyManager = HotkeyManager()
    private let soundService = SoundService()
    private let mediaControl = MediaControlService()
    private let keyboardLockService = KeyboardLockService()
    private lazy var keyboardCleanHUD = KeyboardCleanHUDController { [weak self] in
        self?.stopKeyboardCleanMode()
    }
    var isKeyboardCleanActive: Bool { dictation.isKeyboardCleanActive }
    private weak var overlayController: OverlayPanelController?
    private var chunkMonitorTask: Task<Void, Never>?
    private var audioDevicesRefreshTask: Task<Void, Never>?
    private var chunkSession: BackgroundChunkSession?
    private var activeTranscribingChunkSession: BackgroundChunkSession?
    var transcribeTask: Task<Void, Never>?
    private var duckDelayTask: Task<Void, Never>?
    var transcribeGeneration: UInt64 = 0

    var menuBarStatusText: String {
        dictation.menuBarStatusText(modelState: modelStore.modelState)
    }

    var menuBarIconName: String {
        dictation.menuBarIconName(modelState: modelStore.modelState)
    }

    func toggleKeyboardCleanMode() {
        setKeyboardCleanMode(!isKeyboardCleanActive)
    }

    func setKeyboardCleanMode(_ enabled: Bool) {
        if enabled {
            if phase != .idle {
                cancelDictation()
            }
            switch keyboardLockService.lock() {
            case .locked:
                hotkeyManager.resetForKeyboardClean()
                dictation.isKeyboardCleanActive = true
                keyboardCleanHUD.show()
            case .alreadyLocked:
                hotkeyManager.resetForKeyboardClean()
                dictation.isKeyboardCleanActive = true
            case .permissionRequired:
                dictation.isKeyboardCleanActive = false
                lastError = "Для чистки клавиатуры нужен доступ «Универсальный доступ» (Accessibility)."
                permissions.requestAccessibility()
            }
        } else {
            stopKeyboardCleanMode()
        }
    }

    func stopKeyboardCleanMode() {
        keyboardLockService.unlock()
        if dictation.isKeyboardCleanActive {
            dictation.isKeyboardCleanActive = false
        }
        keyboardCleanHUD.hide()
    }

    var modelCachePath: String {
        modelStore.modelCachePath
    }

    static let smartDictionaryBackupKey = SettingsStore.smartDictionaryBackupKey

    static func loadSmartDictionaryEntries(
        from defaults: UserDefaults,
        key: String = SettingsStore.Keys.smartDictionaryEntries,
        backupKey: String = smartDictionaryBackupKey
    ) -> [SmartDictionaryEntry] {
        SettingsStore.loadSmartDictionaryEntries(from: defaults, key: key, backupKey: backupKey)
    }

    init() {
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        settings.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &storeCancellables)
        modelStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &storeCancellables)
        dictation.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &storeCancellables)

        modelStore.onLastErrorChanged = { [weak self] error in
            self?.lastError = error
        }
        dictation.onPhaseChanged = { [weak self] phase in
            guard let self else { return }
            // Stop the recorder-only polling loop on every exit, including
            // interruption. Enqueued decodes have their own session lifetime.
            if phase != .recording {
                self.chunkMonitorTask?.cancel()
                self.chunkMonitorTask = nil
            }
            if phase == .recording && self.inputHealthEnabled {
                self.meter.watchInput(self.recorder)
            } else {
                self.meter.healthTask?.cancel()
                self.meter.healthTask = nil
                if self.meter.inputNotice != nil { self.meter.inputNotice = nil }
                if self.meter.inputAlert != nil { self.meter.inputAlert = nil }
            }
            if phase != .idle {
                self.hotkeyManager.cancelRepeatSelection()
                self.meter.lastActivePhase = phase
            } else {
                self.meter.liveText = ""
                self.session = nil
                self.afterPaste = nil
                self.fileQueue.notifyStateChanged()
            }
        }
        settings.onOverlayPreferencesChanged = { [weak self] preferences in
            self?.meter.notifications.settings = preferences
        }
        settings.onLearnEditsChanged = { [weak self] enabled in
            if !enabled { self?.observer.stop() }
        }
        settings.onSmartDictionaryChanged = { [weak self] entries in
            self?.catalog.rebuild(entries)
        }
        settings.onAutoDuckMediaChanged = { [weak self] enabled in
            guard let self, !enabled else { return }
            self.duckDelayTask?.cancel()
            self.duckDelayTask = nil
            self.mediaControl.restoreIfNeeded()
        }
        settings.onOverlayPositionChanged = { [weak self] position in
            self?.overlayController?.updatePosition(position)
        }
        settings.onHotkeyPresetChanged = { [weak self] preset in
            self?.hotkeyManager.preset = preset
        }
        settings.onHotkeyModeChanged = { [weak self] mode in
            self?.hotkeyManager.mode = mode
        }
        settings.onShowLiveTranscriptChanged = { [weak self] show in
            if !show { self?.meter.liveText = "" }
        }
        settings.onShowInDockChanged = { [weak self] show in
            self?.onShowInDockChanged?(show)
        }
        settings.onAppThemeChanged = { [weak self] theme in
            self?.onAppThemeChanged?(theme)
        }
        settings.onPrivateModeChanged = { [weak self] isPrivate in
            guard let self, isPrivate else { return }
            self.observer.stop()
            self.hotkeyManager.cancelRepeatSelection()
            self.repeatTarget = nil
            self.repeatIDs.removeAll()
        }
        settings.onRepeatKeyChanged = { [weak self] key in
            self?.hotkeyManager.repeatKey = key
        }

        configureSubsystems()
    }

    func attachOverlay(_ controller: OverlayPanelController) {
        self.overlayController = controller
        meter.notifications.settings = overlayPreferences
        meter.notifications.onShow = { [weak self] event in
            guard let self, self.phase == .idle else { return }
            self.overlayController?.show(position: self.overlayPosition)
            if event.priority >= 2 {
                AccessibilityNotification.Announcement(event.presentation.label).post()
            }
        }
        meter.notifications.onHide = { [weak self] in
            guard let self, self.phase == .idle else { return }
            let token = self.meter.notifications.operation
            self.overlayController?.hide { [weak self] in
                self?.meter.notifications.didHide(token)
            }
        }
    }

    func startServices() {
        permissions.refresh()
        hotkeyManager.start()
        guard !hasStartedDeferredInit else {
            loadModelIfNeeded()
            return
        }
        hasStartedDeferredInit = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.historyStore.openAsyncIfNeeded()
            self.catalog.rebuild(self.smartDictionaryEntries)
            self.refreshInputDevicesAsync()
            self.loadModelIfNeeded()
        }
    }

    func refreshInputDevicesAsync() {
        Task.detached(priority: .userInitiated) { [weak self] in
            let devices = AudioRecorder.availableInputDevices()
            let currentID = AudioRecorder.defaultInputDeviceID()
            let defaultName = devices.first { $0.id == currentID }?.name
            await MainActor.run {
                guard let self else { return }
                self.dictation.defaultInputName = defaultName
                self.dictation.inputDevices = devices
            }
        }
    }

    func restartHotkeyManager() {
        permissions.refresh()
        hotkeyManager.start()
    }

    var defaultInputName: String? { dictation.defaultInputName }
    var quickTestInProgress: Bool { quickTestTask != nil }

    func refreshInputDevices() {
        let devices = AudioRecorder.availableInputDevices()
        let currentID = AudioRecorder.defaultInputDeviceID()
        dictation.defaultInputName = devices.first { $0.id == currentID }?.name
        dictation.inputDevices = devices
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            lastError = "Не удалось изменить автозапуск: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    func loadModelIfNeeded(forceReload: Bool = false) {
        modelStore.loadModelIfNeeded(forceReload: forceReload)
    }

    func loadModelIfNeeded(for target: ASRModelOption, forceReload: Bool = false) {
        modelStore.loadModelIfNeeded(for: target, forceReload: forceReload)
    }

    func ensureModelReady(for target: ASRModelOption) async throws {
        try await modelStore.ensureModelReady(for: target)
    }

    func startDictation() {
        guard phase == .idle, !isKeyboardCleanActive else { return }
        meter.notifications.begin()
        guard !IsSecureEventInputEnabled() else { notice(.protected); meter.notifications.end(meter.notifications.operation); return }
        observer.stop()
        RepeatNotice.dismiss()
        silenceAutoStop = DictationSilenceAutoStop()
        pasteService.cancelStreaming()
        lastError = nil
        audioNotice = nil

        permissions.refresh()
        guard permissions.microphoneGranted else {
            permissions.requestMicrophone()
            lastError = "Требуется доступ к микрофону."
            meter.notifications.end(meter.notifications.operation)
            return
        }
        session = DictationSession(app: self)

        if !modelState.isReady && !modelState.isBusy {
            loadModelIfNeeded()
        }

        let uid = selectedDeviceUID.isEmpty ? nil : selectedDeviceUID
        let diagnostics = inputHealthEnabled
        recordingGeneration &+= 1
        let recGen = recordingGeneration
        meter.reset()
        phase = .recording
        overlayController?.show(position: overlayPosition)

        if autoDuckMedia {
            duckDelayTask?.cancel()
            if soundEffectsEnabled {
                duckDelayTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    guard let self, !Task.isCancelled, self.phase == .recording, self.autoDuckMedia else { return }
                    self.mediaControl.beginDuckingIfNeeded()
                }
            } else {
                mediaControl.beginDuckingIfNeeded()
            }
        }

        activeDictationProfile = session?.context.profile ?? .general
        chunkSession?.cancel()
        let newChunkSession = BackgroundChunkSession()
        chunkSession = newChunkSession
        startBackgroundChunkMonitorLoop(session: newChunkSession, profile: activeDictationProfile)

        let recorder = self.recorder
        audioControlQueue.async { [weak self] in
            do {
                try recorder.startRecording(deviceUID: uid, diagnostics: diagnostics)
                // Signal readiness only once the capture route is established.
                Task { @MainActor [weak self] in
                    guard let self, self.recordingGeneration == recGen, self.phase == .recording,
                          self.soundEffectsEnabled else { return }
                    self.soundService.playStartClick(volume: Float(self.startSoundVolume))
                }
            } catch {
                recorder.cancelRecording()
                Task { @MainActor [weak self] in
                    guard let self, self.recordingGeneration == recGen, self.phase == .recording else { return }
                    self.chunkSession?.cancel()
                    self.chunkSession = nil
                    self.duckDelayTask?.cancel()
                    self.duckDelayTask = nil
                    self.mediaControl.restoreIfNeeded()
                    self.silenceAutoStop = DictationSilenceAutoStop()
                    self.lastError = error.localizedDescription
                    self.phase = .idle
                    self.hideOverlayAndResetMeter()
                }
            }
        }
    }

    private var activeDictationProfile: AppContextProfile = .general

    private func startBackgroundChunkMonitorLoop(session: BackgroundChunkSession, profile: AppContextProfile) {
        chunkMonitorTask?.cancel()

        let smartEntries = self.session?.entries ?? smartDictionaryEntries
        let targetModel = selectedASRModel
        let config: AudioPauseChunker.Config = targetModel == .whisperLargeV3Turbo
            ? WhisperRecordingGate.chunkConfig
            : .default

        let minPauseSamples = config.minPauseFrames * config.frameSize
        chunkMonitorTask = Task { [weak self] in
            var lastCheckedCommittedOffset = -1
            var lastCheckedTotalCount = 0

            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 400_000_000)
                } catch {
                    break
                }
                guard let self, !Task.isCancelled, self.phase == .recording else { break }
                guard self.modelState.isReady else { continue }

                let committedOffset = session.committedSampleOffset
                let isNewChunk = committedOffset != lastCheckedCommittedOffset

                if !isNewChunk {
                    // Already evaluated up to `lastCheckedTotalCount` for this `committedOffset`:
                    // inspect only the recent tail first to avoid copying the entire uncommitted buffer every 400 ms.
                    let tailOverlap = minPauseSamples + config.frameSize
                    let proposedTailStart = max(committedOffset + config.searchStartSamples, lastCheckedTotalCount - tailOverlap)
                    let tailStart = targetModel == .whisperLargeV3Turbo
                        ? AudioPauseChunker.alignedTailStart(
                            proposed: proposedTailStart, committedOffset: committedOffset, config: config
                        )
                        : proposedTailStart
                    guard let tailSnap = self.recorder.snapshotSamplesRangeIfReady(
                        from: tailStart,
                        minAvailable: 1,
                        minTotalCount: max(committedOffset + config.minChunkSamples, lastCheckedTotalCount + 1)
                    ) else {
                        continue
                    }
                    lastCheckedTotalCount = tailSnap.totalCount
                    let availableSamples = tailSnap.totalCount - committedOffset
                    let shouldInspectFull = availableSamples >= config.maxChunkSamples
                        || AudioPauseChunker.mayContainPause(in: tailSnap.samples, config: config)
                    guard shouldInspectFull else { continue }
                }

                guard let snap = self.recorder.snapshotSamplesRangeIfReady(
                    from: committedOffset,
                    minAvailable: config.minChunkSamples,
                    prefixLimit: targetModel == .whisperLargeV3Turbo ? config.maxChunkSamples : nil
                ) else {
                    continue
                }
                lastCheckedCommittedOffset = committedOffset
                lastCheckedTotalCount = snap.totalCount

                guard let decision = AudioPauseChunker.findSplitPoint(in: snap.samples, config: config) else {
                    continue
                }

                if !decision.hasSpeech {
                    session.advanceOffsetWithoutTranscription(to: committedOffset + decision.cutOffsetInBuffer)
                    continue
                }

                let newOffset = committedOffset + decision.nextOffsetInBuffer
                let chunkSamples = decision.cutOffsetInBuffer == snap.samples.count
                    ? snap.samples
                    : Array(snap.samples[0..<decision.cutOffsetInBuffer])
                let engine = self.engine
                self.session?.hadSpeechChunk = true
                session.enqueueChunk(samples: chunkSamples, newCommittedOffset: newOffset) { samples in
                    if targetModel == .whisperLargeV3Turbo {
                        return try await WhisperDictation.decodeSpeech(samples) {
                            try await engine.transcribeWhisperDictation($0)
                        }
                    }
                    return try await engine.transcribeRaw(
                        samples: samples,
                        for: targetModel,
                        smartDictionaryEntries: smartEntries,
                        profile: profile
                    )
                }
            }
        }
    }

    func stopDictationAndTranscribe() {
        guard phase == .recording, !isQuickTestRecording else { return }
        silenceAutoStop = DictationSilenceAutoStop()
        duckDelayTask?.cancel()
        duckDelayTask = nil
        mediaControl.restoreIfNeeded()

        let activeChunkSession = chunkSession
        chunkSession = nil
        activeTranscribingChunkSession?.cancel()
        activeTranscribingChunkSession = activeChunkSession

        let targetModel = selectedASRModel
        let hadSpeechChunk = session?.hadSpeechChunk == true
        meter.resetLevels()
        phase = .transcribing
        recordingGeneration &+= 1
        guard let resolvedContext = session?.context else { phase = .idle; hideOverlayAndResetMeter(); return }
        let selectedStyle = resolvedContext.style
        let customDict = customEnglishDictionary
        let smartEntries = session?.entries ?? smartDictionaryEntries
        let stripFillers = resolvedContext.rule.fillers ?? removeFillerWords
        let customFillers = customFillerWords
        let fixPunctuation = fixRussianPunctuation
        let dictationProfile = resolvedContext.profile
        let enableCommands = commandsEnabled
        let enableCorrections = correctionsEnabled

        transcribeTask?.cancel()
        transcribeGeneration &+= 1
        let generation = transcribeGeneration
        let recorder = self.recorder
        let audioQueue = self.audioControlQueue
        transcribeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor [weak self] in
                    guard let self, self.transcribeGeneration == generation else { return }
                    self.activeTranscribingChunkSession = nil
                }
            }
            let (samples, startError): ([Float], Error?) = await withCheckedContinuation { continuation in
                audioQueue.async {
                    let recorded = recorder.stopRecording(includeFinalBuffer: targetModel == .whisperLargeV3Turbo)
                    let err = recorder.consumeLastStartError()
                    continuation.resume(returning: (recorded, err))
                }
            }
            guard !Task.isCancelled, self.transcribeGeneration == generation else { return }

            if self.soundEffectsEnabled {
                self.soundService.playStopClick(volume: Float(self.stopSoundVolume))
            }
            let pendingSamples = DictationPCM.pending(
                samples, committedOffset: activeChunkSession?.committedSampleOffset ?? 0
            )
            let pendingRange = (samples.count - pendingSamples.count)..<samples.count
            let gate: WhisperRecordingGate.Decision = targetModel == .whisperLargeV3Turbo
                ? WhisperRecordingGate.evaluate(
                    pendingSamples, totalSampleCount: samples.count,
                    hadSpeechChunk: hadSpeechChunk
                )
                : (samples.count < 3_200 ? .tooShort : .transcribe)
            guard gate == .transcribe else {
                if samples.isEmpty, self.session?.captureInterrupted == true {
                    self.meter.notifications.submit(.noSignal, for: self.meter.notifications.operation)
                } else if samples.isEmpty, let startError {
                    self.lastError = startError.localizedDescription
                    self.meter.notifications.submit(.error, for: self.meter.notifications.operation)
                } else if gate == .silence {
                    self.meter.notifications.submit(.noSpeech, for: self.meter.notifications.operation)
                }
                activeChunkSession?.cancel()
                self.activeTranscribingChunkSession = nil
                self.transcribeTask = nil
                self.phase = .idle
                self.hideOverlayAndResetMeter()
                return
            }
            self.session?.duration = Double(samples.count) / 16000
            do {
                try await self.ensureModelReady(for: targetModel)
                try Task.checkCancellation()

                let rawText: String
                let partial: Bool
                // An empty transcript alone is not evidence of silence.
                var confirmedSilence = false
                if targetModel == .whisperLargeV3Turbo {
                    let background = try await activeChunkSession?.collectPendingChunks()
                    let result = try await WhisperDictation.finish(
                        pending: pendingSamples, offset: pendingRange.lowerBound, background: background
                    ) { [engine = self.engine] in
                        try await engine.transcribeWhisperDictation($0)
                    }
                    rawText = result.text
                    partial = result.partial || self.session?.captureInterrupted == true
                    confirmedSilence = rawText.isEmpty
                } else if let activeChunkSession, activeChunkSession.hasCommittedAudio {
                    // Prepare tail VAD + silence trim immediately on stop before waiting for in-flight chunks/locks.
                    var preparedTail: [Float]?
                    if !pendingSamples.isEmpty, pendingSamples.count >= 1_600 {
                        var tailConfig = AudioPauseChunker.Config.default
                        tailConfig.speechPresenceRMS = 0.0025
                        if AudioPauseChunker.hasSpeech(pendingSamples, config: tailConfig) {
                            var candidate = pendingSamples
                            if !candidate.isEmpty {
                                if candidate.count < 3_200 {
                                    candidate.append(contentsOf: repeatElement(Float(0), count: 3_200 - candidate.count))
                                }
                                preparedTail = candidate
                            }
                        }
                    }

                    let outcome = try await activeChunkSession.collectPendingChunks()
                    var parts = outcome.chunks
                    try Task.checkCancellation()

                    confirmedSilence = self.session?.hadSpeechChunk == false
                    if let tailSamples = preparedTail {
                        confirmedSilence = false
                        let tailRaw = try await self.engine.transcribeRaw(
                            samples: tailSamples,
                            for: targetModel,
                            smartDictionaryEntries: smartEntries,
                            profile: dictationProfile
                        )
                        if !tailRaw.isEmpty {
                            parts.append(.init(text: tailRaw, sampleRange: pendingRange))
                        }
                    }

                    if parts.isEmpty, let error = outcome.firstError { throw error }
                    partial = outcome.firstError != nil
                    rawText = AudioPauseChunker.stitchTranscripts(parts)
                } else {
                    partial = false
                    rawText = try await self.engine.transcribeRaw(
                        samples: pendingSamples,
                        for: targetModel,
                        smartDictionaryEntries: smartEntries,
                        profile: dictationProfile
                    )
                }

                try Task.checkCancellation()
                let makePrepared: @Sendable (Bool) -> PreparedDictation = { applyCorrections in
                    DictationTextPipeline.prepare(
                        rawText,
                        style: selectedStyle,
                        customEnglishDictionary: smartEntries.isEmpty ? customDict : "",
                        smartDictionaryEntries: smartEntries,
                        removeFillerWords: stripFillers,
                        customFillerWords: customFillers,
                        fixRussianPunctuation: fixPunctuation,
                        profile: dictationProfile, rule: resolvedContext.rule,
                        commands: !partial && enableCommands,
                        corrections: applyCorrections
                    )
                }
                let prepared = await Task.detached(priority: .userInitiated) {
                    makePrepared(!partial && enableCorrections)
                }.value
                let text = prepared.preview
                let insertWaitNs = await MainActor.run { () -> UInt64? in
                    guard self.transcribeGeneration == generation, self.phase == .transcribing else {
                        return nil
                    }
                    if text.isEmpty {
                        if confirmedSilence && rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.meter.notifications.submit(.noSpeech, for: self.meter.notifications.operation)
                        }
                        self.transcribeTask = nil
                        self.phase = .idle
                        self.hideOverlayAndResetMeter()
                        return nil
                    }
                    if partial { self.lastError = "Получена часть диктовки" }
                    return self.finishResult(text, raw: rawText, partial: partial, prepared: prepared, uncorrected: { makePrepared(false) })
                }
                if let waitNs = insertWaitNs {
                    try? await Task.sleep(nanoseconds: waitNs)
                    guard !Task.isCancelled else { return }
                    await self.pasteService.waitUntilFinished()
                    guard !Task.isCancelled else { return }
                    self.afterPaste?()
                    self.session?.afterDelivery?()
                    await MainActor.run {
                        guard self.transcribeGeneration == generation, self.phase == .inserting else { return }
                        self.transcribeTask = nil
                        self.phase = .idle
                        self.hideOverlayAndResetMeter()
                    }
                }
            } catch is CancellationError {
                activeChunkSession?.cancel()
                await MainActor.run {
                    guard self.transcribeGeneration == generation else { return }
                    self.transcribeTask = nil
                    if self.phase == .transcribing || self.phase == .inserting {
                        self.phase = .idle
                        self.hideOverlayAndResetMeter()
                    } else {
                        self.meter.reset()
                    }
                }
            } catch {
                let partialRaw = activeChunkSession?.settledText ?? ""
                activeChunkSession?.cancel()
                let partialText = await Task.detached(priority: .userInitiated) {
                    partialRaw.isEmpty ? "" : DictationTextPipeline.format(
                        partialRaw,
                        style: selectedStyle,
                        customEnglishDictionary: smartEntries.isEmpty ? customDict : "",
                        smartDictionaryEntries: smartEntries,
                        removeFillerWords: stripFillers,
                        customFillerWords: customFillers,
                        fixRussianPunctuation: fixPunctuation,
                        profile: dictationProfile, rule: resolvedContext.rule
                    )
                }.value
                let insertWaitNs: UInt64? = await MainActor.run {
                    guard self.transcribeGeneration == generation else { return nil }
                    if !partialText.isEmpty {
                        self.lastError = "Получена часть диктовки"
                        return self.finishResult(partialText, raw: partialRaw, partial: true)
                    } else {
                        self.transcribeTask = nil
                        self.lastError = error.localizedDescription
                        self.meter.notifications.submit(.error, for: self.meter.notifications.operation)
                        self.phase = .idle
                        self.hideOverlayAndResetMeter()
                        return nil
                    }
                }
                if let waitNs = insertWaitNs {
                    try? await Task.sleep(nanoseconds: waitNs)
                    guard !Task.isCancelled else { return }
                    await self.pasteService.waitUntilFinished()
                    guard !Task.isCancelled else { return }
                    self.afterPaste?()
                    self.session?.afterDelivery?()
                    await MainActor.run {
                        guard self.transcribeGeneration == generation, self.phase == .inserting else { return }
                        self.transcribeTask = nil
                        self.phase = .idle
                        self.hideOverlayAndResetMeter()
                    }
                }
            }
        }
    }

    func cancelDictation() {
        ConfirmNotice.dismiss()
        session = nil
        let wasQuickTest = isQuickTestRecording || quickTestTask != nil
        isQuickTestRecording = false
        quickTestGeneration &+= 1
        quickTestTask?.cancel()
        quickTestTask = nil
        silenceAutoStop = DictationSilenceAutoStop()
        if !wasQuickTest && phase != .idle {
            meter.notifications.cancel()
        }
        pasteService.cancelStreaming()
        chunkSession?.cancel()
        chunkSession = nil
        activeTranscribingChunkSession?.cancel()
        activeTranscribingChunkSession = nil
        duckDelayTask?.cancel()
        duckDelayTask = nil
        mediaControl.restoreIfNeeded()

        switch phase {
        case .recording:
            recordingGeneration &+= 1
            if soundEffectsEnabled {
                soundService.playStopClick(volume: Float(stopSoundVolume))
            }
            let recorder = self.recorder
            audioControlQueue.async {
                recorder.cancelRecording()
            }
            phase = .idle
            hideOverlayAndResetMeter()
        case .transcribing, .inserting:
            recordingGeneration &+= 1
            transcribeGeneration &+= 1
            transcribeTask?.cancel()
            transcribeTask = nil
            phase = .idle
            hideOverlayAndResetMeter()
        case .idle:
            return
        }
        if wasQuickTest {
            let cancelled = onQuickTestCancelled
            onQuickTestCancelled = nil
            cancelled?()
        }
    }

    // MARK: - Dashboard Quick Test

    func startQuickTestRecording() -> Bool {
        guard phase == .idle, !isKeyboardCleanActive else { return false }
        observer.stop()
        // The dashboard owns its result; supersede a previous timer but do not
        // leave an open dictation operation on failure or cancellation.
        meter.notifications.end(meter.notifications.begin())
        lastError = nil
        audioNotice = nil
        permissions.refresh()
        guard permissions.microphoneGranted else {
            permissions.requestMicrophone()
            lastError = "Требуется доступ к микрофону."
            return false
        }
        if !modelState.isReady && !modelState.isBusy {
            loadModelIfNeeded()
        }
        let uid = selectedDeviceUID.isEmpty ? nil : selectedDeviceUID
        let diagnostics = inputHealthEnabled
        let recorder = self.recorder
        meter.reset()
        isQuickTestRecording = true
        phase = .recording
        recordingGeneration &+= 1
        let recGen = recordingGeneration
        audioControlQueue.async { [weak self] in
            do {
                try recorder.startRecording(deviceUID: uid, diagnostics: diagnostics)
            } catch {
                recorder.cancelRecording()
                Task { @MainActor [weak self] in
                    guard let self, self.recordingGeneration == recGen, self.phase == .recording, self.isQuickTestRecording else { return }
                    self.isQuickTestRecording = false
                    self.phase = .idle
                    self.lastError = error.localizedDescription
                    let cancelled = self.onQuickTestCancelled
                    self.onQuickTestCancelled = nil
                    cancelled?()
                }
            }
        }
        return true
    }

    func stopQuickTestAndTranscribe(
        completion: @escaping @MainActor (Result<(text: String, durationSeconds: Double), Error>) -> Void
    ) {
        guard phase == .recording, isQuickTestRecording else { return }
        meter.resetLevels()
        isQuickTestRecording = false
        phase = .transcribing
        recordingGeneration &+= 1

        let targetModel = selectedASRModel
        let smartEntries = smartDictionaryEntries
        let customDict = customEnglishDictionary
        let stripFillers = removeFillerWords
        let customFillers = customFillerWords
        let fixPunctuation = fixRussianPunctuation
        let style = textStyle
        let startedAt = Date()

        quickTestGeneration &+= 1
        let quickGen = quickTestGeneration
        let recorder = self.recorder
        let audioQueue = self.audioControlQueue
        quickTestTask?.cancel()
        quickTestTask = Task { [weak self] in
            guard let self else { return }
            let samples: [Float] = await withCheckedContinuation { continuation in
                audioQueue.async {
                    continuation.resume(returning: recorder.stopRecording())
                }
            }
            guard self.quickTestGeneration == quickGen, !Task.isCancelled else { return }
            guard samples.count >= 3_200,
                  targetModel != .whisperLargeV3Turbo || WhisperRecordingGate.containsSignal(samples) else {
                self.quickTestTask = nil
                self.onQuickTestCancelled = nil
                self.phase = .idle
                completion(.success((text: "", durationSeconds: 0)))
                return
            }
            do {
                try await self.ensureModelReady(for: targetModel)
                try Task.checkCancellation()
                let raw = try await self.engine.transcribeRaw(
                    samples: samples,
                    for: targetModel,
                    smartDictionaryEntries: smartEntries,
                    profile: .general
                )
                try Task.checkCancellation()
                let text = await Task.detached(priority: .userInitiated) {
                    ParakeetEngine.postProcess(
                        raw,
                        style: style,
                        customEnglishDictionary: smartEntries.isEmpty ? customDict : "",
                        smartDictionaryEntries: smartEntries,
                        removeFillerWords: stripFillers,
                        customFillerWords: customFillers,
                        fixRussianPunctuation: fixPunctuation,
                        profile: .general
                    )
                }.value
                let elapsed = Date().timeIntervalSince(startedAt)
                await MainActor.run {
                    guard self.quickTestGeneration == quickGen, !Task.isCancelled else { return }
                    self.quickTestTask = nil
                    self.onQuickTestCancelled = nil
                    self.phase = .idle
                    completion(.success((text: text, durationSeconds: elapsed)))
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard self.quickTestGeneration == quickGen else { return }
                    self.quickTestTask = nil
                    if self.phase == .transcribing {
                        self.phase = .idle
                    }
                    let cancelled = self.onQuickTestCancelled
                    self.onQuickTestCancelled = nil
                    cancelled?()
                }
            } catch {
                await MainActor.run {
                    guard self.quickTestGeneration == quickGen else { return }
                    self.quickTestTask = nil
                    self.onQuickTestCancelled = nil
                    self.phase = .idle
                    completion(.failure(error))
                }
            }
        }
    }

    func hideOverlayAndResetMeter() {
        if meter.notifications.end(meter.notifications.operation) {
            meter.reset()
            return
        }
        if let controller = overlayController {
            controller.hide { [weak self] in
                self?.meter.reset()
            }
        } else {
            meter.reset()
        }
    }

    func restoreClipboardIfNeeded() {
        pasteService.restorePendingClipboard()
    }

    func restoreMediaIfNeeded(synchronous: Bool = false) {
        duckDelayTask?.cancel()
        duckDelayTask = nil
        mediaControl.restoreIfNeeded(synchronous: synchronous)
    }

    func makeSettingsBackup() -> VoicePillSettingsBackup {
        let formatter = ISO8601DateFormatter()
        return VoicePillSettingsBackup(
            schemaVersion: VoicePillSettingsBackup.currentSchemaVersion,
            exportedAt: formatter.string(from: Date()),
            textStyle: textStyle.rawValue,
            customEnglishDictionary: customEnglishDictionary,
            smartDictionaryEntries: smartDictionaryEntries,
            removeFillerWords: removeFillerWords,
            customFillerWords: customFillerWords,
            smoothPasteEnabled: smoothPasteEnabled,
            fixRussianPunctuation: fixRussianPunctuation,
            soundEffectsEnabled: soundEffectsEnabled,
            startSoundVolume: startSoundVolume,
            stopSoundVolume: stopSoundVolume,
            inputHealthEnabled: inputHealthEnabled,
            autoDuckMedia: autoDuckMedia,
            overlayPosition: overlayPosition.rawValue,
            hotkeyPreset: hotkeyPreset.rawValue,
            hotkeyMode: hotkeyMode.rawValue,
            selectedDeviceUID: selectedDeviceUID,
            showLiveTranscript: showLiveTranscript,
            animateLiveText: animateLiveText,
            showInDock: showInDock,
            selectedASRModel: selectedASRModel.rawValue,
            appAwareEnabled: appAwareEnabled,
            appRules: appRules,
            autoStopOnSilenceEnabled: autoStopOnSilenceEnabled,
            appTheme: appTheme.rawValue,
            winterThemeEnabled: winterThemeEnabled,
            accentTheme: accentTheme.rawValue,
            glassIntensity: glassIntensity,
            overlayPreferences: overlayPreferences,
            pillAppearance: pillAppearance
        )
    }

    @discardableResult
    func applySettingsBackup(_ backup: VoicePillSettingsBackup) -> [String] {
        var warnings: [String] = []

        if let rawStyle = backup.textStyle {
            if let parsed = TextStyle.fromPersisted(rawStyle) {
                textStyle = parsed
            } else {
                warnings.append("неизвестный стиль текста (\(rawStyle))")
            }
        } else if backup.autoTelegramStyle == true {
            textStyle = .informal
        }
        if let v = backup.customEnglishDictionary { customEnglishDictionary = v }
        if backup.discardedSmartDictionaryEntriesCount > 0 {
            warnings.append("повреждённых записей словаря: \(backup.discardedSmartDictionaryEntriesCount)")
        }
        let dictionary = backup.dictionaryReplacement()
        if dictionary.emptyCount > 0 {
            warnings.append("пустых записей словаря: \(dictionary.emptyCount)")
        }
        if let entries = dictionary.entries {
            catalog.revoke()
            smartDictionaryEntries = entries
        }
        if let v = backup.removeFillerWords { removeFillerWords = v }
        if let v = backup.customFillerWords { customFillerWords = v }
        if let v = backup.smoothPasteEnabled { smoothPasteEnabled = v }
        if let v = backup.fixRussianPunctuation { fixRussianPunctuation = v }
        if let v = backup.soundEffectsEnabled { soundEffectsEnabled = v }
        if let v = backup.startSoundVolume { startSoundVolume = v }
        if let v = backup.stopSoundVolume { stopSoundVolume = v }
        if let v = backup.inputHealthEnabled { inputHealthEnabled = v }
        if let v = backup.autoDuckMedia { autoDuckMedia = v }
        if let rawPos = backup.overlayPosition {
            if let parsed = OverlayPosition(rawValue: rawPos) {
                overlayPosition = parsed
            } else {
                warnings.append("неизвестная позиция оверлея (\(rawPos))")
            }
        }
        if let rawPreset = backup.hotkeyPreset {
            if let parsed = HotkeyPreset(rawValue: rawPreset) {
                hotkeyPreset = parsed
            } else {
                warnings.append("неизвестный хоткей (\(rawPreset))")
            }
        }
        if let rawMode = backup.hotkeyMode {
            if let parsed = HotkeyMode(rawValue: rawMode) {
                hotkeyMode = parsed
            } else {
                warnings.append("неизвестный режим хоткея (\(rawMode))")
            }
        }
        if let uid = backup.selectedDeviceUID {
            if uid.isEmpty || inputDevices.contains(where: { $0.uid == uid }) {
                selectedDeviceUID = uid
            } else {
                selectedDeviceUID = ""
                warnings.append("микрофон недоступен (сброшен на системный)")
            }
        }
        if let v = backup.showLiveTranscript { showLiveTranscript = v }
        if let v = backup.animateLiveText { animateLiveText = v }
        if let v = backup.showInDock { showInDock = v }
        if let rawModel = backup.selectedASRModel {
            if let parsed = ASRModelOption(rawValue: rawModel) {
                selectedASRModel = parsed
            } else {
                warnings.append("неизвестная модель ASR (\(rawModel))")
            }
        }
        if let v = backup.appAwareEnabled { appAwareEnabled = v }
        if let v = backup.autoStopOnSilenceEnabled { autoStopOnSilenceEnabled = v }
        if let rawTheme = backup.appTheme {
            if let parsed = AppTheme(rawValue: rawTheme) {
                appTheme = parsed
            } else {
                warnings.append("неизвестная тема приложения (\(rawTheme))")
            }
        }
        if let v = backup.winterThemeEnabled { winterThemeEnabled = v }
        if let rawAccent = backup.accentTheme {
            if let parsed = AccentTheme(rawValue: rawAccent) {
                accentTheme = parsed
            } else {
                warnings.append("неизвестный акцентный цвет (\(rawAccent))")
            }
        }
        if let rawIntensity = backup.glassIntensity {
            glassIntensity = min(max(rawIntensity, 0.0), 1.0)
        } else if let rawGlass = backup.glassStyle {
            if let parsed = GlassStyle(rawValue: rawGlass) {
                glassIntensity = parsed.intensityValue
            } else {
                warnings.append("неизвестный стиль стекла (\(rawGlass))")
            }
        }

        if let appearance = backup.pillAppearance { pillAppearance = appearance }
        if let preferences = backup.overlayPreferences { overlayPreferences = preferences }
        if let rules = backup.appRules { appRules = rules }
        return warnings
    }

    func exportSettingsWithPanel() {
        let panel = NSSavePanel()
        panel.title = "Экспорт настроек VoicePill"
        panel.nameFieldStringValue = "VoicePill-settings.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try makeSettingsBackup().encodeJSON()
            try data.write(to: url, options: .atomic)
            settingsBackupStatus = "Настройки экспортированы в \(url.lastPathComponent)"
            lastError = nil
        } catch {
            lastError = "Не удалось экспортировать настройки: \(error.localizedDescription)"
        }
    }

    func importSettingsWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Импорт настроек VoicePill"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let backup = try VoicePillSettingsBackup.decodeJSON(data)
            let warnings = applySettingsBackup(backup)
            if warnings.isEmpty {
                settingsBackupStatus = "Настройки импортированы из \(url.lastPathComponent)"
            } else {
                settingsBackupStatus = "Импортировано из \(url.lastPathComponent) (пропущено: \(warnings.joined(separator: "; ")))"
            }
            lastError = nil
        } catch {
            lastError = "Не удалось импортировать настройки: \(error.localizedDescription)"
        }
    }

    func addSmartDictionaryEntry(_ entry: SmartDictionaryEntry) {
        smartDictionaryEntries.append(entry)
    }

    func updateSmartDictionaryEntry(_ entry: SmartDictionaryEntry) {
        if let idx = smartDictionaryEntries.firstIndex(where: { $0.id == entry.id }) {
            smartDictionaryEntries[idx] = entry
        }
    }

    func deleteSmartDictionaryEntry(id: UUID) {
        smartDictionaryEntries.removeAll { $0.id == id }
    }

    func learnFromHistory(_ item: DictationHistoryItem) {
        quickLearnModel.prefill(from: item.text, bundle: item.bundle)
        activeSettingsSheet = .quickLearn
    }

    func openQuickLearn() {
        quickLearnModel.prefill(from: lastTranscript)
        activeSettingsSheet = .quickLearn
    }

    @discardableResult
    func addQuickCorrection(source: String, target: String) -> Bool {
        guard let updated = SmartDictionary.upsertQuickCorrection(
            entries: smartDictionaryEntries,
            source: source,
            target: target
        ) else {
            return false
        }
        smartDictionaryEntries = updated
        return true
    }

    func exportSmartDictionaryWithPanel() {
        let panel = NSSavePanel()
        panel.title = "Экспорт умного словаря VoicePill"
        panel.nameFieldStringValue = "VoicePill-dictionary.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try SmartDictionary.encodeEntriesJSON(smartDictionaryEntries)
            try data.write(to: url, options: .atomic)
            settingsBackupStatus = "Словарь экспортирован (\(smartDictionaryEntries.count) записей)"
            lastError = nil
        } catch {
            lastError = "Не удалось экспортировать словарь: \(error.localizedDescription)"
        }
    }

    func importSmartDictionaryWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Импорт умного словаря VoicePill"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let imported = try SmartDictionary.decodeEntriesJSON(data)
            catalog.revoke()
            smartDictionaryEntries = imported
            settingsBackupStatus = "Словарь импортирован (\(imported.count) записей)"
            lastError = nil
        } catch {
            lastError = "Не удалось импортировать словарь: \(error.localizedDescription)"
        }
    }

    func revealModelCacheInFinder() {
        modelStore.revealModelCacheInFinder()
    }

    func toggleDictation() {
        switch phase {
        case .recording:
            stopDictationAndTranscribe()
        case .idle:
            startDictation()
        case .transcribing, .inserting:
            break
        }
    }

    private func configureSubsystems() {
        permissions.onAccessibilityBecameGranted = { [weak self] in
            self?.hotkeyManager.start()
        }
        permissions.onAccessibilityRevoked = { [weak self] in
            self?.hotkeyManager.start()
        }

        let mirror = phaseMirror
        let coalescer = levelCoalescer
        recorder.onLevelUpdate = { [weak self] level in
            guard mirror.isRecording else { return }
            coalescer.submit(level) {
                MainActor.assumeIsolated {
                    let latest = coalescer.consume()
                    guard let self, self.phase == .recording else { return }
                    self.meter.push(latest)
                    if !self.isQuickTestRecording {
                        self.evaluateAutoStopOnSilence(level: latest)
                    }
                }
            }
        }

        recorder.onRecordingInterrupted = { [weak self] reason in
            guard let self, self.phase == .recording else { return }
            self.lastError = reason
            if self.isQuickTestRecording {
                self.cancelDictation()
            } else {
                self.session?.captureInterrupted = true
                self.stopDictationAndTranscribe()
            }
        }

        recorder.onFallbackDeviceUsed = { [weak self] message in
            AudioDebugLogger.log("AppState received fallback notice: \(message)")
            self?.audioNotice = message
        }

        recorder.onAudioDevicesChanged = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.audioDevicesRefreshTask?.cancel()
                self.audioDevicesRefreshTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled else { return }
                    self?.refreshInputDevicesAsync()
                }
            }
        }

        historyStore.onRemove = { [weak self] id in
            guard let self else { return }
            self.observer.stop()
            self.hotkeyManager.cancelRepeatSelection()
            if let id { self.recent.remove(id: id); self.preparedRepeats[id] = nil }
            else { self.recent.clear(); self.preparedRepeats.removeAll() }
            self.lastTranscript = self.recent.items.first?.text ?? ""
        }
        hotkeyManager.repeatKey = repeatKey
        hotkeyManager.repeatPreviews = { [weak self] in
            guard let self, self.canRepeat else { return [] }
            return self.recent.items.map { ($0.partial ? "Часть · " : "") + String($0.text.prefix(65)) }
        }
        hotkeyManager.onRepeatBegin = { [weak self] in self?.beginRepeat() }
        hotkeyManager.onRepeat = { [weak self] in self?.repeatItem($0) }
        hotkeyManager.preset = hotkeyPreset
        hotkeyManager.mode = hotkeyMode
        hotkeyManager.isRecordingProvider = {
            mirror.isRecording
        }
        hotkeyManager.canCancelProvider = {
            mirror.canCancel
        }
        hotkeyManager.onStartRecording = { [weak self] in
            MainActor.assumeIsolated {
                self?.startDictation()
            }
        }
        hotkeyManager.onStopRecording = { [weak self] in
            MainActor.assumeIsolated {
                self?.stopDictationAndTranscribe()
            }
        }
        hotkeyManager.onToggleRecording = { [weak self] in
            MainActor.assumeIsolated {
                self?.toggleDictation()
            }
        }
        hotkeyManager.onCancelRecording = { [weak self] in
            MainActor.assumeIsolated {
                self?.cancelDictation()
            }
        }
    }

    private func evaluateAutoStopOnSilence(level: Float) {
        let canStop = autoStopOnSilenceEnabled && hotkeyManager.allowsSilenceAutoStop
        if silenceAutoStop.update(level: level, now: ProcessInfo.processInfo.systemUptime,
                                  delay: autoStopSilenceSeconds, canStop: canStop) {
            stopDictationAndTranscribe()
        }
    }

    lazy var fileQueue = TranscriptionQueue(app: self)
    private lazy var fileWindow = QueueWindow()

    func openAudioFileAndTranscribe() { fileWindow.show(queue: fileQueue, app: self) }
    func transcribeAudioFile(at url: URL) { enqueueFiles([url]) }
    func enqueueFiles(_ urls: [URL]) {
        fileQueue.add(urls)
        openAudioFileAndTranscribe()
    }
}
