import AVFoundation
import Foundation
import Testing
@testable import VoicePill

// Explicit local-only probes: no microphone, AppState, general pasteboard or real history.
struct FilePerformanceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_LONG_STREAM"] == "1"))
    func tenMinuteStreamRetainsMarkers() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let markers = [1, 300, 599]
        try makeMarkers(at: url, seconds: 600, markers: markers)
        let stream = try await StreamingMedia(url, track: 0, subtitles: true)
        var offsets = [Double]()
        var previous = 0.0, count = 0, maxFrames = 0
        while let chunk = try await stream.next() {
            #expect(abs(chunk.start - previous) < 0.0001)
            for i in chunk.samples.indices where chunk.samples[i] > 0.5 {
                offsets.append(chunk.start + Double(i) / 16_000)
            }
            count += 1
            previous = chunk.end
            maxFrames = max(maxFrames, chunk.samples.count)
        }
        try #require(offsets.count == markers.count)
        let drift = zip(offsets, markers).map { abs($0 - Double($1)) * 1000 }
        print("VP_LONG chunks=\(count) maxFrames=\(maxFrames) end=\(previous) markerErrorMs=\(drift)")
        #expect(drift.allSatisfy { $0 < 0.1 })
        #expect(abs(previous - 600) < 0.001)
        #expect(maxFrames <= 112_000)
    }

    private func makeMarkers(at url: URL, seconds: Int, markers: [Int]) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        pcm.frameLength = 16_000
        let channel = try #require(pcm.floatChannelData?[0])
        channel.update(repeating: 0, count: 16_000)
        for t in 0..<seconds {
            channel[0] = markers.contains(t) ? 0.8 : 0
            try file.write(from: pcm)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_CONTENTION_FIXTURES"] != nil))
    func syntheticWhisperContention() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VOICEPILL_CONTENTION_FIXTURES"])
        let fixtures = URL(fileURLWithPath: path)
        let engine = WhisperEngine()
        try #require(engine.isCachedLocally())
        try await engine.prepareModel { _ in }
        let a = try await StreamingMedia(fixtures.appendingPathComponent("A.wav"), track: 0, subtitles: false)
        let c = try await StreamingMedia(fixtures.appendingPathComponent("C2.wav"), track: 0, subtitles: false)
        let shortChunk = try await a.next()
        let fileChunk = try await c.next()
        let short = try #require(shortChunk?.samples)
        let long = try #require(fileChunk?.samples)
        let reference = try await engine.transcribeRaw(samples: short)
        try #require(!reference.isEmpty)
        for _ in 0..<3 {
            let trace = DictationTiming()
            trace.mark("stopIntent")
            let output = try await DictationTiming.$current.withValue(trace) {
                try await engine.transcribeRaw(samples: short)
            }
            trace.mark("rawReady")
            #expect(output == reference)
            let marks = trace.events
            let start = try #require(marks["stopIntent"])
            let end = try #require(marks["rawReady"])
            print("VP_H control totalMs=\(Double(end - start) / 1e6) match=\(output == reference)")
        }
        let split = try await StreamingMedia(fixtures.appendingPathComponent("C2.wav"), track: 0, subtitles: true)
        var fragments = [[Float]]()
        while let chunk = try await split.next() { fragments.append(chunk.samples) }
        try #require(fragments.count > 1)
        let full = try await engine.transcribeRaw(samples: long)
        var splitText = [String]()
        for fragment in fragments {
            splitText.append(try await engine.transcribeRaw(samples: fragment))
        }
        let sameFileText = full == splitText.joined(separator: " ")
        print("VP_H fragments=\(fragments.map(\.count)) sameFileText=\(sameFileText)")
        for payload in [long, fragments[0]] {
            for delay in [0, 200, 1600] {
                for _ in 0..<3 {
                    let file = DictationTiming(), phrase = DictationTiming()
                    let worker = Task {
                        try await DictationTiming.$current.withValue(file) {
                            try await engine.transcribeRaw(samples: payload)
                        }
                    }
                    defer { worker.cancel() }
                    for _ in 0..<500 where file.events["decodeBegin"] == nil {
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    try #require(file.events["decodeBegin"] != nil)
                    try await Task.sleep(for: .milliseconds(delay))
                    phrase.mark("stopIntent")
                    let output = try await DictationTiming.$current.withValue(phrase) {
                        try await engine.transcribeRaw(samples: short)
                    }
                    phrase.mark("rawReady")
                    _ = try await worker.value
                    let marks = phrase.events
                    let acquired = try #require(marks["lockAcquired"])
                    let end = try #require(file.events["decodeEnd"])
                    #expect(acquired >= end)
                    #expect(output == reference)
                    let lockMs = Double(acquired - (try #require(marks["lockRequested"]))) / 1e6
                    let totalMs = Double((try #require(marks["rawReady"])) - (try #require(marks["stopIntent"]))) / 1e6
                    print("VP_H frames=\(payload.count) delayMs=\(delay) lockMs=\(lockMs) totalMs=\(totalMs) match=\(output == reference)")
                }
            }
        }
        // A deferred admission must unwind the lock without starting a decode.
        let trace = DictationTiming()
        do {
            _ = try await DictationTiming.$current.withValue(trace) {
                try await engine.transcribeRaw(samples: long, beforeDecode: { throw FileDecodeDeferred() })
            }
            Issue.record("Deferred file entered the decoder")
        } catch is FileDecodeDeferred {}
        #expect(trace.events["lockAcquired"] != nil && trace.events["decodeBegin"] == nil)
        let resumed = try await engine.transcribeRaw(samples: short)
        #expect(resumed == reference)
    }
}
