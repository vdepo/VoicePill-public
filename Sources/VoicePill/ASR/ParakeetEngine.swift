import FluidAudio
import Foundation

enum ModelLoadState: Equatable {
    case notLoaded
    case checking
    case downloading(progress: Double, detail: String)
    case loading(detail: String)
    case ready
    case failed(String)

    var statusText: String {
        switch self {
        case .notLoaded:
            return "Модель не загружена"
        case .checking:
            return "Проверка модели…"
        case .downloading(let progress, let detail):
            let pct = Int((progress * 100).rounded())
            return detail.isEmpty ? "Загрузка модели: \(pct)%" : "\(detail) (\(pct)%)"
        case .loading(let detail):
            return detail.isEmpty ? "Компиляция CoreML…" : detail
        case .ready:
            return "Модель готова"
        case .failed(let message):
            return "Ошибка: \(message)"
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .loading:
            return true
        default:
            return false
        }
    }
}

enum ParakeetEngineError: LocalizedError {
    case modelNotLoaded
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded:
            return "Модель Parakeet v3 ещё не загружена."
        case .emptyAudio:
            return "Аудио слишком короткое."
        }
    }
}

actor ParakeetEngine {
    private var asrManager: AsrManager?
    private var isLoaded = false
    private var loadTask: Task<AsrManager, Error>?
    private let vocabularyBooster = VocabularyBooster()

    nonisolated var cacheDirectory: URL {
        AsrModels.defaultCacheDirectory(for: .v3)
    }

    nonisolated func isCachedLocally() -> Bool {
        AsrModels.modelsExist(at: cacheDirectory, version: .v3)
    }

    func prepareModel(
        onProgress: @escaping @Sendable (ModelLoadState) -> Void
    ) async throws {
        if isLoaded, asrManager != nil {
            onProgress(.ready)
            return
        }

        if let existingTask = loadTask {
            let manager = try await existingTask.value
            try Task.checkCancellation()
            self.asrManager = manager
            self.isLoaded = true
            onProgress(.ready)
            return
        }

        try Task.checkCancellation()
        let cacheDir = cacheDirectory
        let alreadyCached = isCachedLocally()
        onProgress(alreadyCached ? .loading(detail: "Загрузка Parakeet v3 из кэша…") : .checking)

        let task = Task<AsrManager, Error> {
            try Task.checkCancellation()
            let models = try await AsrModels.downloadAndLoad(
                to: cacheDir,
                version: .v3,
                progressHandler: { progress in
                    guard !Task.isCancelled else { return }
                    switch progress.phase {
                    case .listing:
                        onProgress(.checking)
                    case .downloading(let completed, let total):
                        let detail = total > 0 ? "Скачивание (\(completed)/\(total))" : "Скачивание модели"
                        onProgress(.downloading(progress: progress.fractionCompleted, detail: detail))
                    case .compiling(let modelName):
                        onProgress(.loading(detail: "Компиляция \(modelName)…"))
                    }
                }
            )
            try Task.checkCancellation()
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            try Task.checkCancellation()
            return manager
        }

        loadTask = task
        do {
            let manager = try await task.value
            try Task.checkCancellation()
            self.asrManager = manager
            self.isLoaded = true
            self.loadTask = nil
            onProgress(.ready)
        } catch {
            self.loadTask = nil
            throw error
        }
    }

    func prepareVocabularyBooster(
        forceRetry: Bool = false,
        onState: @escaping @Sendable (VocabBoostLoadState) -> Void
    ) async {
        _ = try? await vocabularyBooster.prepareIfNeeded(forceRetry: forceRetry, onState: onState)
    }

    /// Transcribes raw audio (with optional CTC vocabulary boosting) without final TextFormatter post-processing.
    /// Used for background chunks and final tail decoding in long dictations before stitching.
    func transcribeRaw(
        samples: [Float],
        smartDictionaryEntries: [SmartDictionaryEntry] = [],
        profile: AppContextProfile = .general,
        vocabularyBoostingEnabled: Bool = false,
        onVocabBoostState: (@Sendable (VocabBoostLoadState) -> Void)? = nil
    ) async throws -> String {
        guard let manager = asrManager, isLoaded else {
            throw ParakeetEngineError.modelNotLoaded
        }
        // Require at least ~0.2s of audio at 16 kHz
        guard samples.count >= 3_200 else {
            throw ParakeetEngineError.emptyAudio
        }

        var decoderState = TdtDecoderState.make()
        let result = try await manager.transcribe(samples, decoderState: &decoderState)

        var rawText = result.text
        if vocabularyBoostingEnabled, let timings = result.tokenTimings, !timings.isEmpty {
            let candidates = SmartDictionary.extractBoostCandidates(
                from: smartDictionaryEntries,
                profile: profile,
                includeGlobalBuiltIn: true
            )
            if !candidates.isEmpty {
                rawText = await vocabularyBooster.rescoreIfApplicable(
                    text: rawText,
                    tokenTimings: timings,
                    audioSamples: samples,
                    candidates: candidates,
                    onState: onVocabBoostState
                )
            }
        }

        return rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func transcribe(
        samples: [Float],
        style: TextStyle,
        customEnglishDictionary: String = "",
        smartDictionaryEntries: [SmartDictionaryEntry] = [],
        removeFillerWords: Bool = true,
        customFillerWords: String = "",
        fixRussianPunctuation: Bool = false,
        profile: AppContextProfile = .general,
        vocabularyBoostingEnabled: Bool = false,
        onVocabBoostState: (@Sendable (VocabBoostLoadState) -> Void)? = nil
    ) async throws -> String {
        let rawText = try await transcribeRaw(
            samples: samples,
            smartDictionaryEntries: smartDictionaryEntries,
            profile: profile,
            vocabularyBoostingEnabled: vocabularyBoostingEnabled,
            onVocabBoostState: onVocabBoostState
        )

        return Self.postProcess(
            rawText,
            style: style,
            customEnglishDictionary: customEnglishDictionary,
            smartDictionaryEntries: smartDictionaryEntries,
            removeFillerWords: removeFillerWords,
            customFillerWords: customFillerWords,
            fixRussianPunctuation: fixRussianPunctuation,
            profile: profile
        )
    }

    func transcribeLive(samples: [Float]) async throws -> String {
        guard let manager = asrManager, isLoaded else {
            return ""
        }
        guard samples.count >= 3_200 else {
            return ""
        }

        var decoderState = TdtDecoderState.make()
        let result = try await manager.transcribe(samples, decoderState: &decoderState)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func postProcess(
        _ raw: String,
        style: TextStyle,
        customEnglishDictionary: String = "",
        smartDictionaryEntries: [SmartDictionaryEntry] = [],
        removeFillerWords: Bool = true,
        customFillerWords: String = "",
        fixRussianPunctuation: Bool = false,
        profile: AppContextProfile = .general
    ) -> String {
        TextFormatter.format(
            raw,
            style: style,
            customEnglishDictionary: customEnglishDictionary,
            smartDictionaryEntries: smartDictionaryEntries,
            removeFillerWords: removeFillerWords,
            customFillerWords: customFillerWords,
            fixRussianPunctuation: fixRussianPunctuation,
            profile: profile
        )
    }
}
