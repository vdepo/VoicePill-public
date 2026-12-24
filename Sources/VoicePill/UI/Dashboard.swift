import SwiftUI

extension AppState {
    var inputSummary: String {
        dictation.inputSummary(selectedDeviceUID: settings.selectedDeviceUID)
    }
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published private(set) var testing = false
    @Published private(set) var message: String?

    func toggle(_ app: AppState) {
        if testing {
            guard app.isQuickTestRecording else { return }
            app.stopQuickTestAndTranscribe { [weak self, weak app] result in
                guard let self, self.testing else { return }
                self.testing = false
                app?.onQuickTestCancelled = nil
                switch result {
                case .success(let value):
                    self.message = value.text.isEmpty ? "Попробуй сказать чуть дольше." : "Готово. Распознано слов: \(DictationHistoryStore.wordCount(in: value.text))"
                case .failure: self.message = "Не удалось распознать речь."
                }
            }
        } else {
            message = nil
            guard app.phase == .idle, app.startQuickTestRecording() else { return }
            testing = true
            app.onQuickTestCancelled = { [weak self] in self?.testing = false }
        }
    }

    func close(_ app: AppState) {
        message = nil
        guard testing else { return }
        testing = false
        app.onQuickTestCancelled = nil
        if app.isQuickTestRecording || app.quickTestInProgress { app.cancelDictation() }
    }
}

struct Dashboard: View {
    let app: AppState
    @ObservedObject var dictation: DictationCoordinator
    @ObservedObject var modelStore: ModelStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var model: DashboardModel
    @ObservedObject var history: DictationHistoryStore

    var body: some View {
        Section {
            if !permissions.microphoneGranted {
                Label("Нужен доступ к микрофону", systemImage: "mic.slash")
                Button("Разрешить запись…") {
                    if permissions.microphoneStatus == .notDetermined { permissions.requestMicrophone() }
                    else { permissions.openMicrophoneSettings() }
                }
            } else if !permissions.accessibilityGranted {
                Label("Для вставки нужен универсальный доступ", systemImage: "lock")
                Button("Настроить доступ…") { permissions.requestAccessibility() }
            } else {
                Label(
                    dictation.menuBarStatusText(modelState: modelStore.modelState),
                    systemImage: dictation.menuBarIconName(modelState: modelStore.modelState)
                )
                    .font(.headline)
            }
            LabeledContent("Микрофон", value: dictation.inputSummary(selectedDeviceUID: settings.selectedDeviceUID))
            LabeledContent("Диктовка", value: settings.hotkeyPreset.title).accessibilityValue(settings.hotkeyPreset.spoken)
            HStack {
                Button(model.testing ? "Остановить и проверить" : "Проверить запись") { model.toggle(app) }
                    .disabled(!permissions.microphoneGranted || dictation.isKeyboardCleanActive ||
                        (model.testing ? !dictation.isQuickTestRecording : dictation.phase != .idle || !modelStore.modelState.isReady))
                if model.testing { Button("Отмена") { model.close(app) } }
            }
            Text(model.message ?? "Пробная фраза не вставляется и не попадает в историю или повтор.")
                .font(.caption).foregroundStyle(.secondary)
            let today = history.todaySummary()
            if today.microphoneDictationsCount > 0 {
                LabeledContent("Сегодня в истории", value: "Диктовок: \(today.microphoneDictationsCount) · слов: \(today.microphoneWordsCount)")
            }
        }
    }
}
