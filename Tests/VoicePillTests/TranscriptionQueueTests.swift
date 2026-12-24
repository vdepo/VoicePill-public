import AppKit
import SwiftUI
import AVFoundation
import Foundation
import Testing
@testable import VoicePill

@MainActor private final class QueueContext: FileTranscriptionContext {
    var phase = DictationPhase.idle
    let selectedASRModel = ASRModelOption.defaultModel
    var privateMode = false
    var history = [String]()
    var attempts = [[Float]]()
    var deferOnce = false
    var onDecode: (() -> Void)?

    func ensureModelReady(for target: ASRModelOption) async throws {}

    func decodeFileChunk(_ samples: [Float], model: ASRModelOption) async throws -> String {
        attempts.append(samples)
        onDecode?()
        if deferOnce {
            deferOnce = false
            phase = .recording
            throw FileDecodeDeferred()
        }
        return "Синтетическая фраза"
    }

    func formatFileText(_ raw: String) async -> String { raw }
    func recordFileHistory(_ text: String, model: ASRModelOption, duration: Double) { history.append(text) }
}

@MainActor struct TranscriptionQueueTests {
    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<500 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(done())
    }

    private func makeAudio() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let url = dir.appendingPathComponent("Запись.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        let channel = try #require(buffer.floatChannelData?[0])
        for i in 0..<16_000 { channel[i] = 0.1 * sin(Float(i) * 0.12) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    @Test func pendingConsentFitsQueueWindowWithoutExpandingItsMinimum() async throws {
        _ = NSApplication.shared
        let input = try makeAudio()
        defer { try? FileManager.default.removeItem(at: input.deletingLastPathComponent()) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.formats = Set(TranscriptFormat.allCases)
        queue.add([input])
        try await wait { !queue.jobs[0].tracks.isEmpty }
        let host = NSHostingController(rootView: TranscriptionQueueContent(queue: queue))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        let minimum = NSSize(width: 520, height: 390)
        window.contentMinSize = minimum
        for size in [NSSize(width: 640, height: 460), minimum] {
            window.setContentSize(size)
            host.view.layoutSubtreeIfNeeded()
            #expect(!window.isVisible && !window.isKeyWindow)
            #expect(window.contentMinSize == minimum)
            #expect(host.view.frame.size == size)
        }
    }

    @Test func explicitOptInIsRequiredForStartAndASRRetryAndConsumedOnce() async throws {
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir
        queue.add([input])
        try await wait { !queue.jobs[0].tracks.isEmpty }
        #expect(!queue.canStart && !queue.allowsBackgroundDecoding)
        queue.start()
        #expect(!queue.running && queue.jobs[0].pending)
        let id = queue.jobs[0].id
        queue.cancel(id)
        #expect(!queue.canRetry(queue.jobs[0]))
        queue.retry(id)
        #expect(queue.jobs[0].status == "Отменено" && app.attempts.isEmpty)
        queue.allowsBackgroundDecoding = true
        queue.retry(id)
        try await wait { !queue.jobs[0].outputs.isEmpty && !queue.running }
        #expect(app.attempts.count == 1 && !queue.allowsBackgroundDecoding)
        queue.add([input])
        try await wait { !queue.jobs[1].tracks.isEmpty }
        queue.start()
        #expect(!queue.running && app.attempts.count == 1)
        queue.allowsBackgroundDecoding = true
        queue.start()
        #expect(queue.running && !queue.allowsBackgroundDecoding)
        try await wait { !queue.running }
        #expect(!queue.allowsBackgroundDecoding && app.attempts.count == 2)
    }

    @Test func retryCannotUseNewConsentAfterRevocation() async throws {
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir
        queue.add([input])
        let id = queue.jobs[0].id
        queue.cancel(id)
        queue.allowsBackgroundDecoding = true
        queue.retry(id)
        queue.allowsBackgroundDecoding = false
        queue.allowsBackgroundDecoding = true
        try await wait { !queue.jobs[0].tracks.isEmpty }
        #expect(!queue.running && queue.canStart && app.attempts.isEmpty)
    }

    @Test func probeCancellationRetryAndDictationPriorityPreserveSegment() async throws {
        let input = try makeAudio()
        defer { try? FileManager.default.removeItem(at: input.deletingLastPathComponent()) }
        let app = QueueContext()
        app.deferOnce = true
        let queue = TranscriptionQueue(app: app)
        queue.directory = input.deletingLastPathComponent()
        queue.add([input])
        queue.allowsBackgroundDecoding = true
        queue.start()
        #expect(!queue.running)
        let id = queue.jobs[0].id
        queue.cancel(id)
        queue.allowsBackgroundDecoding = true
        queue.retry(id)
        try await wait { queue.jobs[0].status == "Ожидание диктовки" }
        #expect(app.attempts.count == 1)
        #expect(queue.jobs[0].duration > 0.9)
        app.phase = .idle
        queue.notifyStateChanged()
        try await wait { !queue.running }
        try #require(app.attempts.count == 2)
        #expect(app.attempts[0] == app.attempts[1])
        #expect(app.history.count == 1)
        #expect(queue.jobs[0].outputs.count == 1)
    }

    @Test func retryCannotSilentlySwitchExportDestinationDuringProbe() async throws {
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir
        queue.add([input])
        let id = queue.jobs[0].id
        queue.cancel(id)
        queue.allowsBackgroundDecoding = true
        queue.retry(id)
        queue.directory = dir.appendingPathComponent("Другая папка")
        try await wait { !queue.jobs[0].tracks.isEmpty }
        #expect(queue.canStart && !queue.running && app.attempts.isEmpty)
    }

    @Test func activeCancellationNeverPublishesOrRecordsHistory() async throws {
        let input = try makeAudio()
        defer { try? FileManager.default.removeItem(at: input.deletingLastPathComponent()) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = input.deletingLastPathComponent()
        queue.add([input])
        queue.allowsBackgroundDecoding = true
        try await wait { queue.canStart }
        app.onDecode = { [weak queue] in
            guard let queue else { return }
            queue.cancel(queue.jobs[0].id)
        }
        queue.start()
        try await wait { !queue.running }
        #expect(queue.jobs[0].status == "Отменено")
        #expect(queue.jobs[0].result == nil)
        #expect(queue.jobs[0].outputs.isEmpty)
        #expect(app.history.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: input.deletingLastPathComponent().path) == [input.lastPathComponent])
    }

    @Test func batchExcludesNewFinderJobsAndPreservesPrivacyAndOriginals() async throws {
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let broken = dir.appendingPathComponent("Повреждён.wav")
        try Data([1, 2, 3]).write(to: broken)
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir
        queue.formats = Set(TranscriptFormat.allCases)
        queue.add([input, broken, input])
        queue.allowsBackgroundDecoding = true
        try await wait { queue.canStart }
        queue.formats = []
        queue.start()
        #expect(!queue.running && app.attempts.isEmpty && app.history.isEmpty)
        queue.formats = Set(TranscriptFormat.allCases)
        app.privateMode = true
        queue.start()
        app.privateMode = false
        queue.add([input])
        try await wait { !queue.running && !queue.jobs[3].tracks.isEmpty }
        #expect(!queue.canStart && !queue.allowsBackgroundDecoding)
        #expect(queue.jobs[1].canRetry)
        #expect(queue.jobs[0].outputs.count == 4)
        #expect(queue.jobs[2].outputs.count == 4)
        #expect(Set(queue.jobs.flatMap(\.outputs)).count == 8)
        #expect(queue.jobs[3].pending && queue.jobs[3].outputs.isEmpty)
        #expect(app.history.isEmpty)
        #expect(app.attempts.count == 2)
    }

    @Test func failedExportRetriesWithoutASRAndDoesNotSavePrivateHistory() async throws {
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir.appendingPathComponent("Нет такой папки")
        queue.add([input])
        queue.allowsBackgroundDecoding = true
        try await wait { queue.canStart }
        queue.start()
        try await wait { !queue.running }
        #expect(queue.jobs[0].canRetry && queue.jobs[0].result != nil)
        #expect(app.history.isEmpty)
        queue.add([input])
        queue.directory = dir
        queue.formats = [.txt, .srt]
        app.privateMode = true
        #expect(!queue.allowsBackgroundDecoding && queue.canRetry(queue.jobs[0]))
        queue.retry(queue.jobs[0].id)
        #expect(queue.running && queue.exportOnly)
        app.privateMode = false
        try await wait { !queue.running }
        #expect(app.attempts.count == 1)
        #expect(!queue.exportOnly)
        #expect(queue.jobs[0].outputs.map(\.pathExtension) == ["txt", "srt"])
        #expect(queue.jobs[1].pending)
        #expect(app.history.isEmpty)
    }

    @Test func failedPrivateExportRetryNeverBecomesPublicAgain() async throws {
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir.appendingPathComponent("Нет такой папки")
        queue.add([input])
        queue.allowsBackgroundDecoding = true
        try await wait { queue.canStart }
        queue.start()
        try await wait { !queue.running }
        let id = queue.jobs[0].id
        try #require(queue.jobs[0].result?.isPrivate == false)

        app.privateMode = true
        queue.retry(id)
        app.privateMode = false
        try await wait { !queue.running }
        #expect(queue.jobs[0].result?.isPrivate == true)

        queue.directory = dir
        queue.retry(id)
        try await wait { !queue.running }
        #expect(queue.jobs[0].outputs.count == 1)
        #expect(app.attempts.count == 1)
        #expect(app.history.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_TEST_VIDEO"] != nil))
    func multiTrackRetryRequiresSelectionBeforeStarting() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VOICEPILL_TEST_VIDEO"])
        let input = try makeAudio()
        let dir = input.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = QueueContext()
        let queue = TranscriptionQueue(app: app)
        queue.directory = dir
        queue.add([URL(fileURLWithPath: path)])
        let id = queue.jobs[0].id
        queue.cancel(id)
        queue.allowsBackgroundDecoding = true
        queue.retry(id)
        try await wait { queue.canStart }
        #expect(!queue.running && app.attempts.isEmpty)
        queue.select(id, track: 1)
        #expect(queue.jobs[0].selectedTrack == 1)
        queue.start()
        try await wait { !queue.running }
        #expect(queue.jobs[0].outputs.count == 1)
    }
}
