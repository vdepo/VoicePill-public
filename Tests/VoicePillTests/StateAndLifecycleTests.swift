import Combine
import Foundation
import Testing
@testable import VoicePill

@Suite("State & Lifecycle")
struct StateAndLifecycleTests {
    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "voicepill.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    // MARK: - AtomicPhaseMirror

    @Test("AtomicPhaseMirror tracks recording and cancel state across full phase lifecycle")
    func atomicPhaseMirrorLifecycle() {
        let mirror = AtomicPhaseMirror()

        #expect(!mirror.isRecording)
        #expect(!mirror.canCancel)

        let expected: [(phase: DictationPhase, isRecording: Bool, canCancel: Bool)] = [
            (.idle, false, false),
            (.recording, true, true),
            (.transcribing, false, true),
            (.inserting, false, true),
            (.idle, false, false)
        ]

        for step in expected {
            mirror.update(step.phase)
            #expect(mirror.isRecording == step.isRecording)
            #expect(mirror.canCancel == step.canCancel)
        }
    }

    @Test("AtomicPhaseMirror handles concurrent reads and writes without data races")
    func atomicPhaseMirrorConcurrentStress() async {
        let mirror = AtomicPhaseMirror()
        let phases: [DictationPhase] = [.idle, .recording, .transcribing, .inserting]

        await withTaskGroup(of: Void.self) { group in
            for workerIndex in 0..<8 {
                group.addTask {
                    for iteration in 0..<500 {
                        if workerIndex.isMultiple(of: 2) {
                            let phase = phases[(workerIndex + iteration) % phases.count]
                            mirror.update(phase)
                        } else {
                            _ = mirror.isRecording
                            _ = mirror.canCancel
                        }
                    }
                }
            }
        }

        mirror.update(.recording)
        #expect(mirror.isRecording)
        #expect(mirror.canCancel)

        mirror.update(.idle)
        #expect(!mirror.isRecording)
        #expect(!mirror.canCancel)
    }

    // MARK: - OverlayLevelsModel

    @MainActor
    @Test("OverlayLevelsModel initializes with 9 zero levels, clamps and shifts on push, and zeroes on reset")
    func overlayLevelsModelBehavior() {
        let model = OverlayLevelsModel()

        #expect(model.audioLevels.count == 9)
        #expect(model.audioLevels == Array(repeating: Float(0), count: 9))

        // Negative values clamp to 0; when already all zeros, array stays zeroed.
        model.push(-0.5)
        #expect(model.audioLevels == Array(repeating: Float(0), count: 9))

        // Mid-range value shifts left and appends at index 8.
        model.push(0.4)
        #expect(model.audioLevels.count == 9)
        #expect(model.audioLevels.dropLast().allSatisfy { $0 == 0 })
        #expect(model.audioLevels.last == 0.4)

        // Values > 1 clamp to 1.0 and shift previous values left.
        model.push(1.75)
        #expect(model.audioLevels[7] == 0.4)
        #expect(model.audioLevels[8] == 1.0)

        // Negative value after non-zero values shifts left and appends 0.
        model.push(-2.0)
        #expect(model.audioLevels[6] == 0.4)
        #expect(model.audioLevels[7] == 1.0)
        #expect(model.audioLevels[8] == 0)

        // Reset zeroes all 9 slots while preserving count.
        model.reset()
        #expect(model.audioLevels.count == 9)
        #expect(model.audioLevels == Array(repeating: Float(0), count: 9))

        // Repeated reset on already-zeroed model stays safe and keeps count 9.
        model.reset()
        #expect(model.audioLevels.count == 9)
        #expect(model.audioLevels == Array(repeating: Float(0), count: 9))
    }

    // MARK: - OverlayMeterModel

    @MainActor
    @Test("OverlayMeterModel separates level resets from live text and clears everything on full reset")
    func overlayMeterModelBehavior() {
        let meter = OverlayMeterModel()

        #expect(meter.audioLevels == Array(repeating: Float(0), count: 9))
        #expect(meter.liveText.isEmpty)
        #expect(meter.liveStablePrefix.isEmpty)
        #expect(meter.liveAnimatedTail.isEmpty)
        #expect(meter.liveAnimationEndTime == 0)

        meter.push(0.6)
        #expect(meter.audioLevels.last == 0.6)

        meter.liveText = "Hello\nworld"
        let tailText = String(meter.liveAnimatedTail.map(\.character))
        #expect(meter.liveStablePrefix + tailText == "Hello world")
        #expect(!meter.liveAnimatedTail.isEmpty)
        #expect(meter.liveAnimationEndTime > 0)

        // Extending liveText keeps prior characters settled or preserved in combined output.
        meter.liveText = "Hello world!"
        let updatedCombined = meter.liveStablePrefix + String(meter.liveAnimatedTail.map(\.character))
        #expect(updatedCombined == "Hello world!")
        #expect(meter.liveAnimationEndTime > 0)

        // resetLevels zeroes audio levels without clearing liveText or tokens.
        meter.resetLevels()
        #expect(meter.audioLevels == Array(repeating: Float(0), count: 9))
        #expect(meter.liveText == "Hello world!")
        #expect(!meter.liveAnimatedTail.isEmpty || !meter.liveStablePrefix.isEmpty)

        // Push another level, then full reset clears both levels and liveText state.
        meter.push(0.8)
        #expect(meter.audioLevels.last == 0.8)

        meter.reset()
        #expect(meter.audioLevels == Array(repeating: Float(0), count: 9))
        #expect(meter.liveText.isEmpty)
        #expect(meter.liveStablePrefix.isEmpty)
        #expect(meter.liveAnimatedTail.isEmpty)
        #expect(meter.liveAnimationEndTime == 0)
        #expect(!meter.isMicSilentWarning)
    }

    // MARK: - DockPolicyCalculator

    @Test("DockPolicyCalculator resolves all combinations of dock preference and settings visibility")
    func dockPolicyAllCombinations() {
        #expect(DockPolicyCalculator.desiredPolicy(showInDockPermanently: false, settingsWindowVisible: false) == .accessory)
        #expect(DockPolicyCalculator.desiredPolicy(showInDockPermanently: true, settingsWindowVisible: false) == .regular)
        #expect(DockPolicyCalculator.desiredPolicy(showInDockPermanently: false, settingsWindowVisible: true) == .regular)
        #expect(DockPolicyCalculator.desiredPolicy(showInDockPermanently: true, settingsWindowVisible: true) == .regular)
    }

    // MARK: - DictationHistoryStore

    @MainActor
    @Test("DictationHistoryStore orders newest-first, trims, ignores blanks, deduplicates consecutive, and caps at maxItems")
    func dictationHistoryAddAndCap() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DictationHistoryStore(defaults: defaults)
        #expect(store.items.isEmpty)

        // Ignores empty and whitespace-only entries.
        store.add(text: "", modelName: "Whisper")
        store.add(text: "   \n\t  ", modelName: "Whisper")
        #expect(store.items.isEmpty)

        // Trims whitespace and deduplicates consecutive identical entries.
        store.add(text: "  First phrase \n", modelName: "Whisper")
        store.add(text: "First phrase", modelName: "Whisper")
        #expect(store.items.count == 1)
        #expect(store.items.first?.text == "First phrase")

        // Non-consecutive duplicate is allowed and newest appears first.
        store.add(text: "Second phrase", modelName: "Whisper")
        store.add(text: "First phrase", modelName: "Whisper")
        #expect(store.items.map(\.text) == ["First phrase", "Second phrase", "First phrase"])

        // Caps at DictationHistoryStore.maxItems (30).
        #expect(DictationHistoryStore.maxItems == 30)
        for index in 1...35 {
            store.add(text: "Item \(index)", modelName: "Whisper")
        }
        #expect(store.items.count == 30)
        #expect(store.items.first?.text == "Item 35")
        #expect(store.items.last?.text == "Item 6")
    }

    @MainActor
    @Test("DictationHistoryStore removes, clears, reloads persisted items, and recovers from corrupted JSON")
    func dictationHistoryPersistenceAndRecovery() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DictationHistoryStore(defaults: defaults)
        store.add(text: "Alpha", modelName: "Whisper")
        store.add(text: "Beta", modelName: "Parakeet")
        store.add(text: "Gamma", modelName: "Whisper")

        // Reload in a fresh store instance.
        let reloaded = DictationHistoryStore(defaults: defaults)
        #expect(reloaded.items == store.items)
        #expect(reloaded.items.map(\.text) == ["Gamma", "Beta", "Alpha"])

        // Remove specific item by id.
        let betaID = try #require(reloaded.items.first(where: { $0.text == "Beta" })?.id)
        reloaded.remove(id: betaID)
        reloaded.remove(id: UUID()) // unknown id is a no-op
        #expect(reloaded.items.map(\.text) == ["Gamma", "Alpha"])

        let afterRemoveReload = DictationHistoryStore(defaults: defaults)
        #expect(afterRemoveReload.items.map(\.text) == ["Gamma", "Alpha"])

        // Clear removes all items and persists empty list.
        afterRemoveReload.clear()
        #expect(afterRemoveReload.items.isEmpty)
        let afterClearReload = DictationHistoryStore(defaults: defaults)
        #expect(afterClearReload.items.isEmpty)

        // Corrupted JSON in UserDefaults recovers gracefully with empty array.
        defaults.set(Data("not valid json {{{".utf8), forKey: DictationHistoryStore.storageKey)
        let corruptedStore = DictationHistoryStore(defaults: defaults)
        #expect(corruptedStore.items.isEmpty)
    }

    @MainActor
    @Test("DictationHistoryStore computes and persists dictation statistics and seeds from legacy history")
    func dictationHistoryStats() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DictationHistoryStore(defaults: defaults)
        #expect(store.stats == DictationStats())
        #expect(store.todayDictationsCount == 0)

        store.add(text: "Привет мир", modelName: "Whisper")
        store.add(text: "Один два три четыре", modelName: "Whisper")
        #expect(store.stats.totalDictations == 2)
        #expect(store.stats.totalWords == 6)
        #expect(store.stats.averageWordsPerDictation == 3)
        #expect(store.todayDictationsCount == 2)
        #expect(store.todayWordsCount == 6)

        // Lifetime stats persist even after clearing recent items.
        store.clear()
        let reloaded = DictationHistoryStore(defaults: defaults)
        #expect(reloaded.items.isEmpty)
        #expect(reloaded.stats.totalDictations == 2)
        #expect(reloaded.stats.totalWords == 6)

        // Seeds stats from existing items when stats key is missing.
        defaults.removeObject(forKey: DictationHistoryStore.statsStorageKey)
        let legacyItems = [DictationHistoryItem(text: "три слова тут", modelName: "Whisper")]
        if let encoded = try? JSONEncoder().encode(legacyItems) {
            defaults.set(encoded, forKey: DictationHistoryStore.storageKey)
        }
        let seededStore = DictationHistoryStore(defaults: defaults)
        #expect(seededStore.stats.totalDictations == 1)
        #expect(seededStore.stats.totalWords == 3)
    }

    @MainActor
    @Test("SettingsNavigationModel opens General first and DictionaryEditorModel validates quick-add rules")
    func uiModelsDefaultsAndQuickAdd() {
        let nav = SettingsNavigationModel()
        #expect(nav.selectedSection == .general)
        #expect(SettingsSection.allCases.first == .general)

        let editor = DictionaryEditorModel()
        #expect(!editor.canQuickAdd)
        editor.quickTriggersText = "апп стор"
        #expect(!editor.canQuickAdd)
        editor.quickReplacementText = "App Store"
        #expect(editor.canQuickAdd)
    }

    // MARK: - SettingsModel

    @MainActor
    @Test("SettingsModel writes immediately on set, supersedes pending debounced writes, coalesces, and flushes idempotently")
    func settingsModelPersistenceAndFlush() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsModel(defaults: defaults)

        // Immediate set writes right away.
        settings.set(true, forKey: "immediateFlag")
        #expect(defaults.bool(forKey: "immediateFlag") == true)

        // Debounced writes are held until flush and coalesced per key.
        settings.setDebounced(0.25, forKey: "sliderValue")
        settings.setDebounced(0.75, forKey: "sliderValue")
        settings.setDebounced("custom", forKey: "otherKey")
        #expect(defaults.object(forKey: "sliderValue") == nil)
        #expect(defaults.object(forKey: "otherKey") == nil)

        // Immediate set supersedes pending debounced write for the same key.
        settings.setDebounced("stale", forKey: "supersededKey")
        settings.set("fresh", forKey: "supersededKey")
        #expect(defaults.string(forKey: "supersededKey") == "fresh")

        // Flush persists all pending debounced keys without reverting supersededKey.
        settings.flush()
        #expect(defaults.double(forKey: "sliderValue") == 0.75)
        #expect(defaults.string(forKey: "otherKey") == "custom")
        #expect(defaults.string(forKey: "supersededKey") == "fresh")

        // Flushing again when empty is idempotent.
        defaults.set(0.99, forKey: "sliderValue")
        settings.flush()
        #expect(defaults.double(forKey: "sliderValue") == 0.99)
    }

    // MARK: - PhaseModel & ASRModelOption

    @MainActor
    @Test("PhaseModel initializes with expected defaults")
    func phaseModelDefaults() {
        let model = PhaseModel()
        #expect(model.phase == .idle)
        #expect(model.showLiveTranscript == false)
        #expect(model.animateLiveText == true)
        #expect(model.overlayPosition == .bottom)
    }

    @Test("ASRModelOption exposes expected default, acoustic boost support, and unique identifiers")
    func asrModelOptionInvariants() {
        #expect(ASRModelOption.defaultModel == .whisperLargeV3Turbo)
        #expect(ASRModelOption.whisperLargeV3Turbo.supportsAcousticVocabBoost == false)
        #expect(ASRModelOption.parakeetV3.supportsAcousticVocabBoost == true)

        let cases = ASRModelOption.allCases
        #expect(!cases.isEmpty)

        let ids = cases.map(\.id)
        let rawValues = cases.map(\.rawValue)
        #expect(Set(ids).count == cases.count)
        #expect(Set(rawValues).count == cases.count)

        for option in cases {
            #expect(option.id == option.rawValue)
            #expect(!option.displayName.isEmpty)
            #expect(!option.shortName.isEmpty)
            #expect(!option.badgeText.isEmpty)
            #expect(!option.descriptionText.isEmpty)
        }
    }

    @MainActor
    @Test("BH-09: ConfirmNotice dismiss clears visible confirmation panel")
    func confirmNoticeDismissClearsVisibility() {
        defer { ConfirmNotice.dismiss() }
        ConfirmNotice.show(
            title: "Исправлена оговорка",
            detail: "тест",
            primaryTitle: "Оставить",
            secondaryTitle: "Вернуть исходный вариант"
        ) { _ in }
        #expect(ConfirmNotice.isVisible)
        ConfirmNotice.dismiss()
        #expect(!ConfirmNotice.isVisible)
    }

    @MainActor
    @Test("BH-13: corrupted smartDictionaryEntries raw data is backed up before overwrite")
    func smartDictionaryCorruptedDataBackedUp() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let corrupted = Data("{not-valid-json".utf8)
        defaults.set(corrupted, forKey: "smartDictionaryEntries")

        let loaded = AppState.loadSmartDictionaryEntries(from: defaults)
        #expect(loaded.isEmpty)
        #expect(defaults.data(forKey: AppState.smartDictionaryBackupKey) == corrupted)

        // Simulate subsequent didSet overwrite of the primary key; backup must stay intact.
        let replacement = SmartDictionaryEntry(triggers: ["гит"], replacement: "git")
        let encoded = try SmartDictionary.encodeEntriesJSON([replacement])
        defaults.set(encoded, forKey: "smartDictionaryEntries")

        #expect(defaults.data(forKey: AppState.smartDictionaryBackupKey) == corrupted)
        #expect(AppState.loadSmartDictionaryEntries(from: defaults).count == 1)
    }

    // MARK: - Wave 3.2 Narrow Stores & History Cache

    @MainActor
    @Test("DictationHistoryStore todaySummary caches per day, invalidates on mutations, rolls over at midnight, and separates sources")
    func historyTodaySummaryCacheAndRollover() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let store = DictationHistoryStore(defaults: defaults)
        let now = Date()

        store.add(text: "раз два", modelName: "Whisper", source: .microphone)
        store.add(text: "три четыре пять", modelName: "Whisper", source: .file)
        store.add(text: "шесть", modelName: "Whisper", source: nil)

        let summary1 = store.todaySummary(calendar: calendar, now: now)
        #expect(summary1.dayStart == calendar.startOfDay(for: now))
        #expect(summary1.dictationsCount == 2)
        #expect(summary1.wordsCount == 3)
        #expect(summary1.microphoneDictationsCount == 1)
        #expect(summary1.microphoneWordsCount == 2)

        // Calling again on the same day returns identical cached summary.
        let summary2 = store.todaySummary(calendar: calendar, now: now)
        #expect(summary2 == summary1)

        // Mutating via add invalidates the cache.
        store.add(text: "семь восемь девять", modelName: "Whisper", source: .microphone)
        let afterAdd = store.todaySummary(calendar: calendar, now: now)
        #expect(afterAdd.dictationsCount == 3)
        #expect(afterAdd.wordsCount == 6)
        #expect(afterAdd.microphoneDictationsCount == 2)
        #expect(afterAdd.microphoneWordsCount == 5)

        // Rolling over to the next day recomputes for the new dayStart.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let nextDay = store.todaySummary(calendar: calendar, now: tomorrow)
        #expect(nextDay.dayStart == calendar.startOfDay(for: tomorrow))
        #expect(nextDay.dictationsCount == 0)
        #expect(nextDay.microphoneDictationsCount == 0)

        // Removing an item invalidates the cache.
        let idToRemove = store.items.first!.id
        store.remove(id: idToRemove)
        let afterRemove = store.todaySummary(calendar: calendar, now: now)
        #expect(afterRemove.dictationsCount == 2)
        #expect(afterRemove.microphoneDictationsCount == 1)
        #expect(afterRemove.microphoneWordsCount == 2)

        // Clearing invalidates the cache.
        store.clear()
        let afterClear = store.todaySummary(calendar: calendar, now: now)
        #expect(afterClear.dictationsCount == 0)
        #expect(afterClear.wordsCount == 0)
        #expect(afterClear.microphoneDictationsCount == 0)
    }

    @MainActor
    @Test("DictationCoordinator reports status, icon, inputSummary, and updates phaseMirror")
    func dictationCoordinatorBasics() {
        let coordinator = DictationCoordinator()
        let ready = ModelLoadState.ready
        let notLoaded = ModelLoadState.notLoaded

        #expect(coordinator.phase == .idle)
        #expect(!coordinator.phaseMirror.isRecording)
        #expect(!coordinator.phaseMirror.canCancel)
        #expect(coordinator.menuBarIconName(modelState: notLoaded) == "mic")
        #expect(coordinator.menuBarIconName(modelState: ready) == "mic.fill")
        #expect(coordinator.menuBarStatusText(modelState: ready) == ready.statusText)

        coordinator.phase = .recording
        #expect(coordinator.phaseMirror.isRecording)
        #expect(coordinator.phaseMirror.canCancel)
        #expect(coordinator.menuBarIconName(modelState: ready) == "waveform.circle.fill")
        #expect(coordinator.menuBarStatusText(modelState: ready) == "Идёт запись…")

        coordinator.phase = .transcribing
        #expect(!coordinator.phaseMirror.isRecording)
        #expect(coordinator.phaseMirror.canCancel)
        #expect(coordinator.menuBarIconName(modelState: ready) == "ellipsis.circle.fill")

        coordinator.phase = .inserting
        #expect(coordinator.menuBarIconName(modelState: ready) == "checkmark.circle.fill")

        coordinator.isKeyboardCleanActive = true
        #expect(coordinator.menuBarIconName(modelState: ready) == "keyboard.badge.ellipsis")
        #expect(coordinator.menuBarStatusText(modelState: ready) == "Чистка клавиатуры")

        #expect(coordinator.inputSummary(selectedDeviceUID: "") == "Нет доступных устройств")
        let device = AudioInputDevice(id: 1, uid: "mic-1", name: "Built-in Mic")
        coordinator.inputDevices = [device]
        coordinator.defaultInputName = "Built-in Mic"
        #expect(coordinator.inputSummary(selectedDeviceUID: "") == "Built-in Mic")
        #expect(coordinator.inputSummary(selectedDeviceUID: "mic-1") == "Built-in Mic")
        #expect(coordinator.inputSummary(selectedDeviceUID: "missing") == "Недоступен · Built-in Mic")
    }

    @MainActor
    @Test("SettingsStore persists to isolated UserDefaults, clamps volumes/intensity, and backs up corrupted dictionary")
    func settingsStorePersistenceAndClamping() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let corrupted = Data("{bad-json".utf8)
        defaults.set(corrupted, forKey: SettingsStore.Keys.smartDictionaryEntries)

        let store = SettingsStore(defaults: defaults)
        #expect(store.smartDictionaryEntries.isEmpty)
        #expect(defaults.data(forKey: SettingsStore.smartDictionaryBackupKey) == corrupted)

        store.startSoundVolume = 2.5
        store.stopSoundVolume = -0.3
        store.glassIntensity = 1.7
        #expect(store.startSoundVolume == 1.0)
        #expect(store.stopSoundVolume == 0.0)
        #expect(store.glassIntensity == 1.0)

        store.settingsModel.flush()
        #expect(defaults.double(forKey: SettingsStore.Keys.startSoundVolume) == 1.0)
        #expect(defaults.double(forKey: SettingsStore.Keys.stopSoundVolume) == 0.0)
        #expect(defaults.double(forKey: SettingsStore.Keys.glassIntensity) == 1.0)

        store.hotkeyPreset = .rightOption
        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.hotkeyPreset == .rightOption)
        #expect(reloaded.startSoundVolume == 1.0)
        #expect(reloaded.stopSoundVolume == 0.0)
        #expect(reloaded.glassIntensity == 1.0)
    }

    @MainActor
    @Test("Narrow stores isolate objectWillChange notifications")
    func storeNotificationIsolation() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        let modelStore = ModelStore(defaults: defaults)
        let dictation = DictationCoordinator()
        var cancellables: Set<AnyCancellable> = []

        var settingsChanges = 0
        var modelChanges = 0
        var dictationChanges = 0

        settings.objectWillChange.sink { settingsChanges += 1 }.store(in: &cancellables)
        modelStore.objectWillChange.sink { modelChanges += 1 }.store(in: &cancellables)
        dictation.objectWillChange.sink { dictationChanges += 1 }.store(in: &cancellables)

        settings.glassIntensity = 0.25
        #expect(settingsChanges == 1)
        #expect(modelChanges == 0)
        #expect(dictationChanges == 0)

        dictation.phase = .recording
        #expect(settingsChanges == 1)
        #expect(modelChanges == 0)
        #expect(dictationChanges == 1)

        modelStore.modelState = .ready
        #expect(settingsChanges == 1)
        #expect(modelChanges == 1)
        #expect(dictationChanges == 1)
    }
}
