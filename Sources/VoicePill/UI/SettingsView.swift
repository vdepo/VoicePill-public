import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var navigation: SettingsNavigationModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasMissingPermissions: Bool {
        !(permissions.microphoneGranted && permissions.accessibilityGranted)
    }

    private var sidebarSelection: Binding<SettingsSection?> {
        Binding(
            get: { navigation.selectedSection },
            set: { newValue in
                if let newValue {
                    navigation.selectedSection = newValue
                }
            }
        )
    }

    private var unifiedSoundVolume: Binding<Double> {
        Binding(
            get: { appState.startSoundVolume },
            set: { newValue in
                let clamped = min(max(newValue, 0.0), 1.0)
                appState.startSoundVolume = clamped
                appState.stopSoundVolume = clamped
            }
        )
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            ScrollViewReader { proxy in
                detailPane
                    .onChange(of: navigation.destination, initial: true) { _, target in
                        guard let target else { return }
                        DispatchQueue.main.async {
                            guard navigation.destination == target else { return }
                            if navigation.selectedSection == target.section {
                                proxy.scrollTo(target, anchor: .top)
                            }
                            navigation.destination = nil
                        }
                    }
            }
        }
        .navigationTitle(navigation.selectedSection.title)
        .modifier(LiquidGlassToolbarModifier())
        .preferredColorScheme(appState.appTheme.colorScheme)
        .tint(appState.controlTint)
        .overlay {
            if appState.winterThemeEnabled && navigation.isWindowVisible {
                WinterSnowOverlay(paused: !navigation.isWindowVisible)
            }
        }
        .frame(minWidth: 680, idealWidth: 740, minHeight: 480, idealHeight: 540)
        .onAppear {
            permissions.refresh()
            appState.refreshInputDevices()
            if hasMissingPermissions && navigation.isWindowVisible {
                permissions.startMissingPermissionsPolling()
            }
        }
        .onDisappear {
            permissions.stopMissingPermissionsPolling()
            navigation.dashboard.close(appState)
        }
        .onChange(of: navigation.selectedSection) { _, section in
            if section != .general { navigation.dashboard.close(appState) }
        }
        .onChange(of: navigation.isWindowVisible) { _, visible in
            if visible {
                permissions.refresh()
                appState.refreshInputDevices()
                if hasMissingPermissions {
                    permissions.startMissingPermissionsPolling()
                }
            } else {
                navigation.dashboard.close(appState)
                permissions.stopMissingPermissionsPolling()
            }
        }
        .onChange(of: hasMissingPermissions) { _, missing in
            if missing && navigation.isWindowVisible {
                permissions.startMissingPermissionsPolling()
            } else {
                permissions.stopMissingPermissionsPolling()
            }
        }
        .sheet(item: $appState.activeSettingsSheet) { sheet in
            Group {
                switch sheet {
                case .dictionaryEditor:
                    DictionaryEditorView(appState: appState)
                case .quickLearn:
                    QuickLearnCorrectionView(
                        appState: appState,
                        model: appState.quickLearnModel,
                        onClose: { appState.activeSettingsSheet = nil }
                    )
                }
            }
            .preferredColorScheme(appState.appTheme.colorScheme)
            .tint(appState.controlTint)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(SettingsSection.allCases, selection: sidebarSelection) { section in
            HStack {
                Label(section.title, systemImage: section.icon)
                Spacer()
                if alertBadge(for: section) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Требуется внимание")
                }
            }
            .tag(section)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) { SettingsSearch(navigation: navigation) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarModelStatusFooter(modelStore: appState.modelStore, settings: appState.settings)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 230)
    }

    private var modelStatusDotColor: Color {
        if appState.modelState.isReady {
            return .green
        }
        if appState.modelState.isBusy {
            return .blue
        }
        return .orange
    }

    private func alertBadge(for section: SettingsSection) -> Bool {
        switch section {
        case .general: return hasMissingPermissions
        case .modelsAndDictation: return !appState.modelState.isReady
        case .history, .dictionary: return false
        }
    }

    // MARK: - Detail Pane

    @ViewBuilder
    private var detailPane: some View {
        switch navigation.selectedSection {
        case .general:
            generalForm
        case .modelsAndDictation:
            modelsAndDictationForm
        case .history:
            HistorySettingsView(
                appState: appState,
                historyStore: appState.historyStore,
                copyFeedback: navigation.historyCopyFeedback,
                filterModel: navigation.historyFilter
            )
        case .dictionary:
            dictionaryForm
        }
    }

    @ViewBuilder
    private var alertsSections: some View {
        if let error = appState.lastError, !error.isEmpty {
            Section {
                Label {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Ошибка")
            }
        }

        if let notice = appState.audioNotice, !notice.isEmpty {
            Section {
                Label {
                    Text(notice)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "mic.badge.plus")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Микрофон")
            }
        }
    }

    // MARK: - 1. General

    private var generalForm: some View {
        Form {
            Dashboard(
                app: appState,
                dictation: appState.dictation,
                modelStore: appState.modelStore,
                settings: appState.settings,
                permissions: permissions,
                model: navigation.dashboard,
                history: appState.historyStore
            ).id(SettingsTarget.check)
            alertsSections

            Section("Клавиши и режим записи") {
                Picker("Клавиша", selection: Binding(
                    get: { appState.hotkeyPreset },
                    set: { choice in
                        if navigation.shortcutWarning.rejects(choice, repeatKey: appState.repeatKey) { return }
                        appState.hotkeyPreset = choice
                    }
                )) {
                    ForEach(HotkeyPreset.allCases) { preset in
                        Text(preset.title).accessibilityLabel(preset.spoken).tag(preset)
                    }
                }.id(SettingsTarget.hotkey)

                Picker("Повтор диктовки", selection: Binding(
                    get: { appState.repeatKey },
                    set: { choice in
                        if navigation.shortcutWarning.rejects(appState.hotkeyPreset, repeatKey: choice, changingRepeat: true) { return }
                        appState.repeatKey = choice
                    }
                )) {
                    ForEach(RepeatKey.allCases, id: \.self) { Text($0.title).accessibilityLabel($0.spoken).tag($0) }
                }.id(SettingsTarget.repeatKey)
                Toggle("Диагностика микрофона", isOn: $appState.inputHealthEnabled)
                Toggle("Приватная диктовка", isOn: Binding(
                    get: { appState.privateMode },
                    set: { enabled in
                        appState.privateMode = enabled
                        if enabled, appState.phase == .idle { appState.meter.notifications.flash(.privacy) }
                    }
                )).disabled(appState.phase != .idle).id(SettingsTarget.privacy)
                Picker("Режим", selection: $appState.hotkeyMode) {
                    ForEach(HotkeyMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                ShortcutHelp(warning: navigation.shortcutWarning, preset: appState.hotkeyPreset, repeatKey: appState.repeatKey)
                Toggle(isOn: $appState.autoStopOnSilenceEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Автостоп по тишине")
                            .font(.body)
                        Text("Останавливать запись после паузы в режиме переключения")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if appState.autoStopOnSilenceEnabled {
                    LabeledContent("Пауза тишины") {
                        Picker("", selection: $appState.autoStopSilenceSeconds) {
                            Text("3 сек").tag(3.0)
                            Text("5 сек").tag(5.0)
                            Text("8 сек").tag(8.0)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }
                }
            }

            Section("Микрофон и звук") {
                LabeledContent("Устройство ввода") {
                    HStack(spacing: 6) {
                        Picker("", selection: $appState.selectedDeviceUID) {
                            Text("Системный по умолчанию").tag("")
                            if !appState.selectedDeviceUID.isEmpty
                                && !appState.inputDevices.contains(where: { $0.uid == appState.selectedDeviceUID }) {
                                Text("Недоступно (системный по умолчанию)").tag(appState.selectedDeviceUID)
                            }
                            ForEach(appState.inputDevices) { device in
                                Text(device.name).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 240)

                        Button {
                            appState.refreshInputDevices()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Обновить список микрофонов")
                    }
                }.id(SettingsTarget.microphone)

                Toggle(isOn: $appState.soundEffectsEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Звуки старта и стопа")
                            .font(.body)
                        Text("Мягкий щелчок в начале и в конце записи")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if appState.soundEffectsEnabled {
                    LabeledContent("Громкость") {
                        HStack(spacing: 10) {
                            Slider(value: unifiedSoundVolume, in: 0.0...1.0, step: 0.05)
                                .frame(width: 180)
                            Text("\(Int((appState.startSoundVolume * 100).rounded()))%")
                                .font(.body)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }

                Toggle(isOn: $appState.autoDuckMedia) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Приглушать медиа")
                            .font(.body)
                        Text("Временно снижать громкость музыки и видео при диктовке")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Система и окно") {
                Toggle("Запускать при входе в систему", isOn: Binding(
                    get: { appState.launchAtLogin },
                    set: { appState.setLaunchAtLogin($0) }
                )).id(SettingsTarget.launch)

                Toggle(isOn: $appState.showInDock) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Показывать в Dock постоянно")
                            .font(.body)
                        Text("Иначе иконка в Dock и ⌘ Tab видна только при открытом окне")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent("Резервная копия") {
                    HStack(spacing: 8) {
                        Button("Экспорт…") {
                            appState.exportSettingsWithPanel()
                        }
                        Button("Импорт…") {
                            appState.importSettingsWithPanel()
                        }
                    }
                }.id(SettingsTarget.backup)

                if let status = appState.settingsBackupStatus, !status.isEmpty {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            permissionsSection.id(SettingsTarget.permissions)
        }
        .formStyle(.grouped)
    }

    private var permissionsSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    if !permissions.microphoneGranted {
                        Button("Запросить") {
                            permissions.requestMicrophone()
                        }
                    }
                    Button("Настройки") {
                        permissions.openMicrophoneSettings()
                    }
                }
            } label: {
                permissionLabel(
                    ok: permissions.microphoneGranted,
                    title: "Микрофон",
                    subtitle: permissions.microphoneGranted ? "Доступ разрешён" : "Требуется доступ к микрофону"
                )
            }

            LabeledContent {
                HStack(spacing: 8) {
                    if !permissions.accessibilityGranted {
                        Button("Запросить") {
                            permissions.requestAccessibility()
                        }
                    }
                    Button("Настройки") {
                        permissions.openAccessibilitySettings()
                    }
                }
            } label: {
                permissionLabel(
                    ok: permissions.accessibilityGranted,
                    title: "Универсальный доступ",
                    subtitle: permissions.accessibilityGranted
                        ? "Доступ разрешён"
                        : "Нужен для глобального хоткея и вставки текста"
                )
            }

            if !permissions.accessibilityGranted {
                VStack(alignment: .leading, spacing: 8) {
                    Text("После обновления удалите старую запись VoicePill кнопкой «−» и добавьте снова.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Показать VoicePill.app") {
                            permissions.revealAppInFinder()
                        }
                        Button("Обновить статус") {
                            appState.restartHotkeyManager()
                        }
                    }
                }
            }
        } header: {
            Text(hasMissingPermissions ? "Требуются разрешения macOS" : "Разрешения macOS")
        }
    }

    private func permissionLabel(ok: Bool, title: String, subtitle: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(ok ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 2. Models & Dictation

    private var modelsAndDictationForm: some View {
        Form {
            alertsSections

            Section("Модель распознавания") {
                LabeledContent("Локальная модель") {
                    Picker("", selection: $appState.selectedASRModel) {
                        ForEach(ASRModelOption.allCases) { option in
                            Text(option.shortName).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    .disabled(appState.phase == .recording || appState.phase == .transcribing)
                }.id(SettingsTarget.recognition)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(appState.selectedASRModel.displayName)
                            .font(.headline)
                        Text(appState.selectedASRModel.badgeText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(appState.selectedASRModel.descriptionText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                LabeledContent {
                    Button("Проверить / Загрузить") {
                        appState.loadModelIfNeeded(forceReload: true)
                    }
                    .disabled(appState.modelState.isBusy)
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(modelStatusDotColor)
                            .frame(width: 7, height: 7)
                        Text(appState.modelState.statusText)
                            .font(.body)
                    }
                }

                if case .downloading(let progress, _) = appState.modelState {
                    ProgressView(value: progress)
                } else if case .loading = appState.modelState {
                    ProgressView()
                        .progressViewStyle(.linear)
                }

                LabeledContent {
                    Button("Показать в Finder") {
                        appState.revealModelCacheInFinder()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Кэш моделей")
                            .font(.body)
                        Text(appState.modelCachePath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            SuggestionSettings(app: appState, suggestions: appState.suggestions).id(SettingsTarget.suggestions)
            AppProfilesView(icons: navigation.profileIcons, privateMode: appState.privateMode,
                            visible: navigation.isWindowVisible, rules: $appState.appRules, automaticProfiles: appState.appAwareEnabled, fallbackStyle: appState.textStyle, defaultFillers: appState.removeFillerWords).id(SettingsTarget.profiles)
            Section("Локальная постобработка") {
                Toggle("Голосовые команды с префиксом «команда»", isOn: $appState.commandsEnabled).id(SettingsTarget.commands)
                Toggle("Исправлять оговорки с предпросмотром", isOn: $appState.correctionsEnabled).id(SettingsTarget.corrections)
                Picker(selection: $appState.textStyle) {
                    ForEach(TextStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Стиль текста")
                            .font(.body)
                        Text("Пример: «\(appState.textStyle.examplePreview)»")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }.id(SettingsTarget.formatting)

                Toggle(isOn: $appState.appAwareEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Автопрофиль по приложению")
                            .font(.body)
                        Text("IDE → IT-словарь, мессенджеры → разговорный, почта → формальный")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.fixRussianPunctuation) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Исправлять русскую пунктуацию")
                            .font(.body)
                        Text("Запятые перед союзами и вводными словами")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.removeFillerWords) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Убирать слова-паразиты")
                            .font(.body)
                        Text("Удаляет «ээ», «мм», «типа», «короче», «как бы» и повторы")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.smoothPasteEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Плавная вставка")
                            .font(.body)
                        Text("Появление текста по словам вместо мгновенной вставки")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }.id(SettingsTarget.smooth)
            }

            Section("Плавающая пилюля") {
                LabeledContent("Тема оформления") {
                    Picker("", selection: $appState.appTheme) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }.id(SettingsTarget.appearance)

                LabeledContent("Сезонная тема") {
                    Picker("", selection: $appState.winterThemeEnabled) {
                        Text("Обычная").tag(false)
                        Text("Зимняя").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                Picker("Цвет акцента", selection: $appState.accentTheme) {
                    ForEach(AccentTheme.allCases) { accent in Text(accent.title).tag(accent) }
                }.disabled(appState.winterThemeEnabled).id(SettingsTarget.accent)
                if appState.winterThemeEnabled {
                    Text("В зимней теме используется голубой акцент.").font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Оформление пилюли") {
                    Picker("Оформление пилюли", selection: $appState.pillAppearance) {
                        ForEach(PillAppearance.allCases, id: \.self) { appearance in
                            Text(appearance.title).tag(appearance)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .onChange(of: appState.pillAppearance) { _, _ in
                        guard navigation.isWindowVisible else { return }
                        navigation.pillPreview.play(reduceMotion: reduceMotion)
                    }
                }
                PillPreferencesView(app: appState, preview: navigation.pillPreview, visible: navigation.isWindowVisible).id(SettingsTarget.notices)
                Picker("Положение на экране", selection: $appState.overlayPosition) {
                    ForEach(OverlayPosition.allCases) { position in
                        Text(position.title).tag(position)
                    }
                }.id(SettingsTarget.position)

                Toggle(isOn: $appState.showLiveTranscript) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Живой текст в пилюле")
                            .font(.body)
                        Text("Компактная строка распознаваемой речи во время записи")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }.id(SettingsTarget.live)

                if appState.showLiveTranscript {
                    Toggle(isOn: $appState.animateLiveText) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Плавное появление букв")
                                .font(.body)
                            Text("Постепенно показывать новые символы")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 4. Dictionary

    private var dictionaryForm: some View {
        Form {
            alertsSections

            Section("Словарь замен и сниппетов") {
                LabeledContent("Правил: \(appState.smartDictionaryEntries.count)") {
                    Button("Редактор словаря…", systemImage: "text.book.closed") {
                        appState.activeSettingsSheet = .dictionaryEditor
                    }
                }
                if !appState.lastTranscript.isEmpty && !appState.privateMode && appState.session?.isPrivate != true {
                    Button("Исправить последнюю диктовку…", systemImage: "pencil") {
                        appState.openQuickLearn()
                    }
                }

                LabeledContent("Импорт и экспорт") {
                    HStack(spacing: 8) {
                        Button("Импорт JSON…") {
                            appState.importSmartDictionaryWithPanel()
                        }
                        Button("Экспорт JSON…") {
                            appState.exportSmartDictionaryWithPanel()
                        }
                        .disabled(appState.smartDictionaryEntries.isEmpty)
                    }
                }
            }.id(SettingsTarget.rules)

            Section("Слова-паразиты") {
                Toggle(isOn: $appState.removeFillerWords) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Убирать слова-паразиты")
                            .font(.body)
                        Text("Удаляет «ээ», «мм», «типа», «короче», «как бы» и повторы")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if appState.removeFillerWords {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Свои слова-паразиты (через запятую или с новой строки)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        TextEditor(text: $appState.customFillerWords)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 72, maxHeight: 110)
                    }
                }
            }.id(SettingsTarget.fillers)
        }
        .formStyle(.grouped)
    }
}

private struct SidebarModelStatusFooter: View {
    @ObservedObject var modelStore: ModelStore
    @ObservedObject var settings: SettingsStore

    private var dotColor: Color {
        if modelStore.modelState.isReady {
            return .green
        }
        if modelStore.modelState.isBusy {
            return .blue
        }
        return .orange
    }

    private var shortText: String {
        if modelStore.modelState.isReady {
            return "Модель готова"
        }
        if modelStore.modelState.isBusy {
            return "Загрузка модели…"
        }
        return "Модель не готова"
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: modelStore.modelState.isReady ? "checkmark.circle" :
                    (modelStore.modelState.isBusy ? "arrow.down.circle" : "exclamationmark.circle"))
                .foregroundStyle(dotColor)
                .accessibilityHidden(true)
            Text(shortText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            if settings.winterThemeEnabled {
                Image(systemName: "snowflake")
                    .font(.caption)
                    .foregroundStyle(WinterSnowOverlay.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct LiquidGlassToolbarModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.toolbar {
                ToolbarSpacer(.flexible)
            }
        } else {
            content
        }
    }
}
