import AppKit
import Carbon.HIToolbox
import Testing
@testable import VoicePill

@Suite("Repeat keyboard shortcut")
@MainActor
struct RepeatKeyTests {
    private let shortcut = UInt16(kVK_F6)
    private let modifiers: NSEvent.ModifierFlags = [.control, .command, .shift]

    @Test
    func presetsUseDistinctFunctionKeysAndExactModifiers() {
        #expect(HotkeyManager().repeatKey == .off)
        #expect(RepeatKey.allCases.count == 3)
        for (preset, code) in [(RepeatKey.controlCommandShiftF6, kVK_F6), (.controlCommandShiftF7, kVK_F7)] {
            #expect(preset.matches(keyCode: UInt16(code), modifiers: modifiers))
            #expect(preset.matches(keyCode: UInt16(code), modifiers: modifiers.union(.function)))
            #expect(!preset.matches(keyCode: UInt16(code), modifiers: modifiers.subtracting(.shift)))
            #expect(!preset.matches(keyCode: UInt16(code), modifiers: modifiers.union(.option)))
            #expect(!preset.matches(keyCode: UInt16(kVK_ANSI_V), modifiers: modifiers))
            #expect(!HotkeyPreset.allCases.contains { preset.matches(keyCode: $0.keyCode, modifiers: $0.requiredModifiers) })
        }
    }

    @Test
    func tapCapturesBeforePastingAndConsumesAutoRepeat() async {
        let manager = HotkeyManager()
        var actions: [String] = []
        manager.repeatKey = .controlCommandShiftF6
        manager.repeatPreviews = { ["Кириллица 🎉"] }
        manager.onRepeatBegin = { actions.append("capture") }
        manager.onRepeat = { actions.append("paste \($0)") }

        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers, uptime: 1))
        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers, isRepeat: true, uptime: 1.1))
        #expect(manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: shortcut, modifiers: [], uptime: 1.2))
        #expect(!manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: shortcut, modifiers: [], uptime: 1.25))
        await flushMainQueue()
        #expect(actions == ["capture", "paste 0"])
    }

    @Test
    func holdWaitsForConfirmationAndNavigationStopsAtFifthEntry() async {
        let manager = HotkeyManager()
        var pasted: [Int] = []
        manager.repeatKey = .controlCommandShiftF6
        manager.repeatPreviews = { (0..<7).map(String.init) }
        manager.onRepeat = { pasted.append($0) }

        _ = manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers, uptime: 1)
        #expect(manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: shortcut, modifiers: [], uptime: 1.5))
        #expect(pasted.isEmpty)
        let down = UInt16(kVK_DownArrow)
        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: down, modifiers: []))
        for _ in 0..<6 {
            #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: down, modifiers: [], isRepeat: true))
        }
        #expect(manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: down, modifiers: []))
        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: UInt16(kVK_Return), modifiers: []))
        await flushMainQueue()
        #expect(pasted == [4])
    }

    @Test
    func emptyOrBusyDoesNotConsumeShortcutAndCancellationDiscardsIt() async {
        let manager = HotkeyManager()
        var previews: [String] = []
        var pasted = false
        manager.repeatKey = .controlCommandShiftF6
        manager.repeatPreviews = { previews }
        manager.onRepeat = { _ in pasted = true }

        #expect(!manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers))
        previews = ["первая"]
        #expect(!manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers, isBusy: true))
        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers))
        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: UInt16(kVK_Escape), modifiers: []))
        #expect(manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: shortcut, modifiers: []))

        #expect(manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers))
        manager.handleSystemInterruption()
        #expect(!manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: shortcut, modifiers: []))
        await flushMainQueue()
        #expect(!pasted)
    }

    @Test
    func historyChangeBeforeConfirmationDoesNotShiftSelection() async {
        let manager = HotkeyManager()
        var previews = ["первая", "вторая"]
        var pasted = false
        manager.repeatKey = .controlCommandShiftF6
        manager.repeatPreviews = { previews }
        manager.onRepeat = { _ in pasted = true }

        _ = manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: shortcut, modifiers: modifiers, uptime: 1)
        _ = manager.handleRepeatKeyEvent(isKeyDown: false, keyCode: shortcut, modifiers: [], uptime: 1.5)
        _ = manager.handleRepeatKeyEvent(isKeyDown: true, keyCode: UInt16(kVK_Return), modifiers: [])
        previews.removeFirst()
        await flushMainQueue()
        #expect(!pasted)
    }

    @Test
    func reconfiguringHeldShortcutFinishesOnlyTheOldHoldOnce() async {
        let manager = HotkeyManager()
        var stops = 0
        manager.isRecordingProvider = { true }
        manager.onStopRecording = { stops += 1 }
        manager.mode = .hold
        manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: Date(), startedByThisPress: true)
        manager.mode = .toggle
        manager.preset = .controlSpace
        await flushMainQueue()
        #expect(stops == 1)

        manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: Date().addingTimeInterval(-1), startedByThisPress: true)
        manager.mode = .hybrid
        await flushMainQueue()
        #expect(stops == 1)

        manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: Date().addingTimeInterval(-1), startedByThisPress: true)
        manager.preset = .f5
        manager.handleSystemInterruption()
        await flushMainQueue()
        #expect(stops == 2)
    }

    private func flushMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
