import SwiftUI

extension OverlayEvent {
    var presentation: (label: String, symbol: String) {
        switch self {
        case .sent: return ("Отправлено", "paperplane")
        case .repeated: return ("Повтор отправлен", "arrow.uturn.backward")
        case .copied: return ("Скопировано в буфер", "doc.on.doc")
        case .partial: return ("Отправлено частично", "exclamationmark.circle")
        case .changed: return ("Поле изменилось", "rectangle.on.rectangle")
        case .interrupted: return ("Ввод прерван", "exclamationmark.triangle")
        case .protected: return ("Защищённое поле", "lock.fill")
        case .unavailable: return ("Поле недоступно", "text.cursor")
        case .accessRequired: return ("Нужен универсальный доступ", "lock")
        case .editorUnavailable: return ("Проверь поле и повтори", "text.cursor")
        case .noSpeech: return ("Речь не обнаружена", "waveform.slash")
        case .cancelled: return ("Отменено", "xmark")
        case .error: return ("Ошибка распознавания", "exclamationmark.triangle")
        case .quiet: return ("Очень тихо", "mic")
        case .overload: return ("Перегрузка", "waveform")
        case .noSignal: return ("Нет сигнала", "mic.slash")
        case .deviceChanged: return ("Микрофон изменён", "mic.fill")
        case .privacy: return ("Приватный режим", "lock")
        }
    }
}

struct OverlayNotificationView: View {
    let event: OverlayEvent
    @Environment(\.colorSchemeContrast) private var contrast
    private var tint: Color {
        if contrast == .increased { return .primary }
        switch event {
        case .sent, .repeated, .copied: return .green
        case .error, .protected, .noSignal: return .red
        default: return event.priority >= 2 ? .orange : .primary
        }
    }
    var body: some View {
        let icon = Image(systemName: event.presentation.symbol).foregroundStyle(tint)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                icon
                Text(event.presentation.label).foregroundStyle(.primary).lineLimit(1)
            }.fixedSize()
            icon
        }
        .font(.callout.weight(contrast == .increased ? .semibold : .medium))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(event.presentation.label)
        .transition(.opacity)
    }
}
