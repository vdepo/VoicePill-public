import AppKit
import Testing
@testable import VoicePill

@MainActor struct HotkeyLifecycleTests {
    private func key(_ manager: HotkeyManager, down: Bool) -> Bool {
        manager.processEvent(isKeyDown: down, isKeyUp: !down, isFlagsChanged: false,
                             keyCode: HotkeyPreset.f5.keyCode, modifiers: [], isRepeat: false)
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test func hybridUsesKeyTimestampsAcrossAudioStartup() async {
        for held in [false, true] {
            let manager = HotkeyManager()
            manager.mode = .hybrid
            manager.preset = .f5
            var actions = [String]()
            manager.onStartRecording = { actions.append("start") }
            manager.onStopRecording = { actions.append("stop") }
            for down in [true, false] {
                if !down && !held {
                    // Simulate key-up reaching the main run loop late.
                    try? await Task.sleep(for: .milliseconds(350))
                }
                let timestamp = down ? 10.0 : (held ? 10.6 : 10.03)
                let consumed = manager.processEvent(isKeyDown: down, isKeyUp: !down, isFlagsChanged: false,
                                                    keyCode: HotkeyPreset.f5.keyCode, modifiers: [],
                                                    isRepeat: false, eventTime: timestamp)
                #expect(consumed)
            }
            await drainMainQueue()
            #expect(actions == (held ? ["start", "stop"] : ["start"]))
        }
    }

    @Test func hybridAutoStopOnlyStartsAfterRelease() {
        let manager = HotkeyManager()
        manager.mode = .hybrid
        manager.preset = .f5
        var detector = DictationSilenceAutoStop()
        #expect(key(manager, down: true))
        #expect(!manager.allowsSilenceAutoStop)
        let stop1 = detector.update(level: 0.1, now: 0, delay: 3, canStop: manager.allowsSilenceAutoStop)
        #expect(!stop1)
        let stop2 = detector.update(level: 0, now: 1, delay: 3, canStop: manager.allowsSilenceAutoStop)
        #expect(!stop2)
        let stop3 = detector.update(level: 0, now: 5, delay: 3, canStop: manager.allowsSilenceAutoStop)
        #expect(!stop3)
        #expect(key(manager, down: false))
        #expect(manager.allowsSilenceAutoStop)
        let stop4 = detector.update(level: 0, now: 5, delay: 3, canStop: manager.allowsSilenceAutoStop)
        #expect(!stop4)
        let stop5 = detector.update(level: 0, now: 8, delay: 3, canStop: manager.allowsSilenceAutoStop)
        #expect(stop5)
    }

    @Test func quietSpeechBreaksTheSilenceTimer() {
        var detector = DictationSilenceAutoStop()
        let stop6 = detector.update(level: 0.1, now: 0, delay: 3, canStop: true)
        #expect(!stop6)
        let stop7 = detector.update(level: 0, now: 1, delay: 3, canStop: true)
        #expect(!stop7)
        let stop8 = detector.update(level: 0.05, now: 3, delay: 3, canStop: true)
        #expect(!stop8)
        let stop9 = detector.update(level: 0, now: 4, delay: 3, canStop: true)
        #expect(!stop9)
        let stop10 = detector.update(level: 0, now: 7, delay: 3, canStop: true)
        #expect(stop10)
    }

    @Test func recoveredHoldWaitsForReleaseAndStopsExactlyOnce() async {
        let manager = HotkeyManager()
        manager.mode = .hold
        manager.preset = .f5
        var actions = [String]()
        manager.onStartRecording = { actions.append("start") }
        manager.onStopRecording = { actions.append("stop") }
        manager.onCancelRecording = { actions.append("cancel") }
        #expect(key(manager, down: true))
        manager.handleTapInterruption(type: .tapDisabledByUserInput, recovered: true)
        await drainMainQueue()
        #expect(actions == ["start"])
        #expect(key(manager, down: false))
        #expect(!key(manager, down: false))
        await drainMainQueue()
        #expect(actions == ["start", "stop"])
    }

    @Test func unrecoveredHoldCancelsWithoutWaitingForMissingRelease() async {
        let manager = HotkeyManager()
        manager.mode = .hold
        manager.preset = .f5
        var cancelled = 0
        manager.onCancelRecording = { cancelled += 1 }
        #expect(key(manager, down: true))
        manager.handleTapInterruption(type: .tapDisabledByUserInput, recovered: false)
        #expect(!key(manager, down: false))
        await drainMainQueue()
        #expect(cancelled == 1)
    }

    @Test func keyboardCleanSwallowsReleaseButAllowsNextPress() async {
        let manager = HotkeyManager()
        manager.mode = .hold
        manager.preset = .f5
        var actions = [String]()
        manager.onStartRecording = { actions.append("start") }
        manager.onStopRecording = { actions.append("stop") }
        #expect(key(manager, down: true))
        await drainMainQueue()
        manager.resetForKeyboardClean()
        // No release arrives while the cleaning lock is active.
        #expect(key(manager, down: true))
        #expect(key(manager, down: false))
        await drainMainQueue()
        #expect(actions == ["start", "start", "stop"])
    }
}
