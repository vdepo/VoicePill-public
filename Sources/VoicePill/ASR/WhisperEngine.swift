import Accelerate
import CoreML
import Foundation
import WhisperKit

/// Offline ASR engine powered by WhisperKit (`openai_whisper-large-v3-v20240930_turbo_632MB` on CoreML/ANE).
actor WhisperEngine {
    static let modelVariant = "openai_whisper-large-v3-v20240930_turbo_632MB"
    static let modelRepo = "argmaxinc/whisperkit-coreml"

    enum InferencePriority: Sendable {
        case live
        case backgroundFile
    }

    private var whisperKit: WhisperKit?
    private var prepareTask: Task<Void, Never>?
    private var prepareTaskID: UUID?
    private var prepareWaiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var cancelledPrepareWaiters: Set<UUID> = []
    private var activeRawCount = 0
    private var isInferenceRunning = false
    private var inferenceWaiters: [(continuation: CheckedContinuation<Void, Never>, priority: InferencePriority)] = []

    private let customCacheDirectory: URL?
    private let prepareHook: (@Sendable (@escaping @Sendable (ModelLoadState) -> Void) async throws -> Void)?

    init(
        cacheDirectory: URL? = nil,
        prepareHook: (@Sendable (@escaping @Sendable (ModelLoadState) -> Void) async throws -> Void)? = nil
    ) {
        self.customCacheDirectory = cacheDirectory
        self.prepareHook = prepareHook
    }

    nonisolated var cacheDirectory: URL {
        if let customCacheDirectory {
            return customCacheDirectory
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("VoicePill", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent("whisper-large-v3-turbo", isDirectory: true)
    }

    nonisolated func isCachedLocally() -> Bool {
        findLocalModelFolder() != nil
    }

    private static let downloadMarkerFilename = ".voicepill-download-complete"
    private static let repairMarkerFilename = ".voicepill-repair-required"
    static let prewarmMarkerPrefix = ".voicepill-prewarmed-"

    nonisolated static func prewarmMarkerFilename(
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        computeKey: String = "cpuANE"
    ) -> String {
        let sanitized = String(osVersion.map { ch in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-")) ? ch : "_"
        })
        return "\(prewarmMarkerPrefix)\(sanitized)-\(computeKey)"
    }

    nonisolated static func needsPrewarm(
        in folder: URL,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        computeKey: String = "cpuANE"
    ) -> Bool {
        let marker = folder.appendingPathComponent(prewarmMarkerFilename(osVersion: osVersion, computeKey: computeKey))
        return !FileManager.default.fileExists(atPath: marker.path)
    }

    nonisolated static func markPrewarmed(
        in folder: URL,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        computeKey: String = "cpuANE"
    ) {
        clearPrewarmMarkers(in: folder)
        let marker = folder.appendingPathComponent(prewarmMarkerFilename(osVersion: osVersion, computeKey: computeKey))
        try? Data("ok\n".utf8).write(to: marker, options: .atomic)
    }

    nonisolated static func clearPrewarmMarkers(in folder: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(prewarmMarkerPrefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Resource/permission failures do not imply that the downloaded weights are invalid.
    /// Framework errors can wrap a lower-level failure; bound traversal even for cyclic errors.
    private nonisolated static func preservesModelCache(_ error: Error) -> Bool {
        var current: Error? = error
        for _ in 0..<8 {
            guard let failure = current else { break }
            let ns = failure as NSError
            if failure is CancellationError { return true }
            if let url = failure as? URLError {
                switch url.code {
                case .cancelled, .timedOut, .notConnectedToInternet, .networkConnectionLost,
                     .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .resourceUnavailable,
                     .dataNotAllowed, .cannotWriteToFile, .cannotCreateFile: return true
                default: break
                }
            }
            if let cocoa = failure as? CocoaError {
                switch cocoa.code {
                case .userCancelled, .fileWriteOutOfSpace, .fileWriteVolumeReadOnly,
                     .fileWriteNoPermission, .fileReadNoPermission: return true
                default: break
                }
            }
            if let posix = failure as? POSIXError {
                switch posix.code {
                case .ENOSPC, .EDQUOT, .ENOMEM, .EACCES, .EPERM, .EROFS, .EBUSY,
                     .EMFILE, .ENFILE, .EINTR, .EAGAIN, .ECANCELED: return true
                default: break
                }
            }
            current = ns.userInfo[NSUnderlyingErrorKey] as? Error
        }
        return false
    }

    nonisolated static func markFailedLoad(in folder: URL, error: Error) throws {
        guard !Task.isCancelled, !preservesModelCache(error) else { return }
        let marker = folder.appendingPathComponent(downloadMarkerFilename)
        let repair = folder.appendingPathComponent(repairMarkerFilename)
        // Keep model data until a complete replacement for each file has arrived.
        clearPrewarmMarkers(in: folder)
        try Data().write(to: repair, options: .atomic)
        try FileManager.default.removeItem(at: marker)
    }

    nonisolated static func needsRepair(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(repairMarkerFilename).path)
    }

    private static let requiredCoreMLFiles = [
        "AudioEncoder.mlmodelc/coremldata.bin",
        "AudioEncoder.mlmodelc/weights/weight.bin",
        "MelSpectrogram.mlmodelc/coremldata.bin",
        "MelSpectrogram.mlmodelc/weights/weight.bin",
        "TextDecoder.mlmodelc/coremldata.bin",
        "TextDecoder.mlmodelc/weights/weight.bin",
        "TextDecoderContextPrefill.mlmodelc/coremldata.bin",
        "TextDecoderContextPrefill.mlmodelc/weights/weight.bin"
    ]

    nonisolated func requiredCoreMLFilesExist(in folder: URL) -> Bool {
        let fm = FileManager.default
        return Self.requiredCoreMLFiles.allSatisfy { rel in
            let path = folder.appendingPathComponent(rel).path
            guard fm.fileExists(atPath: path) else { return false }
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            return size > 0
        }
    }

    nonisolated func isCompleteModelFolder(_ folder: URL) -> Bool {
        let fm = FileManager.default
        let marker = folder.appendingPathComponent(Self.downloadMarkerFilename)
        guard fm.fileExists(atPath: marker.path), !Self.needsRepair(in: folder) else { return false }
        return requiredCoreMLFilesExist(in: folder)
    }

    nonisolated func findLocalModelFolder() -> URL? {
        let fm = FileManager.default
        let base = cacheDirectory
        guard fm.fileExists(atPath: base.path) else { return nil }

        // Check direct or nested HuggingFace cache layout for a completed download.
        let candidates = [
            base,
            base.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(Self.modelVariant)", isDirectory: true)
        ]
        for candidate in candidates {
            if isCompleteModelFolder(candidate) {
                return candidate
            }
        }

        if let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                if url.lastPathComponent == "AudioEncoder.mlmodelc" {
                    let parent = url.deletingLastPathComponent()
                    if isCompleteModelFolder(parent) {
                        return parent
                    }
                }
            }
        }
        return nil
    }

    func prepareModel(onProgress: @escaping @Sendable (ModelLoadState) -> Void) async throws {
        try Task.checkCancellation()
        if whisperKit != nil {
            onProgress(.ready)
            return
        }

        // If a previous prepareTask is winding down after cancellation, wait for it to clear
        // before deciding whether to start a fresh prepareTask.
        while let existing = prepareTask, existing.isCancelled {
            await existing.value
            try Task.checkCancellation()
            if whisperKit != nil {
                onProgress(.ready)
                return
            }
        }

        if prepareTask == nil {
            let taskID = UUID()
            prepareTaskID = taskID
            prepareTask = Task<Void, Never> {
                await self.runPrepareTask(id: taskID, onProgress: onProgress)
            }
        }

        let waiterID = UUID()
        defer { cancelledPrepareWaiters.remove(waiterID) }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if cancelledPrepareWaiters.remove(waiterID) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    if prepareWaiters.isEmpty {
                        prepareTask?.cancel()
                    }
                    return
                }
                if prepareTask == nil {
                    if whisperKit != nil {
                        continuation.resume(returning: ())
                    } else {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }
                prepareWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task { await self.cancelPrepareWaiter(id: waiterID) }
        }

        try Task.checkCancellation()
        if whisperKit != nil {
            onProgress(.ready)
        }
    }

    private func runPrepareTask(id: UUID, onProgress: @escaping @Sendable (ModelLoadState) -> Void) async {
        let result: Result<Void, Error>
        do {
            if let prepareHook {
                try await prepareHook(onProgress)
            } else {
                try await performPrepareModel(onProgress: onProgress)
            }
            result = .success(())
        } catch {
            result = .failure(error)
        }
        finishPrepareTask(id: id, result: result)
    }

    private func finishPrepareTask(id: UUID, result: Result<Void, Error>) {
        if prepareTaskID == id {
            prepareTask = nil
            prepareTaskID = nil
        }
        let waiters = prepareWaiters
        prepareWaiters.removeAll()
        for continuation in waiters.values {
            continuation.resume(with: result)
        }
    }

    private func cancelPrepareWaiter(id: UUID) {
        if let continuation = prepareWaiters.removeValue(forKey: id) {
            continuation.resume(throwing: CancellationError())
            if prepareWaiters.isEmpty {
                prepareTask?.cancel()
            }
        } else {
            cancelledPrepareWaiters.insert(id)
        }
    }

    private func performPrepareModel(onProgress: @escaping @Sendable (ModelLoadState) -> Void) async throws {

        do {
            let alreadyCached = isCachedLocally()
            onProgress(alreadyCached ? .loading(detail: "Подготовка Whisper (в память)...") : .checking)
            let fm = FileManager.default
            if !fm.fileExists(atPath: cacheDirectory.path) {
                try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            }

            let modelFolder: URL
            if let existing = findLocalModelFolder() {
                modelFolder = existing
            } else {
                onProgress(.downloading(progress: 0.0, detail: "Скачивание Whisper..."))
                modelFolder = try await downloadModelWithMirrors(onProgress: onProgress)
                try Task.checkCancellation()
                let marker = modelFolder.appendingPathComponent(Self.downloadMarkerFilename)
                if Self.needsRepair(in: modelFolder) {
                    try fm.removeItem(at: modelFolder.appendingPathComponent(Self.repairMarkerFilename))
                }
                try Data("ok\n".utf8).write(to: marker, options: .atomic)
                Self.clearPrewarmMarkers(in: modelFolder)
            }

            let shouldPrewarm = Self.needsPrewarm(in: modelFolder)
            onProgress(.loading(detail: shouldPrewarm ? "Компиляция Whisper под систему..." : "Подготовка Whisper (в память)..."))
            let computeOptions = ModelComputeOptions(
                audioEncoderCompute: .cpuAndNeuralEngine,
                textDecoderCompute: .cpuAndNeuralEngine
            )
            let config = WhisperKitConfig(
                modelFolder: modelFolder.path,
                computeOptions: computeOptions,
                verbose: false,
                prewarm: shouldPrewarm,
                load: true,
                download: false
            )
            do {
                let kit = try await WhisperKit(config)
                self.whisperKit = kit
                if shouldPrewarm {
                    Self.markPrewarmed(in: modelFolder)
                }
                onProgress(.ready)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                try Self.markFailedLoad(in: modelFolder, error: error)
                throw error
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            onProgress(.failed(error.localizedDescription))
            throw error
        }
    }

    nonisolated static func trimSilence(_ samples: [Float], dictation: Bool = false) -> [Float] {
        guard !samples.isEmpty else { return [] }

        let frameSize = 320 // 20 ms at 16 kHz
        let threshold: Float = dictation ? WhisperRecordingGate.chunkConfig.speechPresenceRMS : 0.005
        let rmsThresholdSq = threshold * threshold
        let paddingSamples = 2_400 // 150 ms at 16 kHz

        var firstSpeechStart: Int?
        var lastSpeechEnd = 0
        var sawNonFinite = false

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var start = 0
            while start < samples.count {
                let end = min(start + frameSize, samples.count)
                let count = end - start
                var sumSq: Float = 0
                vDSP_svesq(base + start, 1, &sumSq, vDSP_Length(count))
                if !sumSq.isFinite {
                    sawNonFinite = true
                    sumSq = 0
                    for i in start..<end {
                        let raw = base[i]
                        if raw.isFinite {
                            sumSq += raw * raw
                        }
                    }
                }
                if sumSq >= rmsThresholdSq * Float(count) {
                    if firstSpeechStart == nil {
                        firstSpeechStart = start
                    }
                    lastSpeechEnd = end
                }
                start = end
            }
        }

        guard let speechStart = firstSpeechStart else {
            return []
        }

        let trimStart = max(0, speechStart - paddingSamples)
        let trimEnd = min(samples.count, lastSpeechEnd + paddingSamples)
        if sawNonFinite {
            return samples[trimStart..<trimEnd].map { $0.isFinite ? $0 : 0 }
        }
        if trimStart == 0 && trimEnd == samples.count { return samples }
        return Array(samples[trimStart..<trimEnd])
    }

    private func acquireInferenceLock(priority: InferencePriority = .live) async {
        while isInferenceRunning {
            await withCheckedContinuation { continuation in
                inferenceWaiters.append((continuation, priority))
            }
        }
        isInferenceRunning = true
    }

    private func releaseInferenceLock() {
        isInferenceRunning = false
        guard !inferenceWaiters.isEmpty else { return }
        if let liveIndex = inferenceWaiters.firstIndex(where: { $0.priority == .live }) {
            let next = inferenceWaiters.remove(at: liveIndex)
            next.continuation.resume()
        } else {
            let next = inferenceWaiters.removeFirst()
            next.continuation.resume()
        }
    }

    /// Pure priority queue helper for unit tests: picks the first live waiter before background file waiters.
    nonisolated static func nextInferenceWaiterIndex(in priorities: [InferencePriority]) -> Int? {
        guard !priorities.isEmpty else { return nil }
        return priorities.firstIndex(of: .live) ?? 0
    }

    private static let silenceHallucinationRegex: NSRegularExpression? = {
        // Match credit tails (names, initials like "А.", domains like "Amara.org") without crossing unrelated sentence boundaries.
        let creditTail = #"(?:\s+(?:[^\n.!?]|(?<=\b[А-ЯЁA-Z])\.|(?<=[a-zA-Z0-9])\.(?=[a-zA-Z0-9]))+)"#
        let creditPhrases = [
            #"субтитры\s+создавал[а]?(?:"# + creditTail + ")?",
            #"субтитры\s+сделал[а]?(?:"# + creditTail + ")?",
            #"редактор\s+субтитров(?:"# + creditTail + ")?",
            #"корректор"# + creditTail,
            #"subtitles\s+by(?:"# + creditTail + ")?"
        ]
        let fixedPhrases = [
            #"продолжение\s+следует"#,
            #"спасибо\s+за\s+просмотр"#,
            #"подписывайтесь\s+на\s+канал"#,
            #"ставьте\s+лайки"#,
            #"до\s+новых\s+встреч"#,
            #"thank\s+you\s+for\s+watching"#,
            #"thanks\s+for\s+watching"#
        ]
        let singlePhrase = "(?:" + (fixedPhrases + creditPhrases).joined(separator: "|") + ")"
        let trailingSentence = singlePhrase + #"(?:\s*(?:,\s*|\s+и\s+|\s+and\s+)"# + singlePhrase + #")*[.!?…\s"'»)\]]*$"#
        let pattern = #"(^|[.!?…]["'»)\]]*\s*)"# + trailingSentence
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    nonisolated static func stripSilenceHallucinations(_ text: String) -> String {
        var current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty, let regex = silenceHallucinationRegex else {
            return current
        }

        // Loop so consecutive trailing hallucinations (e.g. "Спасибо за просмотр! Подписывайтесь на канал!") are all stripped.
        while !current.isEmpty {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            let updated = regex.stringByReplacingMatches(in: current, options: [], range: range, withTemplate: "$1")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if updated == current {
                break
            }
            current = updated
        }
        return current
    }

    private nonisolated static func cleanTranscriptionSegments(_ segments: [String]) -> String {
        let joined = segments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripSilenceHallucinations(joined)
    }

    private static let defaultDecodingOptions = DecodingOptions(
        verbose: false,
        task: .transcribe,
        language: "ru",
        temperature: 0.0,
        temperatureFallbackCount: 0,
        usePrefillPrompt: true,
        usePrefillCache: true,
        detectLanguage: false,
        skipSpecialTokens: true,
        withoutTimestamps: true,
        concurrentWorkerCount: 1
    )

    func transcribeRaw(
        samples: [Float],
        priority: InferencePriority = .live,
        dictation: Bool = false,
        beforeDecode: (@Sendable () async throws -> Void)? = nil
    ) async throws -> String {
        guard let whisperKit else {
            throw ParakeetEngineError.modelNotLoaded
        }
        guard dictation || samples.count >= 1600 else {
            throw ParakeetEngineError.emptyAudio
        }

        var trimmed = Self.trimSilence(samples, dictation: dictation)
        guard !trimmed.isEmpty else { return "" }
        // Pad after trimming so a short word at stop survives the model's minimum.
        if dictation, trimmed.count < 3_200 {
            trimmed.append(contentsOf: repeatElement(Float(0), count: 3_200 - trimmed.count))
        }

        activeRawCount += 1
        defer { activeRawCount -= 1 }
        DictationTiming.current?.mark("lockRequested")
        await acquireInferenceLock(priority: priority)
        DictationTiming.current?.mark("lockAcquired")
        defer { releaseInferenceLock() }
        try Task.checkCancellation()

        // A file may have waited behind a cancelled but still draining decode.
        // Recheck its admission after obtaining the lock; dictation has no callback.
        if let beforeDecode {
            try await beforeDecode()
            try Task.checkCancellation()
        }

        DictationTiming.current?.mark("decodeBegin")
        let results = try await whisperKit.transcribe(audioArray: trimmed, decodeOptions: Self.defaultDecodingOptions)
        DictationTiming.current?.mark("decodeEnd")
        return Self.cleanTranscriptionSegments(results.map(\.text))
    }

    func transcribeLive(samples: [Float]) async throws -> String {
        guard let whisperKit, samples.count >= 6400 else {
            return ""
        }
        // Yield immediately when chunk/final transcribeRaw is queued or running to avoid CoreML contention.
        guard activeRawCount == 0, !isInferenceRunning else {
            return ""
        }
        let trimmed = Self.trimSilence(samples)
        guard trimmed.count >= 3200 else {
            return ""
        }

        isInferenceRunning = true
        defer { releaseInferenceLock() }

        let results = try await whisperKit.transcribe(audioArray: trimmed, decodeOptions: Self.defaultDecodingOptions)
        return Self.cleanTranscriptionSegments(results.map(\.text))
    }

    // MARK: - Fast Multi-Mirror & Chunked Download

    private enum MirrorKind: Sendable {
        case modelScope
        case huggingFace
    }

    private struct WhisperMirror: Sendable {
        let name: String
        let kind: MirrorKind
        let resolveBaseURL: URL
        let manifestURL: URL

        func fileURL(relativePath: String) -> URL {
            var url = resolveBaseURL
            for component in relativePath.split(separator: "/") {
                url.appendPathComponent(String(component), isDirectory: false)
            }
            return url
        }
    }

    private struct ManifestFile: Sendable {
        let relativePath: String // Relative to model folder root (e.g. "AudioEncoder.mlmodelc/weights/weight.bin")
        let size: Int64
    }

    private static let mirrorWorkerCount = 4
    private static let chunkThresholdBytes: Int64 = 4 * 1024 * 1024 // 4 MiB
    private static let chunkSizeBytes: Int64 = 4 * 1024 * 1024 // 4 MiB
    private static let maxChunkAttempts = 3
    private static let maxConsecutiveChunkFailures = 4
    private static let watchdogWarmupSeconds: TimeInterval = 6.0
    private static let watchdogMinSpeedBytesPerSec: Double = 200_000.0
    private static let watchdogStallDurationSeconds: TimeInterval = 6.0

    private static var defaultMirrors: [WhisperMirror] {
        [
            WhisperMirror(
                name: "modelscope.cn",
                kind: .modelScope,
                resolveBaseURL: URL(string: "https://modelscope.cn/models/\(modelRepo)/resolve/master/\(modelVariant)")!,
                manifestURL: URL(string: "https://modelscope.cn/api/v1/models/\(modelRepo)/repo/files?Revision=master&Root=\(modelVariant)&Recursive=true")!
            ),
            WhisperMirror(
                name: "huggingface.co",
                kind: .huggingFace,
                resolveBaseURL: URL(string: "https://huggingface.co/\(modelRepo)/resolve/main/\(modelVariant)")!,
                manifestURL: URL(string: "https://huggingface.co/api/models/\(modelRepo)/tree/main/\(modelVariant)?recursive=true")!
            )
        ]
    }

    private func downloadModelWithMirrors(
        onProgress: @escaping @Sendable (ModelLoadState) -> Void
    ) async throws -> URL {
        let targetFolder = cacheDirectory
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(Self.modelRepo, isDirectory: true)
            .appendingPathComponent(Self.modelVariant, isDirectory: true)
        try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)

        let mirrors = await Self.selectOrderedMirrors()
        var cachedManifest: [ManifestFile]?
        var lastMirrorError: Error?

        for mirror in mirrors {
            try Task.checkCancellation()
            do {
                let manifest: [ManifestFile]
                if let existing = cachedManifest {
                    manifest = existing
                } else {
                    manifest = try await Self.fetchManifest(preferring: mirror, allMirrors: mirrors)
                    cachedManifest = manifest
                }

                NSLog("[VoicePill] Downloading Whisper from mirror: %@ (%d files)", mirror.name, manifest.count)
                try await Self.downloadFromMirror(
                    mirror,
                    files: manifest,
                    to: targetFolder,
                    onProgress: onProgress
                )
                try verifyDownloadedModel(in: targetFolder, manifest: manifest)
                return targetFolder
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                lastMirrorError = error
                NSLog(
                    "[VoicePill] Whisper mirror %@ failed (%@), trying next",
                    mirror.name,
                    error.localizedDescription
                )
            }
        }

        // An SDK cache hit after a failed repair would re-promote the very same invalid files.
        try Task.checkCancellation()
        if Self.needsRepair(in: targetFolder) {
            throw lastMirrorError ?? URLError(.cannotDecodeContentData)
        }
        NSLog("[VoicePill] All Whisper mirrors failed, falling back to WhisperKit.download")
        let fallbackFolder = try await WhisperKit.download(
            variant: Self.modelVariant,
            downloadBase: cacheDirectory,
            from: Self.modelRepo,
            progressCallback: { progress in
                let fraction = min(max(progress.fractionCompleted, 0.0), 1.0)
                onProgress(.downloading(progress: fraction, detail: "Скачивание Whisper..."))
            }
        )
        guard requiredCoreMLFilesExist(in: fallbackFolder) else {
            throw NSError(
                domain: "VoicePill.WhisperEngine",
                code: -21,
                userInfo: [NSLocalizedDescriptionKey: "Неполная модель Whisper после загрузки (отсутствует coremldata.bin)"]
            )
        }
        return fallbackFolder
    }

    private func verifyDownloadedModel(in folder: URL, manifest: [ManifestFile]) throws {
        let fm = FileManager.default
        guard requiredCoreMLFilesExist(in: folder) else {
            throw NSError(
                domain: "VoicePill.WhisperEngine",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Отсутствуют обязательные CoreML-файлы (coremldata.bin)"]
            )
        }
        for file in manifest {
            let fileURL = Self.destinationURL(in: folder, relativePath: file.relativePath)
            guard fm.fileExists(atPath: fileURL.path) else {
                throw NSError(
                    domain: "VoicePill.WhisperEngine",
                    code: -22,
                    userInfo: [NSLocalizedDescriptionKey: "Не найден файл модели: \(file.relativePath)"]
                )
            }
            if file.size > 0 {
                let attrs = try fm.attributesOfItem(atPath: fileURL.path)
                let actualSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                guard actualSize == file.size else {
                    throw NSError(
                        domain: "VoicePill.WhisperEngine",
                        code: -23,
                        userInfo: [NSLocalizedDescriptionKey: "Неверный размер файла \(file.relativePath): \(actualSize) из \(file.size)"]
                    )
                }
            }
        }
    }

    private nonisolated static func destinationURL(in folder: URL, relativePath: String) -> URL {
        var url = folder
        for component in relativePath.split(separator: "/") {
            url.appendPathComponent(String(component), isDirectory: false)
        }
        return url
    }

    private nonisolated static func selectOrderedMirrors() async -> [WhisperMirror] {
        let mirrors = defaultMirrors
        let probeBytes: Int64 = 2_097_152 // 2 MiB
        let probeTimeout: TimeInterval = 3.0
        let probePath = "AudioEncoder.mlmodelc/weights/weight.bin"

        let speeds: [(mirror: WhisperMirror, bytesPerSecond: Double)] = await withTaskGroup(
            of: (WhisperMirror, Double)?.self
        ) { group in
            for mirror in mirrors {
                group.addTask {
                    let probe = MirrorSpeedProbe(maxBytes: probeBytes)
                    let probeURL = mirror.fileURL(relativePath: probePath)
                    guard let speed = await probe.measure(url: probeURL, timeout: probeTimeout) else {
                        return nil
                    }
                    return (mirror, speed)
                }
            }

            var collected: [(WhisperMirror, Double)] = []
            for await item in group {
                if let item {
                    collected.append(item)
                }
            }
            return collected
        }

        guard !speeds.isEmpty else {
            NSLog("[VoicePill] Whisper mirror probes failed, using default mirror order")
            return mirrors
        }

        let sortedReachable = speeds.sorted { $0.bytesPerSecond > $1.bytesPerSecond }
        let summary = sortedReachable
            .map { String(format: "%@=%.2f MB/s", $0.mirror.name, $0.bytesPerSecond / 1_000_000.0) }
            .joined(separator: ", ")
        NSLog("[VoicePill] Whisper mirror speeds: %@", summary)

        let reachableNames = Set(sortedReachable.map(\.mirror.name))
        let remaining = mirrors.filter { !reachableNames.contains($0.name) }
        return sortedReachable.map(\.mirror) + remaining
    }

    private nonisolated static func fetchManifest(
        preferring primary: WhisperMirror,
        allMirrors: [WhisperMirror]
    ) async throws -> [ManifestFile] {
        let candidates = [primary] + allMirrors.filter { $0.name != primary.name }
        var lastError: Error?

        for mirror in candidates {
            try Task.checkCancellation()
            do {
                let files = try await fetchManifest(from: mirror)
                let relPaths = Set(files.map(\.relativePath))
                guard requiredCoreMLFiles.allSatisfy({ relPaths.contains($0) }) else {
                    throw NSError(
                        domain: "VoicePill.WhisperEngine",
                        code: -24,
                        userInfo: [NSLocalizedDescriptionKey: "Манифест \(mirror.name) не содержит все 4 CoreML-модуля"]
                    )
                }
                return files
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }

        throw lastError ?? NSError(
            domain: "VoicePill.WhisperEngine",
            code: -25,
            userInfo: [NSLocalizedDescriptionKey: "Не удалось получить список файлов Whisper"]
        )
    }

    private nonisolated static func fetchManifest(from mirror: WhisperMirror) async throws -> [ManifestFile] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (data, response) = try await session.data(from: mirror.manifestURL)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(
                domain: "VoicePill.WhisperEngine",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(code) при получении списка файлов от \(mirror.name)"]
            )
        }

        let prefix = modelVariant + "/"
        switch mirror.kind {
        case .modelScope:
            struct Response: Decodable {
                struct DataPayload: Decodable {
                    struct FileEntry: Decodable {
                        let Path: String
                        let entryType: String
                        let Size: Int64?

                        enum CodingKeys: String, CodingKey {
                            case Path
                            case entryType = "Type"
                            case Size
                        }
                    }
                    let Files: [FileEntry]
                }
                let Code: Int
                let Data: DataPayload?
            }
            let decoded = try JSONDecoder().decode(Response.self, from: data)
            guard decoded.Code == 200, let entries = decoded.Data?.Files else {
                throw NSError(
                    domain: "VoicePill.WhisperEngine",
                    code: -26,
                    userInfo: [NSLocalizedDescriptionKey: "Некорректный ответ API ModelScope (Code=\(decoded.Code))"]
                )
            }
            return entries.compactMap { entry in
                guard entry.entryType == "blob", entry.Path.hasPrefix(prefix) else { return nil }
                let rel = String(entry.Path.dropFirst(prefix.count))
                guard !rel.isEmpty else { return nil }
                return ManifestFile(relativePath: rel, size: entry.Size ?? 0)
            }

        case .huggingFace:
            struct Entry: Decodable {
                let type: String
                let path: String
                let size: Int64?
            }
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            return entries.compactMap { entry in
                guard entry.type == "file", entry.path.hasPrefix(prefix) else { return nil }
                let rel = String(entry.path.dropFirst(prefix.count))
                guard !rel.isEmpty else { return nil }
                return ManifestFile(relativePath: rel, size: entry.size ?? 0)
            }
        }
    }

    private nonisolated static func downloadFromMirror(
        _ mirror: WhisperMirror,
        files: [ManifestFile],
        to targetFolder: URL,
        onProgress: @escaping @Sendable (ModelLoadState) -> Void
    ) async throws {
        let totalBytes = files.reduce(Int64(0)) { $0 + max(0, $1.size) }
        let tracker = WhisperDownloadProgressTracker(totalBytes: totalBytes, onProgress: onProgress)

        let fm = FileManager.default
        var pendingFiles: [ManifestFile] = []
        var preexistingBytes: Int64 = 0

        let repair = needsRepair(in: targetFolder)
        for file in files {
            let dest = destinationURL(in: targetFolder, relativePath: file.relativePath)
            if !repair, file.size > 0,
               fm.fileExists(atPath: dest.path),
               let attrs = try? fm.attributesOfItem(atPath: dest.path),
               let actualSize = (attrs[.size] as? NSNumber)?.int64Value,
               actualSize == file.size {
                preexistingBytes += file.size
            } else {
                pendingFiles.append(file)
            }
        }

        tracker.setInitialCompletedBytes(preexistingBytes)
        if pendingFiles.isEmpty {
            return
        }

        let smallFiles = pendingFiles.filter { $0.size < chunkThresholdBytes }
        let largeFiles = pendingFiles
            .filter { $0.size >= chunkThresholdBytes }
            .sorted { $0.size > $1.size }

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                if !smallFiles.isEmpty {
                    try await downloadSmallFiles(
                        smallFiles,
                        from: mirror,
                        to: targetFolder,
                        tracker: tracker
                    )
                }
                for largeFile in largeFiles {
                    try Task.checkCancellation()
                    try await downloadLargeFileChunked(
                        largeFile,
                        from: mirror,
                        to: targetFolder,
                        tracker: tracker
                    )
                }
            }
            group.addTask {
                try await runSpeedWatchdog(tracker: tracker)
            }

            try await group.next()!
            group.cancelAll()
        }
    }

    private nonisolated static func runSpeedWatchdog(tracker: WhisperDownloadProgressTracker) async throws {
        let startTime = ProcessInfo.processInfo.systemUptime
        var lowSpeedSince: TimeInterval?

        while !Task.isCancelled {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            try Task.checkCancellation()

            let now = ProcessInfo.processInfo.systemUptime
            guard (now - startTime) >= watchdogWarmupSeconds else {
                continue
            }

            let speed = tracker.sampleRecentSpeed(now: now)
            if speed < watchdogMinSpeedBytesPerSec {
                if let since = lowSpeedSince {
                    if (now - since) >= watchdogStallDurationSeconds {
                        throw NSError(
                            domain: "VoicePill.WhisperEngine",
                            code: -12,
                            userInfo: [NSLocalizedDescriptionKey: "Скорость загрузки Whisper упала ниже 200 КБ/с дольше 6 секунд"]
                        )
                    }
                } else {
                    lowSpeedSince = now
                }
            } else {
                lowSpeedSince = nil
            }
        }
    }

    private nonisolated static func downloadSmallFiles(
        _ files: [ManifestFile],
        from mirror: WhisperMirror,
        to targetFolder: URL,
        tracker: WhisperDownloadProgressTracker
    ) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 45
        config.httpMaximumConnectionsPerHost = 6
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let fm = FileManager.default

        try await withThrowingTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            let initialWorkers = min(mirrorWorkerCount, files.count)

            func enqueueNext() {
                guard nextIndex < files.count else { return }
                let file = files[nextIndex]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    let url = mirror.fileURL(relativePath: file.relativePath)
                    let (data, response) = try await session.data(from: url)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                        throw NSError(
                            domain: "VoicePill.WhisperEngine",
                            code: code,
                            userInfo: [NSLocalizedDescriptionKey: "HTTP \(code) при загрузке \(file.relativePath)"]
                        )
                    }
                    if file.size > 0 && Int64(data.count) != file.size {
                        throw NSError(
                            domain: "VoicePill.WhisperEngine",
                            code: -27,
                            userInfo: [NSLocalizedDescriptionKey: "Неполный файл \(file.relativePath): \(data.count) из \(file.size)"]
                        )
                    }

                    let dest = destinationURL(in: targetFolder, relativePath: file.relativePath)
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Task.checkCancellation()
                    try data.write(to: dest, options: .atomic)
                    tracker.addCompletedBytes(Int64(data.count))
                }
            }

            for _ in 0..<initialWorkers {
                enqueueNext()
            }
            while try await group.next() != nil {
                enqueueNext()
            }
        }
    }

    private nonisolated static func downloadLargeFileChunked(
        _ file: ManifestFile,
        from mirror: WhisperMirror,
        to targetFolder: URL,
        tracker: WhisperDownloadProgressTracker
    ) async throws {
        let fm = FileManager.default
        let dest = destinationURL(in: targetFolder, relativePath: file.relativePath)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partURL = dest.appendingPathExtension("part")
        try? fm.removeItem(at: partURL)

        let writer = try ChunkFileWriter(url: partURL, totalBytes: file.size)
        let chunkSession = ChunkedDownloadSession()
        let coordinator = ChunkCoordinator(totalBytes: file.size, chunkSize: chunkSizeBytes)
        let url = mirror.fileURL(relativePath: file.relativePath)

        var succeeded = false
        defer {
            try? writer.close()
            chunkSession.invalidate()
            if !succeeded {
                try? fm.removeItem(at: partURL)
            }
        }

        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                let workerCount = min(mirrorWorkerCount, coordinator.chunkCount)
                for _ in 0..<workerCount {
                    group.addTask {
                        while let chunk = try await coordinator.nextChunk() {
                            try Task.checkCancellation()
                            do {
                                let data = try await chunkSession.downloadChunk(
                                    url: url,
                                    chunk: chunk,
                                    expectedTotalBytes: file.size
                                ) { delta in
                                    tracker.recordChunkDelta(chunkIndex: chunk.index, delta: delta)
                                }
                                try writer.write(data: data, atOffset: UInt64(chunk.start))
                                tracker.completeChunk(chunkIndex: chunk.index, bytes: Int64(data.count))
                                await coordinator.markSucceeded()
                            } catch is CancellationError {
                                throw CancellationError()
                            } catch {
                                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                                    throw CancellationError()
                                }
                                tracker.resetInFlightChunk(chunkIndex: chunk.index)
                                try await coordinator.markFailed(
                                    chunk: chunk,
                                    error: error,
                                    maxAttempts: maxChunkAttempts,
                                    maxConsecutiveFailures: maxConsecutiveChunkFailures
                                )
                                try? await Task.sleep(nanoseconds: 200_000_000)
                            }
                        }
                    }
                }
                try await group.waitForAll()
            }
        } onCancel: {
            chunkSession.invalidate()
            Task {
                await coordinator.cancelAll()
            }
        }

        try writer.close()
        let attrs = try fm.attributesOfItem(atPath: partURL.path)
        let actualSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard actualSize == file.size else {
            throw NSError(
                domain: "VoicePill.WhisperEngine",
                code: -28,
                userInfo: [NSLocalizedDescriptionKey: "Файл \(file.relativePath) скачан не полностью: \(actualSize) из \(file.size)"]
            )
        }

        try Task.checkCancellation()
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: partURL)
        } else {
            try fm.moveItem(at: partURL, to: dest)
        }
        succeeded = true
    }
}

private final class WhisperDownloadProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let totalBytes: Int64
    private let onProgress: @Sendable (ModelLoadState) -> Void

    private var completedBytes: Int64 = 0
    private var inFlightBytes: [Int: Int64] = [:]
    private var maxReportedBytes: Int64 = 0
    private var wireBytesSinceLastReport: Int64 = 0
    private var wireBytesSinceLastWatchdog: Int64 = 0
    private var lastSpeedSampleTime: TimeInterval
    private var lastWatchdogSampleTime: TimeInterval
    private var lastReportTime: TimeInterval = 0
    private var smoothedBytesPerSecond: Double?

    init(totalBytes: Int64, onProgress: @escaping @Sendable (ModelLoadState) -> Void) {
        self.totalBytes = totalBytes
        self.onProgress = onProgress
        let now = ProcessInfo.processInfo.systemUptime
        self.lastSpeedSampleTime = now
        self.lastWatchdogSampleTime = now
    }

    func setInitialCompletedBytes(_ bytes: Int64) {
        lock.lock()
        completedBytes = min(totalBytes, max(0, bytes))
        maxReportedBytes = completedBytes
        let snapshot = makeSnapshotLocked()
        lock.unlock()
        onProgress(snapshot)
    }

    func addCompletedBytes(_ bytes: Int64) {
        guard bytes > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot: ModelLoadState?

        lock.lock()
        completedBytes = min(totalBytes, completedBytes + bytes)
        wireBytesSinceLastReport += bytes
        wireBytesSinceLastWatchdog += bytes
        let currentTotal = min(totalBytes, completedBytes + inFlightBytes.values.reduce(0, +))
        if currentTotal > maxReportedBytes {
            maxReportedBytes = currentTotal
        }
        updateSpeedLocked(now: now)
        if lastReportTime == 0 || (now - lastReportTime) >= 0.35 || maxReportedBytes >= totalBytes {
            lastReportTime = now
            snapshot = makeSnapshotLocked()
        }
        lock.unlock()

        if let snapshot {
            onProgress(snapshot)
        }
    }

    func recordChunkDelta(chunkIndex: Int, delta: Int64) {
        guard delta > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot: ModelLoadState?

        lock.lock()
        inFlightBytes[chunkIndex, default: 0] += delta
        wireBytesSinceLastReport += delta
        wireBytesSinceLastWatchdog += delta
        let currentTotal = min(totalBytes, completedBytes + inFlightBytes.values.reduce(0, +))
        if currentTotal > maxReportedBytes {
            maxReportedBytes = currentTotal
        }
        updateSpeedLocked(now: now)
        if lastReportTime == 0 || (now - lastReportTime) >= 0.35 {
            lastReportTime = now
            snapshot = makeSnapshotLocked()
        }
        lock.unlock()

        if let snapshot {
            onProgress(snapshot)
        }
    }

    func completeChunk(chunkIndex: Int, bytes: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot: ModelLoadState?

        lock.lock()
        inFlightBytes.removeValue(forKey: chunkIndex)
        completedBytes = min(totalBytes, completedBytes + bytes)
        let currentTotal = min(totalBytes, completedBytes + inFlightBytes.values.reduce(0, +))
        if currentTotal > maxReportedBytes {
            maxReportedBytes = currentTotal
        }
        if lastReportTime == 0 || (now - lastReportTime) >= 0.35 || maxReportedBytes >= totalBytes {
            lastReportTime = now
            snapshot = makeSnapshotLocked()
        }
        lock.unlock()

        if let snapshot {
            onProgress(snapshot)
        }
    }

    func resetInFlightChunk(chunkIndex: Int) {
        lock.lock()
        inFlightBytes.removeValue(forKey: chunkIndex)
        lock.unlock()
    }

    func sampleRecentSpeed(now: TimeInterval) -> Double {
        lock.lock()
        let elapsed = max(now - lastWatchdogSampleTime, 0.1)
        let bytes = wireBytesSinceLastWatchdog
        wireBytesSinceLastWatchdog = 0
        lastWatchdogSampleTime = now
        lock.unlock()
        return Double(bytes) / elapsed
    }

    private func updateSpeedLocked(now: TimeInterval) {
        let elapsed = now - lastSpeedSampleTime
        guard elapsed >= 0.35 else { return }
        let instantSpeed = Double(wireBytesSinceLastReport) / elapsed
        let alpha = 0.3
        if let prev = smoothedBytesPerSecond {
            smoothedBytesPerSecond = alpha * instantSpeed + (1.0 - alpha) * prev
        } else {
            smoothedBytesPerSecond = instantSpeed
        }
        lastSpeedSampleTime = now
        wireBytesSinceLastReport = 0
    }

    private func makeSnapshotLocked() -> ModelLoadState {
        let fraction = totalBytes > 0
            ? min(1.0, max(0.0, Double(maxReportedBytes) / Double(totalBytes)))
            : 0.0
        var detail = "Скачивание Whisper..."
        if let speed = smoothedBytesPerSecond, speed.isFinite, speed > 0 {
            if speed >= 1_000_000 {
                detail = String(format: "Скачивание Whisper · %.1f МБ/с", speed / 1_000_000.0)
            } else if speed >= 1_000 {
                detail = "Скачивание Whisper · \(Int((speed / 1_000.0).rounded())) КБ/с"
            }
        }
        return .downloading(progress: fraction, detail: detail)
    }
}
