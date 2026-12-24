import Accelerate
import Foundation

/// Pure pause-based audio chunker for long dictations (>15s).
/// Detects natural silence pauses using adaptive 20 ms frame RMS so long recordings
/// can be transcribed in background chunks while the user keeps speaking.
enum AudioPauseChunker {
    struct Config: Equatable, Sendable {
        var sampleRate: Int = 16_000
        var frameDurationMs: Int = 20
        var minChunkSeconds: Double = 15.0
        var searchStartSeconds: Double = 12.0
        var maxChunkSeconds: Double = 28.0
        var minPauseSeconds: Double = 0.45
        var fallbackWindowSeconds: Double = 5.0
        var hardCapOverlapSeconds: Double = 0.4
        var minSilenceRMS: Float = 0.006
        var maxSilenceRMS: Float = 0.022
        var noiseFloorMultiplier: Float = 2.2
        var speechPresenceRMS: Float = 0.005

        static let `default` = Config()

        /// Whisper v3 Turbo preset: commits speech chunks on natural pauses (>= 4.5s uncommitted, >= 0.7s silence tail)
        /// so long dictations decode incrementally in the background while keeping chunks within one 30s Mel window.
        static let whisper: Config = {
            var config = Config()
            config.minChunkSeconds = 4.5
            config.searchStartSeconds = 3.8
            config.maxChunkSeconds = 24.0
            config.minPauseSeconds = 0.7
            config.fallbackWindowSeconds = 4.0
            return config
        }()

        var frameSize: Int {
            max(1, sampleRate * frameDurationMs / 1000)
        }

        var minChunkSamples: Int {
            Int(Double(sampleRate) * minChunkSeconds)
        }

        var searchStartSamples: Int {
            Int(Double(sampleRate) * searchStartSeconds)
        }

        var maxChunkSamples: Int {
            Int(Double(sampleRate) * maxChunkSeconds)
        }

        var minPauseFrames: Int {
            max(1, Int(ceil(minPauseSeconds * 1000.0 / Double(frameDurationMs))))
        }

        var hardCapOverlapSamples: Int {
            max(0, Int(Double(sampleRate) * hardCapOverlapSeconds))
        }
    }

    enum SplitReason: Equatable, Sendable {
        case naturalPause
        case hardCapFallback
    }

    struct SplitDecision: Equatable, Sendable {
        /// Cut index relative to the start of the passed uncommitted buffer (end of the chunk to transcribe).
        let cutOffsetInBuffer: Int
        /// Offset to advance `committedSampleOffset` to (equals `cutOffsetInBuffer` on pauses,
        /// or slightly earlier on `hardCapFallback` to keep an overlap so boundary words aren't sliced).
        let nextOffsetInBuffer: Int
        let reason: SplitReason
        let hasSpeech: Bool

        init(
            cutOffsetInBuffer: Int,
            nextOffsetInBuffer: Int? = nil,
            reason: SplitReason,
            hasSpeech: Bool
        ) {
            self.cutOffsetInBuffer = cutOffsetInBuffer
            self.nextOffsetInBuffer = nextOffsetInBuffer ?? cutOffsetInBuffer
            self.reason = reason
            self.hasSpeech = hasSpeech
        }
    }

    /// Evaluates whether the uncommitted audio buffer is ready to split into a background chunk.
    /// Returns `nil` if the buffer is shorter than `minChunkSeconds` or has no pause yet below `maxChunkSeconds`.
    static func findSplitPoint(
        in uncommittedSamples: [Float],
        config: Config = .default
    ) -> SplitDecision? {
        guard uncommittedSamples.count >= config.minChunkSamples else {
            return nil
        }

        let frameSize = config.frameSize
        // The model can become ready after several windows of audio have accumulated.
        let frameRMS = computeFrameRMS(uncommittedSamples, frameSize: frameSize, limit: config.maxChunkSamples)
        guard !frameRMS.isEmpty else { return nil }

        let silenceThreshold = adaptiveSilenceThreshold(from: frameRMS, config: config)
        let searchStartFrame = min(frameRMS.count, config.searchStartSamples / frameSize)
        let minPauseFrames = config.minPauseFrames

        // Find the latest contiguous silence run >= minPauseFrames starting at or after searchStartFrame.
        var latestPauseRange: Range<Int>?
        var runStart: Int?

        for i in searchStartFrame..<frameRMS.count {
            if frameRMS[i] <= silenceThreshold {
                if runStart == nil {
                    runStart = i
                }
            } else if let start = runStart {
                if i - start >= minPauseFrames {
                    latestPauseRange = start..<i
                }
                runStart = nil
            }
        }
        if let start = runStart, frameRMS.count - start >= minPauseFrames {
            latestPauseRange = start..<frameRMS.count
        }

        if let pause = latestPauseRange {
            let midFrame = pause.lowerBound + (pause.count / 2)
            let cutSample = min(uncommittedSamples.count, max(config.searchStartSamples, midFrame * frameSize))
            let chunkSpeech = containsSpeech(frameRMS: frameRMS[0..<min(midFrame, frameRMS.count)], config: config)
            return SplitDecision(
                cutOffsetInBuffer: cutSample,
                reason: .naturalPause,
                hasSpeech: chunkSpeech
            )
        }

        // No natural pause yet: only force-split once we hit the hard cap.
        guard uncommittedSamples.count >= config.maxChunkSamples else {
            return nil
        }

        // Pick the quietest 100 ms (5 frames) window inside the last `fallbackWindowSeconds`.
        let fallbackFrames = max(1, Int(Double(config.sampleRate) * config.fallbackWindowSeconds) / frameSize)
        let windowStart = max(searchStartFrame, frameRMS.count - fallbackFrames)
        let avgSpan = max(1, 100 / max(1, config.frameDurationMs)) // ~5 frames = 100 ms

        var bestFrame = max(searchStartFrame, frameRMS.count - 1)
        var bestEnergy = Float.greatestFiniteMagnitude

        if windowStart + avgSpan <= frameRMS.count {
            for i in windowStart...(frameRMS.count - avgSpan) {
                var sum: Float = 0
                for j in i..<(i + avgSpan) {
                    sum += frameRMS[j]
                }
                if sum < bestEnergy {
                    bestEnergy = sum
                    bestFrame = i + (avgSpan / 2)
                }
            }
        } else {
            for i in windowStart..<frameRMS.count {
                if frameRMS[i] < bestEnergy {
                    bestEnergy = frameRMS[i]
                    bestFrame = i
                }
            }
        }

        let cutSample = min(uncommittedSamples.count, max(config.searchStartSamples, bestFrame * frameSize))
        let overlapSamples = min(config.hardCapOverlapSamples, max(0, cutSample - config.searchStartSamples))
        let nextOffset = max(1, cutSample - overlapSamples)
        let chunkSpeech = containsSpeech(frameRMS: frameRMS[0..<min(bestFrame, frameRMS.count)], config: config)
        return SplitDecision(
            cutOffsetInBuffer: cutSample,
            nextOffsetInBuffer: nextOffset,
            reason: .hardCapFallback,
            hasSpeech: chunkSpeech
        )
    }

    /// Returns `true` if the audio buffer contains speech above the presence threshold.
    static func hasSpeech(_ samples: [Float], config: Config = .default) -> Bool {
        guard !samples.isEmpty else { return false }
        let frameSize = config.frameSize
        if samples.count < frameSize {
            return sqrt(sumOfSquares(samples, start: 0, size: samples.count) / Float(samples.count)) >= config.speechPresenceRMS
        }
        let frameCount = samples.count / frameSize
        let required = min(3, frameCount)
        let thresholdSq = config.speechPresenceRMS * config.speechPresenceRMS * Float(frameSize)
        var active = 0
        return samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return false }
            for frame in 0..<frameCount {
                if sumOfSquares(base: base + frame * frameSize, size: frameSize) >= thresholdSq {
                    active += 1
                    if active == required { return true }
                }
            }
            return false
        }
    }

    /// Keep the fast pre-check on the same frame grid as the complete VAD window.
    static func alignedTailStart(proposed: Int, committedOffset: Int, config: Config) -> Int {
        let start = max(proposed, committedOffset)
        return start - (start - committedOffset) % config.frameSize
    }

    /// Fast tail pre-check: returns `true` only if `tailSamples` contains at least
    /// `minPauseFrames` consecutive frames with RMS <= `config.maxSilenceRMS`
    /// (the hard ceiling of `adaptiveSilenceThreshold`).
    static func mayContainPause(in tailSamples: [Float], config: Config = .default) -> Bool {
        let frameSize = config.frameSize
        let minPauseFrames = config.minPauseFrames
        let frameCount = tailSamples.count / frameSize
        guard frameCount >= minPauseFrames else { return false }

        let maxThresholdSq = config.maxSilenceRMS * config.maxSilenceRMS * Float(frameSize)
        var runLength = 0
        return tailSamples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return false }
            for f in 0..<frameCount {
                let sumSq = sumOfSquares(base: base + f * frameSize, size: frameSize)
                if sumSq <= maxThresholdSq {
                    runLength += 1
                    if runLength >= minPauseFrames {
                        return true
                    }
                } else {
                    runLength = 0
                }
            }
            return false
        }
    }

    struct DecodedChunk: Sendable {
        let text: String
        let sampleRange: Range<Int>
    }

    /// Remove boundary duplicates only where the two decodes share source audio.
    static func stitchTranscripts(_ parts: [DecodedChunk]) -> String {
        let chunks = parts.compactMap { part -> DecodedChunk? in
            let text = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : DecodedChunk(text: text, sampleRange: part.sampleRange)
        }
        guard let first = chunks.first else { return "" }
        guard chunks.count > 1 else { return first.text }

        var resultWords = first.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var previous = first
        for chunk in chunks.dropFirst() {
            let previousWords = previous.text.split(whereSeparator: { $0.isWhitespace })
            let nextWords = chunk.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let sharesAudio = previous.sampleRange.overlaps(chunk.sampleRange)
            previous = chunk
            var duplicate = 0
            if sharesAudio {
                for length in stride(from: min(3, previousWords.count, nextWords.count), through: 1, by: -1) {
                    let tail = previousWords.suffix(length).map { normalizeToken(String($0)) }
                    if tail.allSatisfy({ !$0.isEmpty }), tail == nextWords.prefix(length).map(normalizeToken) {
                        duplicate = length
                        break
                    }
                }
            }
            resultWords.append(contentsOf: nextWords.dropFirst(duplicate))
        }
        return resultWords.joined(separator: " ")
    }

    // MARK: - Private Helpers

    private static func sumOfSquares(base: UnsafePointer<Float>, size: Int) -> Float {
        var sumSq: Float = 0
        vDSP_svesq(base, 1, &sumSq, vDSP_Length(size))
        if sumSq.isFinite {
            return sumSq
        }
        sumSq = 0
        for i in 0..<size {
            let raw = base[i]
            if raw.isFinite {
                sumSq += raw * raw
            }
        }
        return sumSq
    }

    private static func sumOfSquares(_ samples: [Float], start: Int, size: Int) -> Float {
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return 0 }
            return sumOfSquares(base: base + start, size: size)
        }
    }

    private static func computeFrameRMS(_ samples: [Float], frameSize: Int, limit: Int) -> [Float] {
        let frameCount = min(samples.count, limit) / frameSize
        guard frameCount > 0 else { return [] }
        let invSize = 1.0 / Float(frameSize)
        var result = [Float]()
        result.reserveCapacity(frameCount)

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<frameCount {
                let sumSq = sumOfSquares(base: base + f * frameSize, size: frameSize)
                result.append(sqrt(sumSq * invSize))
            }
        }
        return result
    }

    private static func adaptiveSilenceThreshold(from frameRMS: [Float], config: Config) -> Float {
        var values = frameRMS
        let idx = min(values.count - 1, max(0, Int(Double(values.count) * 0.15)))
        let noiseFloor = selectKth(&values, k: idx)
        return min(config.maxSilenceRMS, max(config.minSilenceRMS, noiseFloor * config.noiseFloorMultiplier))
    }

    /// Iterative 3-way quickselect returning the exact `k`-th smallest element in average O(N) time.
    private static func selectKth(_ array: inout [Float], k: Int) -> Float {
        var low = 0
        var high = array.count - 1
        while low < high {
            let pivot = array[(low + high) >> 1]
            var lt = low
            var i = low
            var gt = high
            while i <= gt {
                if array[i] < pivot {
                    array.swapAt(lt, i)
                    lt += 1
                    i += 1
                } else if array[i] > pivot {
                    array.swapAt(i, gt)
                    gt -= 1
                } else {
                    i += 1
                }
            }
            if k < lt {
                high = lt - 1
            } else if k > gt {
                low = gt + 1
            } else {
                return pivot
            }
        }
        return array[k]
    }

    private static func containsSpeech(frameRMS: ArraySlice<Float>, config: Config) -> Bool {
        guard !frameRMS.isEmpty else { return false }
        let requiredFrames = min(3, frameRMS.count)
        var activeFrames = 0
        for rms in frameRMS {
            if rms >= config.speechPresenceRMS {
                activeFrames += 1
                if activeFrames >= requiredFrames {
                    return true
                }
            }
        }
        return false
    }

    private static func normalizeToken(_ token: String) -> String {
        token
            .lowercased()
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
    }
}
