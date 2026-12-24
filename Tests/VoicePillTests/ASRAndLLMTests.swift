import Foundation
import Testing
@testable import VoicePill

// MARK: - Helpers & Mock URLProtocol

private enum ChunkTestError: Error, Equatable {
    case first
    case second
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

// MARK: - 1. AudioPauseChunker Tests

@Suite("AudioPauseChunker")
struct AudioPauseChunkerTests {
    @Test("findSplitPoint returns nil below minChunkDuration")
    func findSplitPointReturnsNilBelowMinChunkDuration() {
        let config = AudioPauseChunker.Config.whisper
        let samples = [Float](repeating: 0.0, count: config.minChunkSamples - 1)
        let decision = AudioPauseChunker.findSplitPoint(in: samples, config: config)
        #expect(decision == nil)
    }

    @Test("findSplitPoint splits inside silence pause between speech bursts")
    func findSplitPointSplitsInsideSilencePause() {
        let config = AudioPauseChunker.Config.whisper
        let sampleRate = config.sampleRate
        let speech1Count = 4 * sampleRate // 4.0s (past searchStart 3.8s)
        let pauseCount = 1 * sampleRate   // 1.0s (>= minPause 0.7s)
        let speech2Count = sampleRate / 2 // 0.5s (total 5.5s >= minChunk 4.5s)

        var samples = [Float](repeating: 0.15, count: speech1Count)
        samples.append(contentsOf: [Float](repeating: 0.0, count: pauseCount))
        samples.append(contentsOf: [Float](repeating: 0.15, count: speech2Count))

        let decision = AudioPauseChunker.findSplitPoint(in: samples, config: config)
        #expect(decision != nil)
        if let decision {
            #expect(decision.reason == .naturalPause)
            #expect(decision.hasSpeech == true)
            #expect(decision.cutOffsetInBuffer >= speech1Count)
            #expect(decision.cutOffsetInBuffer <= speech1Count + pauseCount)
            #expect(decision.nextOffsetInBuffer == decision.cutOffsetInBuffer)
        }
    }

    @Test("findSplitPoint triggers hard-cap split on continuous speech exceeding maxChunkDuration")
    func findSplitPointHardCapOnContinuousSpeech() {
        var config = AudioPauseChunker.Config()
        config.sampleRate = 16_000
        config.minChunkSeconds = 2.0
        config.searchStartSeconds = 1.5
        config.maxChunkSeconds = 4.0
        config.fallbackWindowSeconds = 1.0
        config.hardCapOverlapSeconds = 0.4

        let samples = [Float](repeating: 0.15, count: config.maxChunkSamples + config.frameSize)
        let decision = AudioPauseChunker.findSplitPoint(in: samples, config: config)

        #expect(decision != nil)
        if let decision {
            #expect(decision.reason == .hardCapFallback)
            #expect(decision.hasSpeech == true)
            #expect(decision.cutOffsetInBuffer >= config.searchStartSamples)
            #expect(decision.cutOffsetInBuffer <= samples.count)
            #expect(decision.nextOffsetInBuffer < decision.cutOffsetInBuffer)
        }
    }

    @Test("findSplitPoint sets hasSpeech false on pure silence")
    func findSplitPointPureSilenceHasNoSpeech() {
        let config = AudioPauseChunker.Config.whisper
        let samples = [Float](repeating: 0.0, count: config.minChunkSamples)
        let decision = AudioPauseChunker.findSplitPoint(in: samples, config: config)

        #expect(decision != nil)
        if let decision {
            #expect(decision.reason == .naturalPause)
            #expect(decision.hasSpeech == false)
        }
    }

    @Test("findSplitPoint handles NaN and +/-Inf without crashing or falsely reporting speech")
    func findSplitPointNonFiniteSamplesRegression() {
        let config = AudioPauseChunker.Config.whisper
        var samples = [Float](repeating: 0.0, count: config.minChunkSamples)
        for idx in stride(from: 0, to: samples.count, by: 17) {
            switch idx % 3 {
            case 0: samples[idx] = .nan
            case 1: samples[idx] = .infinity
            default: samples[idx] = -.infinity
            }
        }

        let decision = AudioPauseChunker.findSplitPoint(in: samples, config: config)
        #expect(decision != nil)
        if let decision {
            #expect(decision.reason == .naturalPause)
            #expect(decision.hasSpeech == false)
        }
    }

    @Test("hasSpeech and mayContainPause distinguish silence/speech and resist non-finite values")
    func hasSpeechAndMayContainPause() {
        let config = AudioPauseChunker.Config.whisper
        let frameSize = config.frameSize

        let silent = [Float](repeating: 0.0, count: frameSize * 5)
        let speech = [Float](repeating: 0.12, count: frameSize * 5)
        var nonFinite = [Float](repeating: 0.0, count: frameSize * 5)
        for i in 0..<nonFinite.count {
            nonFinite[i] = [Float.nan, .infinity, -.infinity][i % 3]
        }

        #expect(AudioPauseChunker.hasSpeech(silent, config: config) == false)
        #expect(AudioPauseChunker.hasSpeech(speech, config: config) == true)
        #expect(AudioPauseChunker.hasSpeech(nonFinite, config: config) == false)

        let pauseSamples = config.minPauseFrames * frameSize
        let longSilence = [Float](repeating: 0.0, count: pauseSamples)
        let longSpeech = [Float](repeating: 0.12, count: pauseSamples)
        var speechWithNaNs = longSpeech
        for i in stride(from: 0, to: speechWithNaNs.count, by: frameSize) {
            speechWithNaNs[i] = .nan
        }

        #expect(AudioPauseChunker.mayContainPause(in: longSilence, config: config) == true)
        #expect(AudioPauseChunker.mayContainPause(in: longSpeech, config: config) == false)
        #expect(AudioPauseChunker.mayContainPause(in: speechWithNaNs, config: config) == false)
    }

    @Test func stitchTranscriptsRespectsAudioOverlap() {
        typealias Chunk = AudioPauseChunker.DecodedChunk
        let first = Chunk(text: "Не надо.", sampleRange: 0..<101)
        let empty = Chunk(text: "  ", sampleRange: 101..<102)
        let adjacent = Chunk(text: "Не надо так", sampleRange: 102..<204)
        let overlapping = Chunk(text: "Не надо так", sampleRange: 95..<205)
        #expect(AudioPauseChunker.stitchTranscripts([empty]) == "")
        #expect(AudioPauseChunker.stitchTranscripts([first]) == "Не надо.")
        #expect(AudioPauseChunker.stitchTranscripts([first, empty, adjacent]) == "Не надо. Не надо так")
        #expect(AudioPauseChunker.stitchTranscripts([first, overlapping]) == "Не надо. так")
    }

}

// MARK: - 2. BackgroundChunkSession Tests

@Suite("BackgroundChunkSession")
@MainActor
struct BackgroundChunkSessionTests {
    @Test("FIFO order preserved even when chunk 1 takes longer than chunk 2")
    func fifoOrderPreserved() async throws {
        let session = BackgroundChunkSession()

        session.enqueueChunk(samples: [0.1], newCommittedOffset: 16_000) { _ in
            try await Task.sleep(nanoseconds: 60_000_000)
            return "первый чанк"
        }
        session.enqueueChunk(samples: [0.1], newCommittedOffset: 32_000) { _ in
            try await Task.sleep(nanoseconds: 5_000_000)
            return "второй чанк"
        }

        let results = try await session.finishPendingChunks()
        #expect(results == ["первый чанк", "второй чанк"])
        #expect(session.settledText == "первый чанк второй чанк")
        #expect(session.hasActiveChunks == false)
    }

    @Test("advanceOffsetWithoutTranscription advances only on strictly increasing offsets")
    func advanceOffsetWithoutTranscription() {
        let session = BackgroundChunkSession()
        #expect(session.committedSampleOffset == 0)
        #expect(session.hasCommittedAudio == false)

        session.advanceOffsetWithoutTranscription(to: 16_000)
        #expect(session.committedSampleOffset == 16_000)
        #expect(session.hasCommittedAudio == true)

        session.advanceOffsetWithoutTranscription(to: 8_000)
        #expect(session.committedSampleOffset == 16_000)

        session.advanceOffsetWithoutTranscription(to: 16_000)
        #expect(session.committedSampleOffset == 16_000)
    }

    @Test("partial failure skips failing chunk and preserves succeeding chunks")
    func partialFailurePreservesSuccesses() async throws {
        let session = BackgroundChunkSession()

        session.enqueueChunk(samples: [0.1], newCommittedOffset: 16_000) { _ in
            throw ChunkTestError.first
        }
        session.enqueueChunk(samples: [0.1], newCommittedOffset: 32_000) { _ in
            "успешный чанк"
        }

        let results = try await session.finishPendingChunks()
        #expect(results == ["успешный чанк"])
        #expect(session.hasActiveChunks == false)
    }

    @Test("all-failing chunks throw firstError")
    func allFailingThrowsFirstError() async {
        let session = BackgroundChunkSession()

        session.enqueueChunk(samples: [0.1], newCommittedOffset: 16_000) { _ in
            throw ChunkTestError.first
        }
        session.enqueueChunk(samples: [0.1], newCommittedOffset: 32_000) { _ in
            throw ChunkTestError.second
        }

        do {
            _ = try await session.finishPendingChunks()
            Issue.record("Expected finishPendingChunks() to throw ChunkTestError.first")
        } catch let error as ChunkTestError {
            #expect(error == .first)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
        #expect(session.hasActiveChunks == false)
    }

    @Test("cancel resets state, propagates CancellationError to awaiting finishPendingChunks, and returns empty after cancel")
    func cancelBehavior() async throws {
        let session = BackgroundChunkSession()

        session.enqueueChunk(samples: [0.1], newCommittedOffset: 16_000) { _ in
            try await Task.sleep(nanoseconds: 500_000_000)
            return "never"
        }

        let finishTask = Task { @MainActor in
            try await session.finishPendingChunks()
        }

        // Yield briefly so finishTask begins awaiting the in-flight chunk task.
        try await Task.sleep(nanoseconds: 15_000_000)
        session.cancel()

        #expect(session.hasActiveChunks == false)
        #expect(session.committedSampleOffset == 0)
        #expect(session.completedChunkTexts.isEmpty)

        do {
            _ = try await finishTask.value
            Issue.record("Expected finishPendingChunks() to propagate CancellationError")
        } catch is CancellationError {
            // Expected
        }

        let postCancelResults = try await session.finishPendingChunks()
        #expect(postCancelResults.isEmpty)
    }

    @Test("hasActiveChunks is immediately false when finishPendingChunks returns (regression)")
    func hasActiveChunksFalseOnFinishReturn() async throws {
        let session = BackgroundChunkSession()

        session.enqueueChunk(samples: [0.1], newCommittedOffset: 16_000) { _ in
            try await Task.sleep(nanoseconds: 10_000_000)
            return "один"
        }
        session.enqueueChunk(samples: [0.1], newCommittedOffset: 32_000) { _ in
            throw ChunkTestError.first
        }
        session.enqueueChunk(samples: [0.1], newCommittedOffset: 48_000) { _ in
            try await Task.sleep(nanoseconds: 10_000_000)
            return "три"
        }

        #expect(session.hasActiveChunks == true)
        let results = try await session.finishPendingChunks()
        #expect(session.hasActiveChunks == false)
        #expect(session.activeChunkCount == 0)
        #expect(results == ["один", "три"])
    }
}

// MARK: - 3. WhisperEngine Tests

@Suite("WhisperEngine")
struct WhisperEngineTests {
    private static let requiredModelFiles = [
        "AudioEncoder.mlmodelc/coremldata.bin",
        "AudioEncoder.mlmodelc/weights/weight.bin",
        "MelSpectrogram.mlmodelc/coremldata.bin",
        "MelSpectrogram.mlmodelc/weights/weight.bin",
        "TextDecoder.mlmodelc/coremldata.bin",
        "TextDecoder.mlmodelc/weights/weight.bin",
        "TextDecoderContextPrefill.mlmodelc/coremldata.bin",
        "TextDecoderContextPrefill.mlmodelc/weights/weight.bin"
    ]

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoicePillWhisperTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func populateModelFolder(
        _ folder: URL,
        includeMarker: Bool = true,
        missingFile: String? = nil,
        zeroByteFile: String? = nil
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        if includeMarker {
            let marker = folder.appendingPathComponent(".voicepill-download-complete")
            try Data("ok".utf8).write(to: marker)
        }

        for relPath in Self.requiredModelFiles where relPath != missingFile {
            let fileURL = folder.appendingPathComponent(relPath)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = (relPath == zeroByteFile) ? Data() : Data([0x01, 0x02, 0x03, 0x04])
            try data.write(to: fileURL)
        }
    }

    @Test("cache validation succeeds for valid direct folder")
    func cacheValidDirectFolder() throws {
        let tmpDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        try populateModelFolder(tmpDir)
        let engine = WhisperEngine(cacheDirectory: tmpDir)
        #expect(engine.isCachedLocally() == true)
    }

    @Test("cache validation succeeds for valid nested HF folder")
    func cacheValidNestedHFFolder() throws {
        let tmpDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let nested = tmpDir.appendingPathComponent(
            "models/argmaxinc/whisperkit-coreml/\(WhisperEngine.modelVariant)",
            isDirectory: true
        )
        try populateModelFolder(nested)
        let engine = WhisperEngine(cacheDirectory: tmpDir)
        #expect(engine.isCachedLocally() == true)
    }

    @Test("cache validation returns false when completion marker is missing")
    func cacheInvalidMissingMarker() throws {
        let tmpDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        try populateModelFolder(tmpDir, includeMarker: false)
        let engine = WhisperEngine(cacheDirectory: tmpDir)
        #expect(engine.isCachedLocally() == false)
    }

    @Test("cache validation returns false when one of four coremldata.bin files is missing")
    func cacheInvalidMissingCoreMLFile() throws {
        let tmpDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        try populateModelFolder(tmpDir, missingFile: "TextDecoderContextPrefill.mlmodelc/coremldata.bin")
        let engine = WhisperEngine(cacheDirectory: tmpDir)
        #expect(engine.isCachedLocally() == false)
    }

    @Test("cache validation returns false on 0-byte truncated coremldata.bin (regression)")
    func cacheInvalidZeroByteFileRegression() throws {
        let tmpDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        try populateModelFolder(tmpDir, zeroByteFile: "AudioEncoder.mlmodelc/coremldata.bin")
        let engine = WhisperEngine(cacheDirectory: tmpDir)
        #expect(engine.isCachedLocally() == false)
    }

    @Test("cache validation returns false when weight.bin is missing or 0-byte")
    func cacheInvalidMissingOrZeroByteWeightBin() throws {
        let missingDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: missingDir) }
        try populateModelFolder(missingDir, missingFile: "TextDecoder.mlmodelc/weights/weight.bin")
        #expect(WhisperEngine(cacheDirectory: missingDir).isCachedLocally() == false)

        let zeroDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: zeroDir) }
        try populateModelFolder(zeroDir, zeroByteFile: "AudioEncoder.mlmodelc/weights/weight.bin")
        #expect(WhisperEngine(cacheDirectory: zeroDir).isCachedLocally() == false)
    }

    @Test("prepareModel cancellation of one caller does not break shared prepareTask for another caller")
    func prepareModelCallerCancellationIsolation() async throws {
        let runCounter = AtomicCounter()
        let engine = WhisperEngine(prepareHook: { _ in
            _ = runCounter.increment()
            try await Task.sleep(nanoseconds: 120_000_000)
        })

        let caller1 = Task {
            try await engine.prepareModel { _ in }
        }
        try await Task.sleep(nanoseconds: 25_000_000)
        let caller2 = Task {
            try await engine.prepareModel { _ in }
        }
        try await Task.sleep(nanoseconds: 15_000_000)
        caller1.cancel()

        do {
            try await caller1.value
            Issue.record("Expected caller1 to throw CancellationError")
        } catch is CancellationError {
            // Expected
        }

        // Caller 2 must still finish cleanly on the same shared prepareTask.
        try await caller2.value
        #expect(runCounter.count == 1)

        // Cancelling the sole caller must leave engine clean for a subsequent caller.
        let soleCaller = Task {
            try await engine.prepareModel { _ in }
        }
        try await Task.sleep(nanoseconds: 25_000_000)
        soleCaller.cancel()
        do {
            try await soleCaller.value
            Issue.record("Expected soleCaller to throw CancellationError")
        } catch is CancellationError {
            // Expected
        }

        try await engine.prepareModel { _ in }
        #expect(runCounter.count == 3)
    }

    @Test("trimSilence handles empty, pure silence, 150ms padding, and NaN inside speech frame")
    func trimSilenceBehavior() {
        #expect(WhisperEngine.trimSilence([]) == [])

        let pureSilence = [Float](repeating: 0.0, count: 16_000)
        #expect(WhisperEngine.trimSilence(pureSilence) == [])

        let leadSilence = 16_000
        let speechLen = 3_200
        let trailSilence = 16_000
        var withSpeech = [Float](repeating: 0.0, count: leadSilence)
        withSpeech.append(contentsOf: [Float](repeating: 0.2, count: speechLen))
        withSpeech.append(contentsOf: [Float](repeating: 0.0, count: trailSilence))

        let trimmed = WhisperEngine.trimSilence(withSpeech)
        // 150 ms padding at 16 kHz = 2_400 samples on each side
        #expect(trimmed.count == 2_400 + speechLen + 2_400)

        var speechWithNaN = [Float](repeating: 0.0, count: 3_200)
        for i in 0..<320 {
            speechWithNaN[1_600 + i] = (i % 2 == 0) ? .nan : 0.3
        }
        speechWithNaN[1_601] = .infinity
        let trimmedWithNaN = WhisperEngine.trimSilence(speechWithNaN)
        #expect(!trimmedWithNaN.isEmpty)
        #expect(trimmedWithNaN.count == 3_200)
        #expect(trimmedWithNaN.allSatisfy { $0.isFinite })
    }

    @Test("AudioPauseChunker.hasSpeech sanitizes NaN and Inf on short buffers (< frameSize)")
    func hasSpeechShortBufferSanitization() {
        let onlyInf: [Float] = [0, 0, .infinity, -.infinity, 0]
        #expect(!AudioPauseChunker.hasSpeech(onlyInf))

        let speechWithNaN: [Float] = [0.2, .nan, 0.2, 0.2, 0.2]
        #expect(AudioPauseChunker.hasSpeech(speechWithNaN))
    }

    @Test("stripSilenceHallucinations strips hallucination artifacts and preserves normal RU/EN speech")
    func stripSilenceHallucinationsBehavior() {
        #expect(WhisperEngine.stripSilenceHallucinations("Привет мир. Спасибо за просмотр!") == "Привет мир.")
        #expect(WhisperEngine.stripSilenceHallucinations("Спасибо за просмотр! Подписывайтесь на канал!") == "")
        #expect(WhisperEngine.stripSilenceHallucinations("Тестовая фраза. Субтитры создавал DimaTorzok") == "Тестовая фраза.")
        #expect(WhisperEngine.stripSilenceHallucinations("Hello world. Thanks for watching.") == "Hello world.")

        let normalRU = "Мы обсудили планы на завтра и проверили релиз."
        let normalEN = "Let's check the deployment pipeline before lunch."
        #expect(WhisperEngine.stripSilenceHallucinations(normalRU) == normalRU)
        #expect(WhisperEngine.stripSilenceHallucinations(normalEN) == normalEN)
    }
}
