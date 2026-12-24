import AVFoundation
import Foundation
import Testing
@testable import VoicePill

struct StreamingMediaTests {
    @Test func streamsStereoWAVInBoundedChunksOnSourceTimeline() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        pcm.frameLength = 48_000
        let channels = try #require(pcm.floatChannelData)
        for i in 0..<48_000 {
            let frame = Float(sin(Double(i) * 2 * .pi * 440 / 48_000)) * 0.1
            channels[0][i] = frame
            channels[1][i] = frame
        }
        try write(pcm, format: format, to: url)

        let info: StreamingMedia.Info
        do { info = try await StreamingMedia.info(url) } catch { Issue.record("probe: \(error)"); return }
        #expect(info.tracks.count == 1)
        #expect(abs(info.duration - 15) < 0.001)
        let stream: StreamingMedia
        do { stream = try await StreamingMedia(url, track: 0, subtitles: true) } catch { Issue.record("reader: \(error)"); return }
        var elapsed = 0.0
        var sampleCount = 0
        var chunks = 0
        while let chunk = try await stream.next() {
            #expect(abs(chunk.start - elapsed) < 0.002)
            #expect(abs((chunk.end - chunk.start) * 16_000 - Double(chunk.samples.count)) < 0.01)
            #expect(chunk.samples.count <= 112_000)
            #expect(chunk.samples.contains { abs($0) > 0.02 })
            sampleCount += chunk.samples.count
            elapsed = chunk.end
            chunks += 1
        }
        #expect(chunks >= 3)
        #expect(abs(sampleCount - 240_000) <= 32)
        #expect(abs(elapsed - info.duration) < 0.002)
    }

    @Test func malformedFileCannotEnterQueueAsAudio() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a WAV".utf8).write(to: url)
        await #expect(throws: (any Error).self) {
            _ = try await StreamingMedia.info(url)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_TEST_VIDEO"] != nil))
    func videoTrackSelectionKeepsOriginalOffset() async throws {
        guard let path = ProcessInfo.processInfo.environment["VOICEPILL_TEST_VIDEO"] else { return }
        let url = URL(fileURLWithPath: path)
        let info = try await StreamingMedia.info(url)
        #expect(info.tracks.count == 2)
        let first = try await StreamingMedia(url, track: 0, subtitles: true)
        let delayed = try await StreamingMedia(url, track: 1, subtitles: true)
        let a = try await firstSound(in: first, duration: info.duration)
        let b = try await firstSound(in: delayed, duration: info.duration)
        #expect(a < 0.05)
        #expect(abs(b - 2) < 0.06)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_TEST_OFFSET_AUDIO"] != nil))
    func audioOnlyContainerKeepsEditListOffset() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VOICEPILL_TEST_OFFSET_AUDIO"])
        let url = URL(fileURLWithPath: path)
        let info = try await StreamingMedia.info(url)
        #expect(info.tracks.count == 1)
        let stream = try await StreamingMedia(url, track: 0, subtitles: true)
        let first = try await firstSound(in: stream, duration: info.duration)
        #expect(abs(first - 2) < 0.06)
        #expect(abs(info.duration - 5) < 0.06)
    }

    private func firstSound(in stream: StreamingMedia, duration: Double) async throws -> Double {
        while let chunk = try await stream.next() {
            #expect(chunk.end <= duration + 0.05)
            if let index = chunk.samples.firstIndex(where: { abs($0) > 0.02 }) {
                return chunk.start + Double(index) / 16_000
            }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    private func write(_ pcm: AVAudioPCMBuffer, format: AVAudioFormat, to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        for _ in 0..<15 { try file.write(from: pcm) }
    }
}
