import Foundation

enum DictationPhase: Equatable {
    case idle
    case recording
    case transcribing
    case inserting
}

final class AtomicPhaseMirror: @unchecked Sendable {
    private let lock = NSLock()
    private var _isRecording = false
    private var _canCancel = false

    func update(_ phase: DictationPhase) {
        lock.lock()
        _isRecording = (phase == .recording)
        _canCancel = (phase != .idle)
        lock.unlock()
    }

    var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRecording
    }

    var canCancel: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _canCancel
    }
}

@MainActor
final class DictationCoordinator: ObservableObject {
    let phaseMirror = AtomicPhaseMirror()
    var onPhaseChanged: ((DictationPhase) -> Void)?

    @Published var phase: DictationPhase = .idle {
        didSet {
            phaseMirror.update(phase)
            onPhaseChanged?(phase)
        }
    }

    @Published var isQuickTestRecording: Bool = false
    @Published var isKeyboardCleanActive: Bool = false
    @Published var inputDevices: [AudioInputDevice] = []
    @Published var defaultInputName: String?

    func menuBarStatusText(modelState: ModelLoadState) -> String {
        if isKeyboardCleanActive {
            return "Чистка клавиатуры"
        }
        switch phase {
        case .recording:
            return "Идёт запись…"
        case .transcribing:
            return "Распознавание…"
        case .inserting:
            return "Вставка…"
        case .idle:
            return modelState.statusText
        }
    }

    func menuBarIconName(modelState: ModelLoadState) -> String {
        if isKeyboardCleanActive {
            return "keyboard.badge.ellipsis"
        }
        switch phase {
        case .recording:
            return "waveform.circle.fill"
        case .transcribing:
            return "ellipsis.circle.fill"
        case .inserting:
            return "checkmark.circle.fill"
        case .idle:
            return modelState.isReady ? "mic.fill" : "mic"
        }
    }

    func inputSummary(selectedDeviceUID: String) -> String {
        if selectedDeviceUID.isEmpty {
            return defaultInputName ?? (inputDevices.isEmpty ? "Нет доступных устройств" : "Системный")
        }
        return inputDevices.first { $0.uid == selectedDeviceUID }?.name
            ?? "Недоступен · " + (defaultInputName ?? "системный вход")
    }
}
