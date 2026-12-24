import Accelerate
import AVFoundation
import Foundation

/// Загружает локальный аудиофайл, конвертирует его в 16 kHz mono Float32 и сохраняет расшифровку в `.md`.
enum AudioFileTranscriber {
    enum TranscribeError: LocalizedError {
        case unreadableFile(String)
        case converterCreationFailed
        case emptyAudio

        var errorDescription: String? {
            switch self {
            case .unreadableFile(let msg): return "Не удалось открыть аудиофайл: \(msg)"
            case .converterCreationFailed: return "Не удалось создать аудиоконвертер в 16 kHz mono"
            case .emptyAudio: return "Аудиофайл не содержит звука"
            }
        }
    }

    static let targetSampleRate: Double = 16_000
    static let chunkSamples: Int = 16_000 * 25 // 25 секунд на чанк

    /// Читает аудиофайл и возвращает сэмплы 16 kHz mono Float32.
    static func loadMono16kSamples(from url: URL) throws -> [Float] {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            throw TranscribeError.unreadableFile(error.localizedDescription)
        }

        let inputFormat = audioFile.processingFormat
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw TranscribeError.converterCreationFailed
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw TranscribeError.converterCreationFailed
        }

        let totalInputFrames = audioFile.length
        guard totalInputFrames > 0 else {
            throw TranscribeError.emptyAudio
        }

        let readChunkSize: AVAudioFrameCount = 32_768
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: readChunkSize) else {
            throw TranscribeError.converterCreationFailed
        }

        let ratio = targetSampleRate / max(1, inputFormat.sampleRate)
        let outChunkCapacity = AVAudioFrameCount(Double(readChunkSize) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outChunkCapacity) else {
            throw TranscribeError.converterCreationFailed
        }

        var result: [Float] = []
        let estimatedCount = min(Int(Double(totalInputFrames) * ratio) + 1024, 16_000 * 3600 * 4)
        if estimatedCount > 0 {
            result.reserveCapacity(estimatedCount)
        }

        var reachedEOF = false
        var readError: Error?
        while !reachedEOF {
            outputBuffer.frameLength = 0
            var conversionError: NSError?

            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if reachedEOF {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try audioFile.read(into: inputBuffer, frameCount: readChunkSize)
                    if inputBuffer.frameLength == 0 {
                        reachedEOF = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    outStatus.pointee = .haveData
                    return inputBuffer
                } catch {
                    readError = error
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }

            if let readError {
                throw TranscribeError.unreadableFile(readError.localizedDescription)
            }
            if let conversionError {
                throw TranscribeError.unreadableFile(conversionError.localizedDescription)
            }

            if outputBuffer.frameLength > 0, let channelData = outputBuffer.floatChannelData?[0] {
                let count = Int(outputBuffer.frameLength)
                var sumSq: Float = 0
                vDSP_svesq(channelData, 1, &sumSq, vDSP_Length(count))
                let buffer = UnsafeBufferPointer(start: channelData, count: count)
                if sumSq.isFinite {
                    result.append(contentsOf: buffer)
                } else {
                    for sample in buffer {
                        result.append(sample.isFinite ? sample : 0)
                    }
                }
            }

            if status == .endOfStream || status == .error {
                break
            }
        }

        guard !result.isEmpty else {
            throw TranscribeError.emptyAudio
        }
        return result
    }

    /// Разбивает длинный массив сэмплов на чанки по `chunkSamples` (25 с).
    static func splitIntoChunks(_ samples: [Float], chunkSize: Int = chunkSamples) -> [[Float]] {
        guard samples.count > chunkSize else { return [samples] }
        var chunks: [[Float]] = []
        var offset = 0
        while offset < samples.count {
            let end = min(offset + chunkSize, samples.count)
            chunks.append(Array(samples[offset..<end]))
            offset = end
        }
        if chunks.count > 1, let last = chunks.last, last.count < 3_200 {
            let tail = chunks.removeLast()
            chunks[chunks.count - 1].append(contentsOf: tail)
        }
        return chunks
    }

    /// Сохраняет расшифровку в `.md` рядом с исходным файлом.
    /// Если `<name>.md` уже существует, создаёт `<name>_transcript.md`.
    @discardableResult
    static func saveMarkdown(text: String, alongside sourceURL: URL) throws -> URL {
        let directory = sourceURL.deletingLastPathComponent()
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        var targetURL = directory.appendingPathComponent("\(baseName).md")

        if FileManager.default.fileExists(atPath: targetURL.path) {
            targetURL = directory.appendingPathComponent("\(baseName)_transcript.md")
        }

        let header = "# Расшифровка: \(sourceURL.lastPathComponent)\n\n"
        try (header + text + "\n").write(to: targetURL, atomically: true, encoding: .utf8)
        return targetURL
    }
}
