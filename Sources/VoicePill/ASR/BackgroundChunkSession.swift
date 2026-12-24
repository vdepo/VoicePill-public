import Foundation

/// Coordinates sequential background transcription of audio chunks during a single recording session.
@MainActor
final class BackgroundChunkSession {
    private(set) var committedSampleOffset: Int = 0
    private typealias DecodedChunk = AudioPauseChunker.DecodedChunk
    private var completedChunks: [DecodedChunk] = []
    var completedChunkTexts: [String] { completedChunks.map(\.text) }
    private(set) var activeChunkCount: Int = 0
    private var chunkTasks: [Task<DecodedChunk, Error>] = []
    private var isCancelled: Bool = false

    var hasActiveChunks: Bool {
        activeChunkCount > 0
    }

    /// Combined text of all chunks that have already finished transcribing in the background.
    var settledText: String {
        AudioPauseChunker.stitchTranscripts(completedChunks)
    }

    var hasCommittedAudio: Bool {
        committedSampleOffset > 0
    }

    /// Advances the committed offset without running ASR (used when a chunk is pure silence).
    func advanceOffsetWithoutTranscription(to newOffset: Int) {
        guard !isCancelled, newOffset > committedSampleOffset else { return }
        committedSampleOffset = newOffset
    }

    /// Enqueues an audio chunk for sequential background transcription.
    func enqueueChunk(
        samples: [Float],
        newCommittedOffset: Int,
        transcribe: @escaping @Sendable ([Float]) async throws -> String
    ) {
        guard !isCancelled, newCommittedOffset > committedSampleOffset else { return }
        let range = committedSampleOffset..<(committedSampleOffset + samples.count)
        committedSampleOffset = newCommittedOffset

        activeChunkCount += 1
        let previousTask = chunkTasks.last
        let task = Task<DecodedChunk, Error> { [weak self] in
            // Serialize chunk decoding in order so ASR engine isn't flooded and results stay ordered.
            if let previousTask {
                _ = try? await previousTask.value
            }
            do {
                try Task.checkCancellation()
                let text = try await transcribe(samples)
                try Task.checkCancellation()
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let chunk = DecodedChunk(text: trimmed, sampleRange: range)
                await MainActor.run { [weak self] in
                    guard let self, !self.isCancelled else { return }
                    if !trimmed.isEmpty {
                        self.completedChunks.append(chunk)
                    }
                    if self.activeChunkCount > 0 {
                        self.activeChunkCount -= 1
                    }
                }
                return chunk
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, !self.isCancelled, self.activeChunkCount > 0 else { return }
                    self.activeChunkCount -= 1
                }
                throw error
            }
        }
        chunkTasks.append(task)
    }

    struct ChunkOutcome {
        let chunks: [AudioPauseChunker.DecodedChunk]
        var texts: [String] { chunks.map(\.text) }
        let firstError: Error?
    }

    /// Keep a failed segment visible even when later segments succeed. The caller
    /// can still decode an uncommitted tail before deciding whether to fail.
    func collectPendingChunks() async throws -> ChunkOutcome {
        let tasks = chunkTasks
        var results: [DecodedChunk] = []
        results.reserveCapacity(tasks.count)
        var firstError: Error?
        for task in tasks {
            try Task.checkCancellation()
            do {
                let chunk = try await task.value
                if !chunk.text.isEmpty {
                    results.append(chunk)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }
        try Task.checkCancellation()
        if isCancelled && !tasks.isEmpty { throw CancellationError() }
        return ChunkOutcome(chunks: results, firstError: firstError)
    }

    func finishPendingChunks() async throws -> [String] {
        let outcome = try await collectPendingChunks()
        if outcome.texts.isEmpty, let error = outcome.firstError { throw error }
        return outcome.texts
    }

    /// Cancels all in-flight chunk tasks and resets session state.
    func cancel() {
        isCancelled = true
        activeChunkCount = 0
        for task in chunkTasks {
            task.cancel()
        }
        chunkTasks.removeAll()
        completedChunks.removeAll()
        committedSampleOffset = 0
    }
}
