import FluidAudio
import Foundation

enum VocabBoostLoadState: Equatable, Sendable {
    case disabled
    case idle
    case loading(String)
    case ready
    case failed(String)

    var statusText: String {
        switch self {
        case .disabled: return "Выкл"
        case .idle: return "Загрузится при диктовке"
        case .loading(let detail): return detail
        case .ready: return "CTC 110M готов"
        case .failed(let msg): return "Ошибка: \(msg)"
        }
    }
}

/// Optional FluidAudio `parakeet-ctc-110m` acoustic vocabulary booster for English/Latin terms.
/// Lazy-loaded on demand; caches `CtcModels` and tokenized `VocabularyBoostingSession`.
actor VocabularyBooster {
    private enum BoostError: Error {
        case retryCooldown
    }

    private var ctcModels: CtcModels?
    private var loadTask: Task<CtcModels, Error>?
    private var lastFailureDate: Date?
    private let failureCooldownSeconds: TimeInterval = 60
    private var cachedKey: [VocabularyBoostCandidate] = []
    private var cachedSession: VocabularyBoostingSession?

    nonisolated var cacheDirectory: URL {
        CtcModels.defaultCacheDirectory(for: .ctc110m)
    }

    func prepareIfNeeded(
        forceRetry: Bool = false,
        onState: (@Sendable (VocabBoostLoadState) -> Void)? = nil
    ) async throws -> CtcModels {
        if let existing = ctcModels {
            onState?(.ready)
            return existing
        }
        if forceRetry {
            lastFailureDate = nil
        } else if let lastFailureDate, Date().timeIntervalSince(lastFailureDate) < failureCooldownSeconds {
            throw BoostError.retryCooldown
        }
        if let task = loadTask {
            let models = try await task.value
            try Task.checkCancellation()
            self.ctcModels = models
            self.lastFailureDate = nil
            onState?(.ready)
            return models
        }

        try Task.checkCancellation()
        onState?(.loading("Загрузка CTC 110M (~150 МБ)…"))
        let task = Task<CtcModels, Error> {
            try Task.checkCancellation()
            let models = try await CtcModels.downloadAndLoad(variant: .ctc110m)
            try Task.checkCancellation()
            return models
        }
        loadTask = task
        do {
            let models = try await task.value
            try Task.checkCancellation()
            self.ctcModels = models
            self.loadTask = nil
            self.lastFailureDate = nil
            onState?(.ready)
            return models
        } catch is CancellationError {
            self.loadTask = nil
            throw CancellationError()
        } catch {
            self.loadTask = nil
            if Task.isCancelled {
                throw CancellationError()
            }
            self.lastFailureDate = Date()
            onState?(.failed(error.localizedDescription))
            throw error
        }
    }

    func rescoreIfApplicable(
        text: String,
        tokenTimings: [TokenTiming],
        audioSamples: [Float],
        candidates: [VocabularyBoostCandidate],
        onState: (@Sendable (VocabBoostLoadState) -> Void)? = nil
    ) async -> String {
        guard !candidates.isEmpty, !tokenTimings.isEmpty, !audioSamples.isEmpty else {
            return text
        }

        do {
            let models = try await prepareIfNeeded(onState: onState)
            let session: VocabularyBoostingSession
            if let existing = cachedSession, cachedKey == candidates {
                session = existing
            } else {
                let terms = candidates.map { candidate in
                    CustomVocabularyTerm(
                        text: candidate.text,
                        aliases: candidate.aliases.isEmpty ? nil : candidate.aliases
                    )
                }
                let vocab = CustomVocabularyContext(terms: terms)
                // Dictation-tuned thresholds recommended by FluidAudio (#967): avoid false replacements
                let thresholds = VocabularyBoostingSession.Thresholds(cbw: 0, minSimilarity: 0.7)
                let created = try await VocabularyBoostingSession(
                    vocabulary: vocab,
                    ctcModels: models,
                    config: .default,
                    thresholds: thresholds
                )
                cachedKey = candidates
                cachedSession = created
                session = created
            }

            guard session.hasCTCRescoringCandidates(text: text, tokenTimings: tokenTimings) else {
                return text
            }

            if let output = await session.rescore(
                text: text,
                tokenTimings: tokenTimings,
                audioSamples: audioSamples
            ), output.wasModified {
                return output.text
            }
            return text
        } catch {
            // Never fail dictation if optional acoustic boosting encounters an error
            return text
        }
    }
}
