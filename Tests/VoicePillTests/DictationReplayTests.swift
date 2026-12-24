import AVFoundation
import CryptoKit
import Testing
@testable import VoicePill

private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

@Test @MainActor func dictationReplay() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["VP_SERIES"] else { return }
    let dir = URL(fileURLWithPath: path)
    let engine = WhisperEngine()
    try #require(engine.isCachedLocally())
    let cold = DispatchTime.now().uptimeNanoseconds
    try await engine.prepareModel { _ in }
    let ready = DispatchTime.now().uptimeNanoseconds
    let cases = (env["VP_CASES"] ?? "A").components(separatedBy: ",")
    var log = Data()
    for i in 0...(Int(env["VP_COUNT"] ?? "3") ?? 3) {
        for name in i == 0 ? ["A"] : cases {
            let url = dir.deletingLastPathComponent().appendingPathComponent("fixtures/\(name == "D" ? "C" : name).wav")
            let file = try AVAudioFile(forReading: url)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            try #require(file.processingFormat.sampleRate == 16000 && file.processingFormat.channelCount == 1)
            var pcm = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            if name == "D" { pcm = Array(repeating: pcm, count: 5).flatMap { $0 } }
            let trace = DictationTiming()
            let session = BackgroundChunkSession()
            let config = AudioPauseChunker.Config.whisper
            var chunks = 0
            if pcm.count >= config.minChunkSamples {
                for end in stride(from: 6400, to: pcm.count, by: 6400) {
                    try await Task.sleep(nanoseconds: 400_000_000)
                    let start = session.committedSampleOffset
                    guard end - start >= config.minChunkSamples,
                          let cut = AudioPauseChunker.findSplitPoint(in: Array(pcm[start..<end]), config: config) else { continue }
                    if !cut.hasSpeech {
                        session.advanceOffsetWithoutTranscription(to: start + cut.cutOffsetInBuffer)
                        continue
                    }
                    chunks += 1
                    let index = chunks
                    trace.mark("chunkQueued\(index)")
                    session.enqueueChunk(samples: Array(pcm[start..<(start + cut.cutOffsetInBuffer)]), newCommittedOffset: start + cut.nextOffsetInBuffer) { samples in
                        defer { trace.mark("chunkDone\(index)") }
                        return try await engine.transcribeRaw(samples: samples)
                    }
                }
                try await Task.sleep(nanoseconds: UInt64((pcm.count - 1) % 6400 + 1) * 62500)
            }
            trace.mark("stopIntent")
            let outcome = try await session.collectPendingChunks()
            if outcome.texts.isEmpty, let error = outcome.firstError { throw error }
            var parts = outcome.chunks
            trace.mark("pendingDone")
            var tail = Array(pcm.dropFirst(session.committedSampleOffset))
            let tailRange = (pcm.count - tail.count)..<pcm.count
            var vad = AudioPauseChunker.Config.default
            vad.speechPresenceRMS = 0.0025
            if !session.hasCommittedAudio || (tail.count >= 1600 && AudioPauseChunker.hasSpeech(tail, config: vad)) {
                if session.hasCommittedAudio && tail.count < 3200 { tail += Array(repeating: 0, count: 3200 - tail.count) }
                let samples = tail
                let decoded = try await DictationTiming.$current.withValue(trace) {
                    try await engine.transcribeRaw(samples: samples)
                }
                if !decoded.isEmpty { parts.append(.init(text: decoded, sampleRange: tailRange)) }
            }
            let raw = session.hasCommittedAudio ? AudioPauseChunker.stitchTranscripts(parts) : parts.first?.text ?? ""
            trace.mark("rawReady")
            let output = DictationTextPipeline.prepare(raw, style: .formal, removeFillerWords: false).preview
            trace.mark("formatted")
            let row: [String: Any] = ["id":"\(name)-\(i)", "scenario":i == 0 ? "F" : name, "mode":"release-replay", "fixture":pcm.withUnsafeBytes { digest(Data($0)) }, "samples":pcm.count, "chunks":chunks, "status":output.isEmpty ? "empty" : "ok", "quality":digest(Data((raw + "\u{0}" + output).utf8)), "events":trace.events, "loadNs":ready - cold]
            log.append(try JSONSerialization.data(withJSONObject: row))
            log.append(10)
            #expect(!output.isEmpty)
        }
    }
    try log.write(to: dir.appendingPathComponent("events.jsonl"), options: .atomic)
}

@Test func timingScopes() async {
    let a = DictationTiming(), b = DictationTiming()
    await DictationTiming.$current.withValue(a) {
        DictationTiming.current?.mark("start")
        await Task { DictationTiming.$current.withValue(b) { DictationTiming.current?.mark("other") } }.value
        DictationTiming.current?.mark("end")
    }
    #expect(a.events.count == 2 && b.events.count == 1)
    #expect(a.events["start"]! <= a.events["end"]!)
    #expect(DictationTiming.current == nil)
}
