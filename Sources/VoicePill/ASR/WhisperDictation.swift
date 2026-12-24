import Foundation

/// Only called for microphone audio that passed WhisperRecordingGate.
enum WhisperDictation {
    typealias Decode = @Sendable ([Float]) async throws -> String
    struct Result {
        let text: String
        let partial: Bool
    }

    struct EmptyTranscript: LocalizedError {
        var errorDescription: String? { "Не удалось распознать речь после повторной попытки." }
    }

    static func decodeSpeech(_ samples: [Float], using decode: Decode) async throws -> String {
        for attempt in 1...2 {
            try Task.checkCancellation()
            do {
                let text = try await decode(samples).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                guard !text.isEmpty else { throw EmptyTranscript() }
                return text
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                guard attempt == 1 else { throw error }
            }
        }
        throw EmptyTranscript()
    }

    /// The model may still have been loading during recording. Bound even an
    /// entirely unprocessed recording to the same windows as the live monitor.
    static func finish(pending: [Float], offset: Int, background: BackgroundChunkSession.ChunkOutcome?,
                       using decode: Decode) async throws -> Result {
        let config = WhisperRecordingGate.chunkConfig
        var parts = background?.chunks ?? []
        var failure = background?.firstError
        var start = 0
        while start < pending.count {
            try Task.checkCancellation()
            let end = min(start + config.maxChunkSamples, pending.count)
            let window = start == 0 && end == pending.count ? pending : Array(pending[start..<end])
            let split = end < pending.count ? AudioPauseChunker.findSplitPoint(in: window, config: config) : nil
            let count = split?.cutOffsetInBuffer ?? window.count
            let range = (offset + start)..<(offset + start + count)
            start += split?.nextOffsetInBuffer ?? count
            let samples = count == window.count ? window : Array(window.prefix(count))
            // A hard cut leaves 400 ms in both windows. Don't decode a second
            // copy of the last word when only silence follows a successful cut.
            let shared = max(0, (parts.last?.sampleRange.upperBound ?? 0) - range.lowerBound)
            let fresh = shared == 0 ? samples : Array(samples.dropFirst(shared))
            guard WhisperRecordingGate.containsSignal(fresh) else { continue }
            do {
                let text = try await decodeSpeech(samples, using: decode)
                parts.append(.init(text: text, sampleRange: range))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
            }
        }
        try Task.checkCancellation()
        if parts.isEmpty, let failure { throw failure }
        return Result(text: AudioPauseChunker.stitchTranscripts(parts), partial: failure != nil)
    }
}
