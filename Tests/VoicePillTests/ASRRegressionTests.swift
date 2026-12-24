import Foundation
import Testing
@testable import VoicePill

@Suite("ASR regression cases")
struct ASRRegressionTests {
    @MainActor @Test
    func mixedChunksKeepSuccessfulTextAndReportFailure() async throws {
        let session = BackgroundChunkSession()
        session.enqueueChunk(samples: [0], newCommittedOffset: 1) { _ in "A" }
        session.enqueueChunk(samples: [1], newCommittedOffset: 2) { _ in throw URLError(.cannotDecodeContentData) }
        session.enqueueChunk(samples: [2], newCommittedOffset: 3) { _ in "C" }
        let result = try await session.collectPendingChunks()
        #expect(result.texts == ["A", "C"])
        #expect((result.firstError as? URLError)?.code == .cannotDecodeContentData)
    }

    @MainActor @Test
    func failedPrefixDoesNotThrowBeforeTailIsDecoded() async throws {
        let session = BackgroundChunkSession()
        session.enqueueChunk(samples: [0], newCommittedOffset: 1) { _ in throw URLError(.cannotDecodeContentData) }
        let result = try await session.collectPendingChunks()
        #expect(result.texts.isEmpty)
        #expect(result.firstError != nil)
        #expect(session.committedSampleOffset == 1)
    }

    @MainActor @Test func finalizedAndSettledDictationKeepARealRepetitionAfterPause() async throws {
        let session = BackgroundChunkSession()
        session.enqueueChunk(samples: [0, 0, 0], newCommittedOffset: 3) { _ in "не надо" }
        session.enqueueChunk(samples: [1, 1, 1], newCommittedOffset: 6) { _ in "не надо так" }
        let outcome = try await session.collectPendingChunks()
        #expect(AudioPauseChunker.stitchTranscripts(outcome.chunks) == "не надо не надо так")
        #expect(session.settledText == "не надо не надо так")
    }

    @Test func delayedVADNeverConsumesBeyondOneWindow() throws {
        let config = AudioPauseChunker.Config.whisper
        let first = [Float](repeating: 0.2, count: config.maxChunkSamples)
        let backlog = first + first + [Float](repeating: 0, count: config.sampleRate)
        let split = try #require(AudioPauseChunker.findSplitPoint(in: backlog, config: config))
        #expect(split == AudioPauseChunker.findSplitPoint(in: first, config: config))
        #expect(split.cutOffsetInBuffer <= config.maxChunkSamples)
        #expect(split.nextOffsetInBuffer < split.cutOffsetInBuffer)
    }

    @Test func speechFramesNeedNotBeAdjacent() {
        let n = AudioPauseChunker.Config.whisper.frameSize
        let active = [Float](repeating: 0.2, count: n)
        let quiet = [Float](repeating: .nan, count: n)
        let two = active + quiet + active
        #expect(!AudioPauseChunker.hasSpeech(two))
        #expect(AudioPauseChunker.hasSpeech(two + quiet + active))
        #expect(WhisperEngine.trimSilence(active) == active)
    }

    @Test func validateRangesAndSizeBeforeBuffering() throws {
        let chunk = DownloadChunk(index: 1, start: 4, end: 7, attempts: 1)
        let whole = DownloadChunk(index: 0, start: 0, end: 3, attempts: 1)
        let url = try #require(URL(string: "https://example.invalid/model"))
        func response(_ code: Int, _ range: String? = nil, length: Int = 4) throws -> HTTPURLResponse {
            var fields = ["Content-Length": String(length)]
            fields["Content-Range"] = range
            return try #require(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: fields))
        }
        let good = try response(206, "bytes 4-7/8")
        let full = try response(200)
        #expect(chunk.accepts(good, totalBytes: 8))
        #expect(!chunk.accepts(full, totalBytes: 8))
        #expect(whole.accepts(full, totalBytes: 4))
        for bad in try [response(206), response(206, "bytes 0-3/8"), response(206, "bytes 4-7/9"),
                        response(206, "bytes 4-7/8", length: 5)] {
            #expect(!chunk.accepts(bad, totalBytes: 8))
        }
        #expect(chunk.canAppend(3, after: 1))
        #expect(!chunk.canAppend(4, after: 1))
        #expect(!chunk.canAppend(Int.max, after: 1))
    }

    @Test func invalidLoadForcesRepairUnlessCancelled() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let marker = folder.appendingPathComponent(".voicepill-download-complete")
        let weight = folder.appendingPathComponent("weight.bin")
        try Data([1]).write(to: marker)
        try Data([0, 0, 0]).write(to: weight)
        try WhisperEngine.markFailedLoad(in: folder, error: CancellationError())
        try WhisperEngine.markFailedLoad(in: folder, error: URLError(.cancelled))
        #expect(!WhisperEngine.needsRepair(in: folder))
        #expect(fm.fileExists(atPath: marker.path))
        try WhisperEngine.markFailedLoad(in: folder, error: CocoaError(.fileReadCorruptFile))
        #expect(WhisperEngine.needsRepair(in: folder))
        #expect(!fm.fileExists(atPath: marker.path))
        let retained = try Data(contentsOf: weight)
        #expect(retained.count == 3)
    }

    @Test func correctionPreservesDisabledAndScopedRules() throws {
        let originals = [
            SmartDictionaryEntry(triggers: ["старый"], replacement: "Example", isEnabled: false),
            SmartDictionaryEntry(triggers: ["редактор"], replacement: "Example", scope: .ide)
        ]
        for original in originals {
            let updated = try #require(SmartDictionary.upsertQuickCorrection(
                entries: [original], source: "пример", target: "Example"
            ))
            #expect(updated.first == original)
            #expect(updated.count == 2)
            #expect(updated.last?.scope == .all)
            #expect(updated.last?.triggers == ["пример"])
        }
    }

    @Test func transientLoadErrorsKeepCompletedModel() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let marker = folder.appendingPathComponent(".voicepill-download-complete")
        try Data([1]).write(to: marker)
        let failures: [Error] = [
            CocoaError(.fileWriteOutOfSpace), CocoaError(.fileReadNoPermission),
            POSIXError(.ENOSPC), URLError(.timedOut), URLError(.notConnectedToInternet),
            NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOMEM)])
        ]
        for failure in failures {
            try WhisperEngine.markFailedLoad(in: folder, error: failure)
            #expect(!WhisperEngine.needsRepair(in: folder))
            #expect(fm.fileExists(atPath: marker.path))
        }
    }

    @Test func exactPauseIsVisibleToAlignedPrecheck() {
        let config = AudioPauseChunker.Config.whisper
        let n = config.frameSize
        let committed = 123
        let audio = [Float](repeating: 0.2, count: 250 * n)
            + [Float](repeating: 0, count: config.minPauseFrames * n)
            + [Float](repeating: 0.2, count: 5 * n)
        let proposed = committed + 234 * n + n / 2
        let aligned = AudioPauseChunker.alignedTailStart(
            proposed: proposed, committedOffset: committed, config: config
        )
        #expect(aligned == committed + 234 * n)
        #expect(AudioPauseChunker.findSplitPoint(in: audio, config: config)?.reason == .naturalPause)
        #expect(!AudioPauseChunker.mayContainPause(in: Array(audio[(proposed - committed)...]), config: config))
        #expect(AudioPauseChunker.mayContainPause(in: Array(audio[(aligned - committed)...]), config: config))
    }

    @Test func loudFrameShortCircuitResetsOnlyTheCurrentQuietRun() {
        let config = AudioPauseChunker.Config.whisper
        let n = config.frameSize
        var samples = [Float](repeating: .nan, count: config.minPauseFrames * n)
        samples[0] = 1
        #expect(!AudioPauseChunker.mayContainPause(in: samples, config: config))
        samples += [Float](repeating: .infinity, count: n)
        #expect(AudioPauseChunker.mayContainPause(in: samples, config: config))
        samples[samples.count - 1] = 1
        #expect(!AudioPauseChunker.mayContainPause(in: samples, config: config))
    }

    @Test func preserveMillimetresButRemoveHesitation() {
        #expect(FillerWordCleaner.clean("толщина 5 мм") == "толщина 5 мм")
        #expect(FillerWordCleaner.clean("мм я думаю") == "я думаю")
        #expect(FillerWordCleaner.clean("ээ ширина 1,5 мм и 20 мм") == "ширина 1,5 мм и 20 мм")
    }

    @Test func quickCorrectionWinsEvenWhenExistingTargetPrecedesOldTrigger() throws {
        let initial = [
            SmartDictionaryEntry(triggers: ["икс"], replacement: "X"),
            SmartDictionaryEntry(triggers: ["ТЕСТ", "игрек"], replacement: "Y"),
            SmartDictionaryEntry(triggers: ["тест"], replacement: "Z"),
            SmartDictionaryEntry(triggers: ["тест"], replacement: "IDE", scope: .ide),
            SmartDictionaryEntry(triggers: ["тест"], replacement: "Off", isEnabled: false),
            SmartDictionaryEntry(triggers: ["тест"], replacement: "Snippet", mode: .snippet)
        ]
        let updated = try #require(SmartDictionary.upsertQuickCorrection(
            entries: initial, source: "тест", target: "X"
        ))
        #expect(updated.count == 5)
        #expect(updated.suffix(3) == initial.suffix(3))
        #expect(SmartDictionary.applyReplacements(to: "тест игрек", entries: updated, includeBuiltIn: false) == "X Y")
        #expect(SmartDictionary.applyReplacements(to: "тест", entries: updated, profile: .ide, includeBuiltIn: false) == "IDE")
    }

    @Test func smartPrewarmMarkerTracksOSAndClearsOnFailure() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        let downloadMarker = folder.appendingPathComponent(".voicepill-download-complete")
        try Data("ok\n".utf8).write(to: downloadMarker)

        #expect(WhisperEngine.needsPrewarm(in: folder, osVersion: "Version 27.2 (Build 1)", computeKey: "cpuANE"))
        WhisperEngine.markPrewarmed(in: folder, osVersion: "Version 27.2 (Build 1)", computeKey: "cpuANE")
        #expect(!WhisperEngine.needsPrewarm(in: folder, osVersion: "Version 27.2 (Build 1)", computeKey: "cpuANE"))
        #expect(WhisperEngine.needsPrewarm(in: folder, osVersion: "Version 27.3 (Build 2)", computeKey: "cpuANE"))
        #expect(WhisperEngine.needsPrewarm(in: folder, osVersion: "Version 27.2 (Build 1)", computeKey: "cpuGPU"))

        // Updating marker replaces previous OS markers
        WhisperEngine.markPrewarmed(in: folder, osVersion: "Version 27.3 (Build 2)", computeKey: "cpuANE")
        let markersAfterUpdate = try fm.contentsOfDirectory(atPath: folder.path).filter {
            $0.hasPrefix(WhisperEngine.prewarmMarkerPrefix)
        }
        #expect(markersAfterUpdate.count == 1)

        // Failed load clears prewarm markers
        try WhisperEngine.markFailedLoad(in: folder, error: CocoaError(.fileReadCorruptFile))
        #expect(WhisperEngine.needsPrewarm(in: folder, osVersion: "Version 27.3 (Build 2)", computeKey: "cpuANE"))
    }

    @Test func liveInferenceWaiterHasPriorityOverBackgroundFiles() {
        #expect(WhisperEngine.nextInferenceWaiterIndex(in: []) == nil)
        #expect(WhisperEngine.nextInferenceWaiterIndex(in: [.backgroundFile, .backgroundFile]) == 0)
        #expect(WhisperEngine.nextInferenceWaiterIndex(in: [.backgroundFile, .live, .backgroundFile, .live]) == 1)
        #expect(WhisperEngine.nextInferenceWaiterIndex(in: [.live, .backgroundFile]) == 0)
    }
}
