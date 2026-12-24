import Foundation
import Testing
@testable import VoicePill

struct WhisperRecordingGateTests {
    @Test func rejectsEvenLoudAccidentalTapsBelow350Milliseconds() {
        #expect(WhisperRecordingGate.evaluate([]) == .tooShort)
        let loud = [Float](repeating: 0.6, count: 5_599)
        #expect(WhisperRecordingGate.containsSignal(loud))
        #expect(WhisperRecordingGate.evaluate(loud) == .tooShort)
        #expect(WhisperRecordingGate.evaluate(loud + [0.6]) == .transcribe)
    }

    @Test func silenceAndInvalidPCMDoNotTriggerWhisper() {
        let silence = [Float](repeating: 0, count: 5_600)
        #expect(WhisperRecordingGate.evaluate(silence) == .silence)
        var invalid = [Float](repeating: 0, count: 16_000 * 24)
        invalid[0] = .nan
        invalid[12_000] = .infinity
        invalid[invalid.count - 1] = -.infinity
        #expect(!WhisperRecordingGate.containsSignal(invalid))
        #expect(WhisperRecordingGate.evaluate(invalid) == .silence)
    }

    @Test func chunkedAudioUsesWholeSessionDurationAndKeepsCommittedSpeech() {
        let silence = [Float](repeating: 0, count: 800)
        let tail = [Float](repeating: 0.001, count: 3_200)
        #expect(WhisperRecordingGate.evaluate(tail) == .tooShort)
        #expect(WhisperRecordingGate.evaluate(tail, totalSampleCount: 48_000) == .transcribe)
        #expect(WhisperRecordingGate.evaluate(silence, totalSampleCount: 48_000) == .silence)
        #expect(WhisperRecordingGate.evaluate(silence, totalSampleCount: 48_000, hadSpeechChunk: true) == .transcribe)
    }

    @Test func quietWordAtTailSurvivesLongLeadingSilence() {
        let quiet = (0..<960).map { $0 % 80 < 40 ? Float(0.001) : -0.001 }
        let phrase = [Float](repeating: 0, count: 16_000 * 2 + 17) + quiet
        #expect(WhisperRecordingGate.containsSignal(quiet))
        #expect(WhisperRecordingGate.evaluate(phrase) == .transcribe)
    }
}

@MainActor struct NativeExperienceTests {
    @Test func hiddenIdlePillDoesNotNeedARenderTree() {
        #expect(!PillPresentation.shouldRender(phase: .idle, hasMessage: false, isHiding: false))
        #expect(PillPresentation.shouldRender(phase: .idle, hasMessage: true, isHiding: false))
        #expect(PillPresentation.shouldRender(phase: .idle, hasMessage: false, isHiding: true))
        for phase in [DictationPhase.recording, .transcribing, .inserting] {
            #expect(PillPresentation.shouldRender(phase: phase, hasMessage: false, isHiding: false))
        }
    }

    @Test func copyAcknowledgesOnlySuccessfulWritesAndCanBeRetried() {
        var recent = RecentDictations()
        let id = UUID()
        let text = "Пример\nв две строки 🎙️"
        recent.record(id: id, text: text, source: .microphone, isPrivate: false, partial: false)
        var writes = [String]()
        let failure = recent.copyLatest(id: id, whilePrivate: false, idle: true, keyboardLocked: false) {
            writes.append($0)
            return false
        }
        #expect(failure == nil)
        #expect(recent.items.first?.text == text)
        let success = recent.copyLatest(id: id, whilePrivate: false, idle: true, keyboardLocked: false) {
            writes.append($0)
            return true
        }
        #expect(success == .copied)
        #expect(writes == [text, text])
        #expect(recent.items.first?.id == id)
    }

    @Test func staleOrUnsafeMenuActionsNeverReachClipboard() {
        var recent = RecentDictations()
        let previous = UUID(), current = UUID()
        for id in [previous, current] {
            recent.record(id: id, text: "Фраза", source: .microphone, isPrivate: false, partial: false)
        }
        for (id, privacy, idle, locked) in [(previous, false, true, false), (current, true, true, false),
                                            (current, false, false, false), (current, false, true, true)] {
            let result = recent.copyLatest(id: id, whilePrivate: privacy, idle: idle, keyboardLocked: locked) { _ in
                Issue.record("Ineligible action wrote to the clipboard")
                return true
            }
            #expect(result == nil)
        }
    }

    @Test func recoveryNoticeIsDistinctFromDeliveryAndRespectsPreferences() {
        let outcome = OverlayEvent.delivery(.copied, repeating: false, partial: false)
        #expect(outcome == .copied)
        #expect(outcome?.presentation.label == "Скопировано в буфер")
        #expect(OverlayEvent.delivery(.unavailable, repeating: false, partial: false) != .copied)
        #expect(OverlayEvent.delivery(.protected, repeating: true, partial: false) != .copied)
        #expect(OverlayPreferences(mode: .important).allows(.copied))
        #expect(!OverlayPreferences(mode: .off).allows(.copied))
    }
}
