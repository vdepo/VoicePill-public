import AppKit
import Foundation

@MainActor
final class SoundService {
    private lazy var startWavData: Data = Self.synthesizeClickWAV(
        startFrequency: 740,
        endFrequency: 1080,
        durationMs: 24,
        amplitude: 0.26
    )

    private lazy var stopWavData: Data = Self.synthesizeClickWAV(
        startFrequency: 660,
        endFrequency: 420,
        durationMs: 28,
        amplitude: 0.24
    )

    private lazy var startSound: NSSound? = NSSound(data: startWavData)
    private lazy var stopSound: NSSound? = NSSound(data: stopWavData)
    private weak var activeSound: NSSound?

    func playStartClick(volume: Float = 0.785) {
        play(sound: startSound, volume: min(max(volume, 0.0), 1.0))
    }

    func playStopClick(volume: Float = 0.34) {
        play(sound: stopSound, volume: min(max(volume, 0.0), 1.0))
    }

    private func play(sound: NSSound?, volume: Float) {
        activeSound?.stop()
        guard let sound else { return }
        sound.stop()
        sound.currentTime = 0
        sound.volume = volume
        activeSound = sound
        sound.play()
    }

    /// Synthesizes a soft, tactile button-click tone as 16-bit mono 44.1 kHz PCM WAV data.
    nonisolated static func synthesizeClickWAV(
        startFrequency: Double,
        endFrequency: Double,
        durationMs: Double,
        amplitude: Double
    ) -> Data {
        let sampleRate = 44_100
        let sampleCount = max(1, Int(Double(sampleRate) * (durationMs / 1000.0)))
        var pcmSamples = [Int16](repeating: 0, count: sampleCount)

        var phase: Double = 0
        for i in 0..<sampleCount {
            let t = Double(i) / Double(max(1, sampleCount - 1))
            let freq = startFrequency + (endFrequency - startFrequency) * t
            phase += (2.0 * Double.pi * freq) / Double(sampleRate)

            // Fast 2ms cosine fade-in + smooth exponential decay for zero harsh pop
            let attack = min(1.0, Double(i) / (Double(sampleRate) * 0.002))
            let decay = exp(-5.5 * t) * (1.0 - t * 0.15)
            let envelope = attack * decay

            let sample = sin(phase) * envelope * amplitude
            let clamped = max(-1.0, min(1.0, sample))
            pcmSamples[i] = Int16(clamped * Double(Int16.max))
        }

        let dataSize = UInt32(sampleCount * MemoryLayout<Int16>.size)
        let riffSize = UInt32(36) + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendLittleEndian(riffSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendLittleEndian(UInt32(16), to: &data)          // PCM chunk size
        appendLittleEndian(UInt16(1), to: &data)           // PCM format
        appendLittleEndian(UInt16(1), to: &data)           // Mono
        appendLittleEndian(UInt32(sampleRate), to: &data)  // Sample rate
        appendLittleEndian(UInt32(sampleRate * 2), to: &data) // Byte rate
        appendLittleEndian(UInt16(2), to: &data)           // Block align
        appendLittleEndian(UInt16(16), to: &data)          // Bits per sample
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendLittleEndian(dataSize, to: &data)

        #if _endian(little)
        pcmSamples.withUnsafeBytes { data.append(contentsOf: $0) }
        #else
        for sample in pcmSamples {
            appendLittleEndian(sample, to: &data)
        }
        #endif
        return data
    }

    private nonisolated static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
