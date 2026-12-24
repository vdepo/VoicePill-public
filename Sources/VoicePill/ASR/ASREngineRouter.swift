import Foundation

/// Routes ASR preparation and transcription across Whisper and Parakeet engines.
actor ASREngineRouter {
    private let whisper = WhisperEngine()
    private let parakeet = ParakeetEngine()

    private(set) var activeModel: ASRModelOption

    init(initialModel: ASRModelOption) {
        self.activeModel = initialModel
    }

    func setActiveModel(_ model: ASRModelOption) {
        self.activeModel = model
    }

    nonisolated func cacheDirectory(for model: ASRModelOption) -> URL {
        switch model {
        case .whisperLargeV3Turbo:
            return whisper.cacheDirectory
        case .parakeetV3:
            return parakeet.cacheDirectory
        }
    }

    func prepareModel(
        for model: ASRModelOption? = nil,
        onProgress: @escaping @Sendable (ModelLoadState) -> Void
    ) async throws {
        let target = model ?? activeModel
        switch target {
        case .whisperLargeV3Turbo:
            try await whisper.prepareModel(onProgress: onProgress)
        case .parakeetV3:
            try await parakeet.prepareModel(onProgress: onProgress)
        }
    }

    func prepareVocabularyBooster(
        forceRetry: Bool = false,
        onState: @escaping @Sendable (VocabBoostLoadState) -> Void
    ) async {
        await parakeet.prepareVocabularyBooster(forceRetry: forceRetry, onState: onState)
    }

    func transcribeWhisperDictation(_ samples: [Float]) async throws -> String {
        try await whisper.transcribeRaw(samples: samples, dictation: true)
    }

    func transcribeRaw(
        samples: [Float],
        for model: ASRModelOption? = nil,
        smartDictionaryEntries: [SmartDictionaryEntry] = [],
        profile: AppContextProfile = .general,
        vocabularyBoostingEnabled: Bool = false,
        onVocabBoostState: (@Sendable (VocabBoostLoadState) -> Void)? = nil,
        priority: WhisperEngine.InferencePriority = .live,
        beforeDecode: (@Sendable () async throws -> Void)? = nil
    ) async throws -> String {
        let target = model ?? activeModel
        switch target {
        case .whisperLargeV3Turbo:
            return try await whisper.transcribeRaw(samples: samples, priority: priority, beforeDecode: beforeDecode)
        case .parakeetV3:
            return try await parakeet.transcribeRaw(
                samples: samples,
                smartDictionaryEntries: smartDictionaryEntries,
                profile: profile,
                vocabularyBoostingEnabled: vocabularyBoostingEnabled,
                onVocabBoostState: onVocabBoostState
            )
        }
    }

    func transcribeLive(samples: [Float]) async throws -> String {
        switch activeModel {
        case .whisperLargeV3Turbo:
            return try await whisper.transcribeLive(samples: samples)
        case .parakeetV3:
            return try await parakeet.transcribeLive(samples: samples)
        }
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
        let raw = try await transcribeRaw(
            samples: samples,
            smartDictionaryEntries: smartDictionaryEntries,
            profile: profile,
            vocabularyBoostingEnabled: vocabularyBoostingEnabled,
            onVocabBoostState: onVocabBoostState
        )
        return ParakeetEngine.postProcess(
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
