import AVFoundation
import Testing
@testable import VoicePill

struct DictationInputPolicyTests {
    private let mac = AudioInputDevice(id: 1, uid: "mac", name: "MacBook Air Microphone")
    private let pods = AudioInputDevice(id: 2, uid: "pods", name: "AirPods Pro")
    private let usb = AudioInputDevice(id: 3, uid: "external", name: "USB")

    @Test func pinnedOnlyWithHeadsetAndBuiltInMic() {
        func pin(_ inputs: [AudioInputDevice], output: String = "", model: String = "") -> AudioInputDevice? {
            DictationInputPolicy.pinnedMicrophone(inputs: inputs, output: 4, label: { _ in output },
                                                  model: { $0 == 4 ? model : "" }, builtIn: { $0 == 1 })
        }
        #expect(pin([usb, pods, mac]) == mac)
        #expect(pin([mac, usb], output: "Air Pods Max") == mac)
        #expect(pin([usb, mac], model: "AppleAirPodsPro2") == mac)
        #expect(pin([mac, usb]) == nil)
        #expect(pin([pods, usb]) == nil)
    }

    @Test func staleRouteAndSystemAggregate() {
        let inputs = [mac, pods]
        #expect(DictationInputPolicy.needsSwitch(desired: 1, initial: 2, system: 1, inputs: inputs))
        #expect(!DictationInputPolicy.needsSwitch(desired: 1, initial: 1, system: 2, inputs: inputs))
        #expect(!DictationInputPolicy.needsSwitch(desired: 1, initial: 99, system: 1, inputs: inputs))
        #expect(!DictationInputPolicy.routeMatches(desired: 1, actual: 99, system: 2, inputs: inputs))
        #expect(!DictationInputPolicy.routeMatches(desired: 1, actual: nil, system: 2, inputs: inputs))
        #expect(!DictationInputPolicy.routeMatches(desired: 1, actual: 2, system: 1, inputs: inputs))
    }

    @Test func finalBufferArrivingDuringStopIsDrainedOnce() {
        let ring = AudioRingBuffer(capacity: 16)
        var scheduled = false
        ring.waitForFinalWrite {
            if !scheduled {
                scheduled = true
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(10)) {
                    _ = [Float(0.1), 0.2, 0].withUnsafeBufferPointer { ring.write($0) }
                }
            }
            return true
        }
        var pcm = [Float]()
        #expect(ring.drain(into: &pcm) == 3)
        #expect(pcm == [0.1, 0.2, 0])
        #expect(ring.drain(into: &pcm) == 0)
    }

    @Test func watchdogRejectsSilenceWithFramesAndRetiredTaps() {
        #expect(DictationInputPolicy.missingAudio(active: 7, expected: 7, received: 6))
        #expect(!DictationInputPolicy.missingAudio(active: 7, expected: 7, received: 7))
        #expect(!DictationInputPolicy.missingAudio(active: 0, expected: 7, received: 6))
        #expect(!DictationInputPolicy.missingAudio(active: 8, expected: 7, received: 6))
    }
}

private actor DecoderScript {
    var inputs = [[Float]]()
    var replies: [String?]
    init(_ replies: [String?]) { self.replies = replies }
    func call(_ pcm: [Float]) throws -> String {
        inputs.append(pcm)
        guard !replies.isEmpty, let reply = replies.removeFirst() else { throw URLError(.cannotDecodeContentData) }
        return reply
    }
}

struct DictationRecoveryTests {
    private let speech = [Float](repeating: 0.001, count: 960)
    private let silence = [Float](repeating: 0, count: 16_000)

    @Test func quietWordAfterPauseAndImmediateStop() {
        let phrase = [Float](repeating: 0.1, count: 8_000) + silence + speech
        #expect(WhisperEngine.trimSilence(phrase).count < phrase.count)
        #expect(WhisperEngine.trimSilence(phrase, dictation: true) == phrase)
        #expect(WhisperEngine.trimSilence(speech, dictation: true) == speech)
        #expect(WhisperEngine.trimSilence(silence, dictation: true).isEmpty)
    }

    @Test func standaloneAndShortTailReuseOriginalPCM() async throws {
        for pcm in [speech, silence + speech] {
            let script = DecoderScript([" \n", "слово"])
            let result = try await WhisperDictation.finish(pending: pcm, offset: 0, background: nil) {
                try await script.call($0)
            }
            #expect(result.text == "слово" && !result.partial)
            #expect(await script.inputs == [pcm, pcm])
        }
    }

    @MainActor @Test func failedMiddleAndRecoveredTailPreserveOrderAndWarnOnce() async throws {
        let session = BackgroundChunkSession()
        let script = DecoderScript(["первый", nil, " ", "третий", nil, "конец"])
        for index in 1...3 {
            session.enqueueChunk(samples: speech, newCommittedOffset: index * speech.count) { pcm in
                try await WhisperDictation.decodeSpeech(pcm) { try await script.call($0) }
            }
        }
        let result = try await WhisperDictation.finish(pending: speech, offset: session.committedSampleOffset,
                                                       background: session.collectPendingChunks()) {
            try await script.call($0)
        }
        #expect(result.partial && result.text == "первый третий конец")
        #expect(await script.inputs.count == 6)
        let history = DictationHistoryStore(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        history.add(text: result.text, modelName: "Whisper", source: .microphone, status: "Частично")
        var packets = [String]()
        let local = PasteService.LocalReceiver(validate: { _ in .pending }, insert: { packets.append($0) })
        let service = PasteService(local: local)
        var events = [OverlayEvent]()
        defer { local.pasteboard.releaseGlobally() }
        let delay = service.paste(text: result.text, smooth: false, destination: .currentCursor) { status in
            if let event = OverlayEvent.delivery(status, repeating: false, partial: result.partial) { events.append(event) }
        }
        try await Task.sleep(nanoseconds: delay)
        await service.waitUntilFinished()
        service.restorePendingClipboard()
        #expect(events == [.partial])
        #expect(history.items.map(\.text) == [result.text])
        #expect(packets == [result.text])
    }

    @Test func exhaustedTailRetainsPrefixAndSilenceNeverRetries() async throws {
        let background = BackgroundChunkSession.ChunkOutcome(
            chunks: [.init(text: "начало", sampleRange: 0..<960)], firstError: nil)
        let script = DecoderScript([nil, ""])
        for pcm in [silence, speech] {
            let result = try await WhisperDictation.finish(pending: pcm, offset: 960, background: background) {
                try await script.call($0)
            }
            #expect(result.text == "начало")
            #expect(result.partial == (pcm == speech))
        }
        #expect(await script.inputs == [speech, speech])
    }

    @Test func noSuccessThrowsAndCancellationNeverRetries() async {
        let script = DecoderScript(["", ""])
        await #expect(throws: WhisperDictation.EmptyTranscript.self) {
            _ = try await WhisperDictation.finish(pending: speech, offset: 0, background: nil) { try await script.call($0) }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await WhisperDictation.decodeSpeech(speech) { pcm in
                _ = try? await script.call(pcm)
                throw CancellationError()
            }
        }
        #expect(await script.inputs.count == 3)
    }

    @Test func delayedModelBoundariesAndOverlap() async throws {
        let config = WhisperRecordingGate.chunkConfig
        let pcm = [Float](repeating: 0.2, count: 16_000 * 56)
        let script = DecoderScript(["первый мост", "мост второй общий стык", "общий стык конец"])
        let result = try await WhisperDictation.finish(pending: pcm, offset: 0, background: nil) {
            try await script.call($0)
        }
        let sizes = await script.inputs.map(\.count)
        #expect(sizes.count == 3 && sizes.allSatisfy { $0 <= config.maxChunkSamples })
        #expect(sizes.reduce(0, +) == pcm.count + 2 * config.hardCapOverlapSamples)
        #expect(!result.partial && result.text == "первый мост второй общий стык конец")
    }

    @Test func alreadyDecodedOverlapFollowedBySilenceIsNotResubmitted() async throws {
        let background = BackgroundChunkSession.ChunkOutcome(
            chunks: [.init(text: "конец", sampleRange: 0..<9_600)], firstError: nil)
        let result = try await WhisperDictation.finish(pending: speech + silence, offset: 8_640, background: background) { _ in
            Issue.record("Duplicate decode")
            return ""
        }
        #expect(!result.partial && result.text == "конец")
    }
}

// Local integration run with scripts/replay_fixtures.sh and a cached model.
// The source is macOS speech synthesis, never the microphone or user history.
@Test(.enabled(if: ProcessInfo.processInfo.environment["VP_RECOVERY_FIXTURES"] != nil))
func whisperRecoveryReplay() async throws {
    let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["VP_RECOVERY_FIXTURES"]))
    func read(_ name: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: dir.appendingPathComponent(name + ".wav"))
        try #require(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
    let engine = WhisperEngine()
    try #require(engine.isCachedLocally())
    try await engine.prepareModel { _ in }
    let a = try read("C2")
    let b = try read("C")
    let pause = [Float](repeating: 0, count: 16_000)
    for count in [1, 4] {
        var pcm = [Float]()
        for _ in 0..<count { pcm += a + pause }
        pcm += b
        let result = try await WhisperDictation.finish(pending: pcm, offset: 0, background: nil) {
            try await engine.transcribeRaw(samples: $0, dictation: true)
        }
        let text = result.text.lowercased()
        let first = text.contains("утром")
        let last = text.contains("ужин")
        print("Synthetic replay seconds=\(Double(pcm.count) / 16000) first=\(first) last=\(last) partial=\(result.partial)")
        #expect(first && last && !result.partial)
    }
}
