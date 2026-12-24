import Accelerate
import AVFoundation

actor StreamingMedia {
    struct Info: Sendable {
        let duration: Double
        let tracks: [String]
    }
    struct Segment: Sendable {
        let samples: [Float]
        let start: Double
        let end: Double
    }
    typealias Failure = AudioFileTranscriber.TranscribeError
    private enum Input {
        case reader(AVAssetReader, AVAssetReaderTrackOutput)
        case audio(StreamingAudioFile)
    }
    private let input: Input
    private static let rate = 16_000.0
    private var buffer = [Float]()
    private var bufferHead = 0
    private var availableCount: Int { buffer.count - bufferHead }
    private var position: Int?
    // Keep at most one packet across a gap, rather than filling the gap with silence.
    private var deferredPacket: (start: Int, samples: [Float])?
    private var finished = false
    private let config: AudioPauseChunker.Config

    static func info(_ url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw Failure.emptyAudio }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw Failure.emptyAudio }
        return Info(duration: duration, tracks: tracks.indices.map { "Дорожка \($0 + 1)" })
    }

    init(_ url: URL, track: Int, subtitles: Bool) async throws {
        var config = AudioPauseChunker.Config.whisper
        config.maxChunkSeconds = subtitles ? 7 : 20
        config.minChunkSeconds = subtitles ? 2 : 5
        config.searchStartSeconds = subtitles ? 1.6 : 4
        config.minPauseSeconds = subtitles ? 0.3 : 0.65
        config.hardCapOverlapSeconds = 0
        self.config = config
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard tracks.indices.contains(track) else { throw Failure.emptyAudio }
        // File-frame offsets are not media timestamps in containers with edit lists.
        if ["wav", "aiff", "aif", "caf"].contains(url.pathExtension.lowercased()),
           tracks.count == 1, track == 0,
           let videoTracks = try? await asset.loadTracks(withMediaType: .video), videoTracks.isEmpty,
           let audio = try? StreamingAudioFile(url) {
            input = .audio(audio)
            return
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[track], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else { throw Failure.converterCreationFailed }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.emptyAudio }
        self.input = .reader(reader, output)
    }

    func next() throws -> Segment? {
        try Task.checkCancellation()
        if availableCount == 0, let packet = deferredPacket {
            position = packet.start
            buffer = packet.samples
            bufferHead = 0
            deferredPacket = nil
        }
        while !finished && deferredPacket == nil && availableCount < config.maxChunkSamples {
            try Task.checkCancellation()
            try autoreleasepool {
                switch input {
                case .audio(let audio):
                    if let samples = try audio.next() {
                        append(samples, timestamp: .nan)
                    } else {
                        finished = true
                    }
                case .reader(let reader, let output):
                    try appendPacket(reader: reader, output: output)
                }
            }
        }
        let avail = availableCount
        guard avail > 0, let start = position else { return nil }
        let limit = min(avail, config.maxChunkSamples)
        let split = AudioPauseChunker.findSplitPoint(in: Array(buffer[bufferHead..<(bufferHead + limit)]), config: config)
        var count = split?.cutOffsetInBuffer ?? limit
        if (finished || deferredPacket != nil), avail <= limit, avail - count < 3200 {
            count = avail
        }
        guard count > 0 else { throw Failure.emptyAudio }
        let segment = Segment(
            samples: Array(buffer[bufferHead..<(bufferHead + count)]),
            start: Double(start) / Self.rate,
            end: Double(start + count) / Self.rate
        )
        bufferHead += count
        if bufferHead == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            bufferHead = 0
        } else if bufferHead >= 65_536 {
            buffer.removeFirst(bufferHead)
            bufferHead = 0
        }
        position = start + count
        return segment
    }

    private func appendPacket(reader: AVAssetReader, output: AVAssetReaderTrackOutput) throws {
        guard let sample = output.copyNextSampleBuffer() else {
            if reader.status == .failed { throw reader.error ?? Failure.emptyAudio }
            if reader.status == .cancelled { throw CancellationError() }
            finished = true
            return
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        guard let data = CMSampleBufferGetDataBuffer(sample) else { throw Failure.converterCreationFailed }
        let length = CMBlockBufferGetDataLength(data)
        guard length > 0, length % MemoryLayout<Float>.size == 0 else { throw Failure.converterCreationFailed }
        var samples = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        let result = samples.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
        }
        guard result == noErr else { throw Failure.converterCreationFailed }
        samples.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var sumSq: Float = 0
            vDSP_svesq(base, 1, &sumSq, vDSP_Length(buf.count))
            if !sumSq.isFinite {
                for index in buf.indices where !buf[index].isFinite { buf[index] = 0 }
            }
        }
        append(samples, timestamp: timestamp)
    }

    private func append(_ samples: [Float], timestamp: Double) {
        let expected = position.map { $0 + availableCount }
        let inputStart = Int(exactly: (timestamp * Self.rate).rounded())
        guard let expected else {
            let start = inputStart ?? 0
            let skip = start < 0 ? Int(clamping: start.magnitude) : 0
            guard skip < samples.count else { return }
            position = max(0, start)
            buffer.removeAll(keepingCapacity: true)
            bufferHead = 0
            buffer.append(contentsOf: samples.dropFirst(skip))
            return
        }

        // Allow one sample of resampling/PTS rounding noise at packet boundaries.
        let start = inputStart ?? expected
        if start > expected + 1 {
            if availableCount == 0 {
                position = start
                buffer = samples
                bufferHead = 0
            } else {
                deferredPacket = (start, samples)
            }
        } else {
            let drop = start < expected - 1 ? expected.subtractingReportingOverflow(start) : (partialValue: 0, overflow: false)
            guard !drop.overflow, drop.partialValue < samples.count else { return }
            buffer.append(contentsOf: samples.dropFirst(drop.partialValue))
        }
    }
}


// AVAudioFile reads and converts ordinary audio locally and incrementally;
// AVAssetReader is still used for video or an asset with selectable tracks.
private final class StreamingAudioFile {
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let source: AVAudioPCMBuffer
    private let target: AVAudioPCMBuffer
    private var finished = false

    init(_ url: URL) throws {
        file = try AVAudioFile(forReading: url)
        let input = file.processingFormat
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                         channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: format),
              let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 4096),
              let target = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw AudioFileTranscriber.TranscribeError.converterCreationFailed
        }
        self.converter = converter
        self.source = source
        self.target = target
    }

    func next() throws -> [Float]? {
        while !finished {
            try Task.checkCancellation()
            var readError: Error?
            var conversionError: NSError?
            target.frameLength = 0
            let status = converter.convert(to: target, error: &conversionError) { [self] requested, state in
                do {
                    let remaining = file.length - file.framePosition
                    guard remaining > 0 else {
                        state.pointee = .endOfStream
                        return nil
                    }
                    guard requested > 0 else {
                        state.pointee = .noDataNow
                        return nil
                    }
                    let frames = min(Int64(source.frameCapacity), Int64(requested), remaining)
                    try file.read(into: source, frameCount: AVAudioFrameCount(frames))
                    state.pointee = source.frameLength == 0 ? .endOfStream : .haveData
                    return source.frameLength == 0 ? nil : source
                } catch {
                    readError = error
                    state.pointee = .endOfStream
                    return nil
                }
            }
            if let readError { throw readError }
            if status == .error {
                if let conversionError { throw conversionError }
                throw AudioFileTranscriber.TranscribeError.converterCreationFailed
            }
            if status == .endOfStream { finished = true }
            if let samples = target.floatChannelData?[0], target.frameLength > 0 {
                let count = Int(target.frameLength)
                var sumSq: Float = 0
                vDSP_svesq(samples, 1, &sumSq, vDSP_Length(count))
                let buf = UnsafeBufferPointer(start: samples, count: count)
                if sumSq.isFinite {
                    return Array(buf)
                }
                return buf.map { $0.isFinite ? $0 : 0 }
            }
        }
        return nil
    }
}
