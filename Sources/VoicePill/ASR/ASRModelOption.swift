import Foundation

/// Available local ASR models for VoicePill.
enum ASRModelOption: String, CaseIterable, Identifiable, Sendable {
    case whisperLargeV3Turbo = "whisper-large-v3-turbo"
    case parakeetV3 = "parakeet-tdt-0.6b-v3"

    static let defaultModel: ASRModelOption = .whisperLargeV3Turbo

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .whisperLargeV3Turbo:
            return "Whisper Large v3 Turbo"
        case .parakeetV3:
            return "Parakeet TDT 0.6B v3"
        }
    }

    var shortName: String {
        switch self {
        case .whisperLargeV3Turbo:
            return "Whisper v3 Turbo"
        case .parakeetV3:
            return "Parakeet v3"
        }
    }

    var badgeText: String {
        switch self {
        case .whisperLargeV3Turbo:
            return "RU + EN · Лучшая пунктуация"
        case .parakeetV3:
            return "0.6B · Ультрабыстрый"
        }
    }

    var descriptionText: String {
        switch self {
        case .whisperLargeV3Turbo:
            return "Лучше всего распознаёт смешанную русско-английскую речь и естественно расставляет знаки препинания. ~630 МБ (CoreML)."
        case .parakeetV3:
            return "Компактная и максимально быстрая модель Parakeet TDT 0.6B v3. Поддерживает акустический бустинг терминов. ~470 МБ."
        }
    }

    var supportsAcousticVocabBoost: Bool {
        self == .parakeetV3
    }
}
