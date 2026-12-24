import Foundation

/// Lightweight observable for the overlay: dictation phase plus the few
/// display preferences the pill needs. Keeps PillOverlayView from observing
/// the whole AppState (and re-rendering on every unrelated settings change).
@MainActor
final class PhaseModel: ObservableObject {
    @Published var phase: DictationPhase = .idle
    @Published var showLiveTranscript: Bool = false
    @Published var animateLiveText: Bool = true
    @Published var overlayPosition: OverlayPosition = .bottom
}
