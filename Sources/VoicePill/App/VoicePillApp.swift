import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct VoicePillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                appState: appDelegate.appState,
                openSettings: { appDelegate.openSettingsWindow() },
                openHistory: { appDelegate.openHistoryWindow() }
            )
        } label: {
            MenuBarLabelView(
                dictation: appDelegate.appState.dictation,
                modelStore: appDelegate.appState.modelStore,
                onDropFiles: { [weak appState = appDelegate.appState] urls in
                    appState?.enqueueFiles(urls)
                }
            )
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("О VoicePill") {
                    appDelegate.openAboutWindow()
                }
            }
        }
    }
}

private struct MenuBarLabelView: View {
    @ObservedObject var dictation: DictationCoordinator
    @ObservedObject var modelStore: ModelStore
    let onDropFiles: ([URL]) -> Void

    var body: some View {
        Image(systemName: dictation.menuBarIconName(modelState: modelStore.modelState))
            .accessibilityLabel("VoicePill, \(dictation.menuBarStatusText(modelState: modelStore.modelState))")
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                let accepted = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
                guard !accepted.isEmpty else { return false }
                for provider in accepted {
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        let url: URL?
                        if let data = item as? Data {
                            url = URL(dataRepresentation: data, relativeTo: nil)
                        } else if let direct = item as? URL {
                            url = direct
                        } else {
                            url = nil
                        }
                        guard let url, url.isFileURL else { return }
                        Task { @MainActor in
                            onDropFiles([url])
                        }
                    }
                }
                return true
            }
    }
}

private struct MenuBarSuggestionsSection: View {
    @ObservedObject var suggestions: CorrectionSuggestions
    let appState: AppState

    var body: some View {
        let visible = Array(suggestions.ready.filter { !appState.hasRule($0.source, bundle: $0.bundle) }.prefix(3))
        if !visible.isEmpty {
            Divider()
            ForEach(visible) { item in
                Button("Запомнить: \(item.source) → \(item.target)", systemImage: "sparkles") {
                    appState.accept(item, local: false)
                }
                Menu("Ещё для «\(item.source)»") {
                    Button("Только в этом приложении") { appState.accept(item, local: true) }
                    Button("Не предлагать") { suggestions.reject(item) }
                }
            }
        }
    }
}

private struct MenuBarContentView: View {
    @ObservedObject var appState: AppState
    let openSettings: () -> Void
    let openHistory: () -> Void

    var body: some View {
        Text(appState.menuBarStatusText)
            .font(.caption)

        Divider()

        if appState.isQuickTestRecording {
            Button("Отменить проверку (Esc)", systemImage: "xmark.circle") { appState.cancelDictation() }
        } else if appState.phase == .idle {
            Button("Начать диктовку (\(appState.hotkeyPreset.title))", systemImage: "mic") {
                appState.startDictation()
            }
            .accessibilityLabel("Начать диктовку, \(appState.hotkeyPreset.spoken)")
            .disabled(appState.isKeyboardCleanActive)
        } else if appState.phase == .recording {
            Button("Остановить и вставить", systemImage: "stop.circle") {
                appState.stopDictationAndTranscribe()
            }
            Button("Отменить (Esc)", systemImage: "xmark.circle") {
                appState.cancelDictation()
            }
        } else if appState.phase == .inserting {
            Button("Прервать ввод (Esc)", systemImage: "xmark.circle") { appState.cancelDictation() }
        } else if appState.phase == .transcribing {
            Button("Отменить распознавание (Esc)", systemImage: "xmark.circle") {
                appState.cancelDictation()
            }
        }

        if let latestID = appState.recent.items.first?.id, !isPrivate {
            Divider()
            recentActions(id: latestID)
                .disabled(!appState.canRepeat)
        }

        MenuBarSuggestionsSection(suggestions: appState.suggestions, appState: appState)

        Divider()
        Menu {
            Toggle(
                "Системный по умолчанию",
                isOn: Binding(
                    get: { appState.selectedDeviceUID.isEmpty },
                    set: { _ in appState.selectedDeviceUID = "" }
                )
            )
            if !appState.selectedDeviceUID.isEmpty
                && !appState.inputDevices.contains(where: { $0.uid == appState.selectedDeviceUID }) {
                Divider()
                Toggle(
                    "Недоступно (системный по умолчанию)",
                    isOn: Binding(get: { true }, set: { _ in })
                )
                .disabled(true)
            }
            if !appState.inputDevices.isEmpty {
                Divider()
                ForEach(appState.inputDevices) { device in
                    Toggle(
                        device.name,
                        isOn: Binding(
                            get: { appState.selectedDeviceUID == device.uid },
                            set: { _ in appState.selectedDeviceUID = device.uid }
                        )
                    )
                }
            }
        } label: {
            Label("Микрофон: \(appState.inputSummary)", systemImage: "mic")
        }
        .disabled(appState.phase != .idle || appState.isKeyboardCleanActive)

        Menu {
            ForEach(TextStyle.allCases) { style in
                Toggle(
                    style.title,
                    isOn: Binding(
                        get: { appState.textStyle == style },
                        set: { _ in appState.textStyle = style }
                    )
                )
            }
        } label: {
            Label("Стиль: \(appState.textStyle.title)", systemImage: "textformat")
        }
        .disabled(appState.phase != .idle || appState.isKeyboardCleanActive)

        Divider()
        Button("История диктовок…", systemImage: "clock.arrow.circlepath", action: openHistory)
        Button("Расшифровать аудио или видео…", systemImage: "waveform") { appState.openAudioFileAndTranscribe() }
        Divider()
        Toggle("Убирать слова-паразиты", isOn: $appState.removeFillerWords)
        Toggle("Плавная вставка", isOn: $appState.smoothPasteEnabled)
        Toggle(
            "Чистка клавиатуры",
            isOn: Binding(
                get: { appState.isKeyboardCleanActive },
                set: { enabled in
                    appState.setKeyboardCleanMode(enabled)
                }
            )
        )

        Divider()

        Button("Настройки…", systemImage: "gearshape") {
            openSettings()
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("Выход", systemImage: "power") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    private var isPrivate: Bool {
        appState.privateMode || appState.session?.isPrivate == true
    }

    @ViewBuilder private func recentActions(id: UUID) -> some View {
        let key = appState.repeatKey
        Button("Скопировать последнюю диктовку", systemImage: "doc.on.doc") {
            let event = appState.recent.copyLatest(
                id: id, whilePrivate: isPrivate, idle: appState.phase == .idle,
                keyboardLocked: appState.isKeyboardCleanActive
            ) { text in
                let item = NSPasteboardItem()
                guard item.setString(text, forType: .string) else { return false }
                let board = NSPasteboard.general
                board.clearContents()
                return board.writeObjects([item])
            }
            if let event {
                appState.meter.notifications.flash(event)
            } else if appState.canRepeat && appState.recent.items.first?.id == id {
                RepeatNotice.show("Не удалось скопировать. Повторите из меню VoicePill.")
            }
        }
        Button {
            DispatchQueue.main.async {
                guard appState.canRepeat, appState.recent.items.first?.id == id else { return }
                appState.beginRepeat()
                appState.repeatItem(0)
            }
        } label: {
            Label(key == .off ? "Повторить диктовку" : "Повторить диктовку (\(key.title))",
                  systemImage: "arrow.uturn.backward")
        }
        .accessibilityLabel(key == .off ? "Повторить диктовку" : "Повторить диктовку, \(key.spoken)")
        Button("Добавить исправление…", systemImage: "pencil") {
            openSettings()
            DispatchQueue.main.async {
                guard appState.canRepeat, appState.recent.items.first?.id == id else { return }
                appState.openQuickLearn()
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppState()
    private let settingsNavigation = SettingsNavigationModel()
    private let dockController = DockVisibilityController()
    private var overlayController: OverlayPanelController?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var aboutWindowCloseObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        dockController.applyInitialPolicy(showInDock: appState.showInDock)
        dockController.onSettingsWindowRenderVisibilityChanged = { [weak self] isVisible in
            self?.settingsNavigation.isWindowVisible = isVisible
        }
        appState.onShowInDockChanged = { [weak self] enabled in
            self?.dockController.setShowInDockPermanently(enabled)
        }
        appState.onAppThemeChanged = { [weak self] theme in
            self?.settingsWindow?.appearance = theme.nsAppearance
            self?.aboutWindow?.appearance = theme.nsAppearance
        }

        let controller = OverlayPanelController(appState: appState, meter: appState.meter)
        overlayController = controller
        appState.attachOverlay(controller)
        appState.startServices()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.restoreClipboardIfNeeded()
        appState.settingsModel.flush()
        appState.historyStore.flush()
        appState.stopKeyboardCleanMode()
        appState.restoreMediaIfNeeded(synchronous: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        appState.enqueueFiles(urls)
    }

    func openHistoryWindow() {
        settingsNavigation.open(.history)
        openSettingsWindow()
    }

    func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.appearance = appState.appTheme.nsAppearance
            dockController.settingsWindowWillOpen(existing)
            return
        }

        let settingsView = SettingsView(
            appState: appState,
            permissions: appState.permissions,
            navigation: settingsNavigation
        )
        let hostingController = NSHostingController(rootView: settingsView)
        let window = NSWindow(contentViewController: hostingController)
        window.appearance = appState.appTheme.nsAppearance
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "VoicePill"
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 680, height: 480)
        window.maxSize = NSSize(width: 1020, height: 880)
        window.setContentSize(NSSize(width: 740, height: 540))
        window.isReleasedWhenClosed = false
        window.center()
        dockController.attachSettingsWindow(window)
        settingsWindow = window

        dockController.settingsWindowWillOpen(window)
    }

    func openAboutWindow() {
        if let existing = aboutWindow {
            existing.appearance = appState.appTheme.nsAppearance
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let aboutView = AboutView(
            modelStore: appState.modelStore,
            settings: appState.settings,
            permissions: appState.permissions
        )
        let hostingController = NSHostingController(rootView: aboutView)
        let window = NSWindow(contentViewController: hostingController)
        window.appearance = appState.appTheme.nsAppearance
        window.styleMask = [.titled, .closable]
        window.title = "О VoicePill"
        window.isReleasedWhenClosed = false
        window.center()
        aboutWindow = window
        if let observer = aboutWindowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        aboutWindowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let observer = self.aboutWindowCloseObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.aboutWindowCloseObserver = nil
                }
                self.aboutWindow = nil
            }
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct AboutView: View {
    @ObservedObject var modelStore: ModelStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionsManager

    private var appVersionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        if let build, !build.isEmpty, build != short {
            return "v\(short) (\(build))"
        }
        return "v\(short)"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)

            VStack(spacing: 4) {
                Text("VoicePill")
                    .font(.headline)
                Text("Версия \(appVersionString)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Локальная голосовая диктовка на Apple Silicon")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Form {
                Section("Модели и файлы") {
                    LabeledContent("Модель", value: modelStore.selectedASRModel.displayName)
                    LabeledContent {
                        Button("Finder") {
                            modelStore.revealModelCacheInFinder()
                        }
                        .controlSize(.small)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Кэш моделей")
                                .font(.body)
                            Text(modelStore.modelCachePath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    LabeledContent("Приложение") {
                        Button("Показать VoicePill.app") {
                            permissions.revealAppInFinder()
                        }
                        .controlSize(.small)
                    }
                }

                Section("Горячие клавиши") {
                    LabeledContent("Диктовка (\(settings.hotkeyMode.title))", value: settings.hotkeyPreset.title)
                    LabeledContent("Отмена", value: "Esc")
                    LabeledContent("Настройки", value: "⌘,")
                }
            }
            .formStyle(.grouped)
        }
        .padding(.top, 18)
        .frame(width: 420, height: 420)
        .preferredColorScheme(settings.appTheme.colorScheme)
    }
}
