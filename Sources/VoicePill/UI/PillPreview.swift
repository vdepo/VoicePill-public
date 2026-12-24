import SwiftUI

@MainActor final class PillPreviewModel: ObservableObject {
    enum Step: String, CaseIterable {
        case recording = "Запись", processing = "Обработка", success = "Успех", warning = "Предупреждение"
        var phase: DictationPhase {
            switch self {
            case .recording, .warning: return .recording
            case .processing: return .transcribing
            case .success: return .idle
            }
        }
    }
    let meter = OverlayMeterModel()
    @Published var step: Step = .recording
    @Published private(set) var showing = false
    private var animation: Task<Void, Never>?
    func display(_ value: Step) {
        animation?.cancel()
        animation = nil
        step = value
        showing = true
        for level: Float in [0.2,0.4,0.8,0.7,0.5,0.9,0.3,0.6,0.5] { meter.push(level) }
        meter.liveText = "Проверка синтетического примера"
    }
    func play(reduceMotion: Bool = false) {
        display(.recording)
        guard !reduceMotion else { return }
        animation = Task { [weak self] in
            for value in [Step.processing, .success] {
                do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                self?.step = value
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.stop()
        }
    }
    func stop() {
        animation?.cancel()
        animation = nil
        showing = false
        meter.reset()
    }
    deinit { animation?.cancel() }
}

struct PillPreferencesView: View {
    @ObservedObject var app: AppState
    @ObservedObject var preview: PillPreviewModel
    let visible: Bool
    @Environment(\.controlActiveState) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scenarioPicker: some View {
        Picker("Сценарий", selection: Binding(get: { preview.step }, set: preview.display)) {
            ForEach(PillPreviewModel.Step.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    var body: some View {
        Picker("Уведомления", selection: $app.overlayPreferences.mode) {
            Text("Все").tag(OverlayPreferences.Mode.all)
            Text("Только важные").tag(OverlayPreferences.Mode.important)
            Text("Выключены").tag(OverlayPreferences.Mode.off)
        }
        if app.overlayPreferences.mode != .off {
            DisclosureGroup("Параметры уведомлений") {
                Picker("Длительность", selection: $app.overlayPreferences.duration) {
                    Text("Короткая").tag(OverlayPreferences.Duration.short)
                    Text("Стандартная").tag(OverlayPreferences.Duration.standard)
                    Text("Дольше").tag(OverlayPreferences.Duration.extended)
                }
                Toggle("Показывать отмену", isOn: $app.overlayPreferences.cancellation)
                    .disabled(app.overlayPreferences.mode != .all)
                Button("Сбросить параметры уведомлений") { app.overlayPreferences = .init() }
            }
        }
        VStack(spacing: 6) {
            LabeledContent("Предпросмотр") {
                if preview.showing {
                    Button("Скрыть") { preview.stop() }
                } else {
                    Button(reduceMotion ? "Показать" : "Проверить") { preview.play(reduceMotion: reduceMotion) }
                }
            }
            if preview.showing && visible {
                ViewThatFits(in: .horizontal) {
                    scenarioPicker.labelsHidden().pickerStyle(.segmented).fixedSize()
                    scenarioPicker.pickerStyle(.menu)
                }
                GeometryReader { bounds in
                    PillSurface(meter: preview.meter, notifications: preview.meter.notifications,
                                phase: preview.step.phase, position: app.overlayPosition,
                                winter: app.winterThemeEnabled, live: app.showLiveTranscript,
                                animateText: app.animateLiveText, preferences: app.overlayPreferences,
                                appearance: app.pillAppearance,
                                demonstration: preview.step == .warning ? .overload : preview.step == .success ? .sent : nil,
                                expandedWidth: PillPresentation.previewWidth(available: bounds.size.width))
                }
                .frame(height: 126)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.indigo.opacity(0.65), .teal.opacity(0.45), .orange.opacity(0.48)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                Text("Пример оформления. Микрофон не используется.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { preview.stop() }
        .onChange(of: reduceMotion) { _, value in
            if value && preview.showing { preview.display(preview.step) }
        }
        .onChange(of: visible) { _, value in if !value { preview.stop() } }
        .onChange(of: active) { _, value in if value == .inactive { preview.stop() } }
    }
}
