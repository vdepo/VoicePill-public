# VoicePill — история этапов (Changelog)

## 2026-12-07 — Полный баг-аудит и регрессионные фиксы ✅ (90/90 тестов, коммит `af3cf1f`)
- **App & Lifecycle (`App/AppState.swift`)**: вынесен `ensureModelReady(for:)` (устранена гонка `modelLoadTokensByOption` и зависание `modelState`); в `transcribeAudioFile(at:)` фиксируется `targetModel` и профиль `.general`; добавлен `quickTestGeneration` для `quickTestTask`; фиксирован `targetModel` в `startBackgroundChunkMonitorLoop`; исправлен кламп в `didSet` (`startSoundVolume`, `stopSoundVolume`, `glassIntensity`).
- **System (`System/PermissionsManager.swift`, `System/HotkeyManager.swift`)**: добавлен `pollingGeneration` для защиты от утечки поллера; в `HotkeyManager.stop()` добавлен `CFMachPortInvalidate(tap)`, защита отложенного фоллбэка через `self.eventTap === tap` и безопасное приведение `UInt16(exactly:)`. CleanMyKeyboard прошёл аудит без багов.
- **Audio & WhisperKit (`ASR/WhisperEngine.swift`, `ASR/AudioFileTranscriber.swift`, `ASR/AudioPauseChunker.swift`)**: санитизация `NaN`/`±Inf` в `trimSilence`, `loadMono16kSamples` и `hasSpeech`; убран небезопасный каст `AVAudioFrameCount(audioFile.length)`; ошибки чтения пробрасываются как `.unreadableFile`; отмена `WhisperKit(config)` не удаляет маркер валидного кэша.
- **UI (`UI/PillOverlayView.swift`, `UI/DictionaryEditorView.swift`)**: внешнее свечение зимней темы вынесено за `.clipShape`; во вложенный `.sheet` редактора словаря прокинут `.tint(...)` зимней темы.

## 2026-12-03 — Базовые UX-правки
1. **Анимация live-текста (`UI/PillOverlayView.swift`)**: убраны `offset`/`blur`/`scaleEffect`, оставлен `fade` (`0.22s`), `.easeOut` ширины, `.transition(.opacity)`.
2. **Стабилизация live-текста (`ASR/LiveTranscriptStabilizer.swift`, `App/AppState.swift`, `Audio/AudioRecorder.swift`)**: пропуск тишины (`RMS < 0.004`) и дельт `< 4800`, интервал `500ms`, окно `16s` со сшивкой по перекрытию, защита префикса в `OverlayMeterModel`.
3. **Мгновенная вставка по умолчанию (`App/AppState.swift`)**: `smoothPasteEnabled = false`.
4. **Нижняя позиция без live-текста (`UI/PillOverlayView.swift`, `UI/OverlayPanel.swift`)**: `visibleFrame.minY + 14pt`.
5. **Эквалайзер и компактная таблетка (`UI/PillOverlayView.swift`, `Audio/AudioRecorder.swift`)**: `56×26` → `64×28`, `pow(linear, 0.58)`, 60fps 9 полосок.

## Этап 1 — Быстрые UX-улучшения ✅ (2026-12-03, 88/88 тестов)
- `System/SoundService.swift`: тихий синтезированный PCM WAV звук старта/стопа (`soundEffectsEnabled`).
- `System/MediaControlService.swift`: Auto-Duck медиа через CoreAudio `VirtualMainVolume` (`autoDuckMedia`).
- `FillerWordCleaner.parseCustomFillers` + `customFillersText`.
- `TextFormatter.isIDEApp` / `resolveContext` + `autoIDEMode`.
- `System/SettingsBackup.swift`: экспорт/импорт `VoicePillSettingsBackup` JSON v1.

## Этап 2 — Умный словарь и акустика ✅ (2026-12-03, 106/106 тестов)
- `ASR/SmartDictionary.swift` + `UI/DictionaryEditorView.swift`: профили (`Общий`/`Код/IDE`/`Чат`), `Замена` + `Сниппет`, авто-миграция, JSON экспорт/импорт.
- `ASR/VocabularyBooster.swift`: опциональный CTC `parakeet-ctc-110m` (`cbw: 0, minSimilarity: 0.7`, `hasCTCRescoringCandidates`).

## Этап 3 — Длинные диктовки ✅ (2026-12-03, 128/128 тестов)
- `ASR/AudioPauseChunker.swift`: адаптивный VAD по 20 ms RMS (пауза `>= 0.45s` после `15s`, фоллбек `28s`, `stitchTranscripts`).
- `ASR/BackgroundChunkSession.swift`: FIFO-декодирование чанков в фоне, `settledText`, отмена по `Esc`.
- `AudioRecorder.sampleCount()` / `snapshotSamplesRange`, `ParakeetEngine.transcribeRaw(...)`.

## Этап 4 — Английские слова и быстрое обучение ✅ (2026-12-03, 176/176 тестов)
- Расширен `ASR/EnglishDictionary.swift`: `allBuiltInRules` + `globalBoostTerms` (~80 терминов для CTC 110M).
- `ASR/PhoneticEnglishMatcher.swift`: фонетическая нормализация кириллицы, склейка 2–3 слов, падежи, Levenshtein, стоп-лист русских омонимов.
- Глобальный английский словарь во всех приложениях; `lowercasePreservingEnglish` сохраняет регистр латиницы.
- `UI/QuickLearnCorrectionView.swift` + `SmartDictionary.upsertQuickCorrection` (обучение в 1 клик из последней диктовки).

## Этап 5A — Dock + `Cmd+Tab` + закрытие в фон ✅ (2026-12-03, 182 тестов)
- `App/DockVisibilityController.swift`: `showInDock` (default `false`), окно открыто → `.regular`, закрыто → `.accessory` (если `showInDock == false`), `applicationShouldHandleReopen`.
- Live Typing отменён по решению пользователя.

## Этап 5B — Редизайн UI ✅ (2026-12-03, `sdk=27.2, sign=VoicePill`)
- `UI/LiquidGlassTheme.swift`: дизайн-система Liquid Glass (`.glassEffect`, карточки, строки, бейджи, `SettingsNavigationModel`).
- `UI/SettingsView.swift`: окно `720×560`, левый сайдбар (`184pt`, 5 разделов), 0 `@State`.
- `UI/PillOverlayView.swift` + `UI/OverlayPanel.swift`: Dynamic Island капсула (`64×28` / `52×28` / `32pt` live), панель `444×64`.

## Этап 6 — Персональные паразиты и словарь из Telegram (`~/Мой_мозг`) ✅ (2026-12-03, 41/41 Stage 6)
- Проанализировано 159 774 исходящих сообщений (Python, 0 токенов на сырых чатах + `flash_lite`).
- `ASR/FillerWordCleaner.swift`: добавлены `типо`, `типо того`, `ну типо/типа`, `ё-моё/ёмаё/емае` и контекстные `ну там`, `ну это`, `капец`, `в плане` с защитой смысловых фраз.
- `ASR/EnglishDictionary.swift`: +28 персональных терминов/CLI/брендов (`sudo`, `pacman`, `AnyDesk`, `ffmpeg`, `ZeroTier`, `Tailscale`, `yt-dlp`, `grep`, `systemctl`, `rsync`, `PipeWire`, `curl`, `TCP`, `UDP`, `QR`, `Hysteria`, `Happ`, `uYouPlus`, `AirPods Pro`, `MacBook Pro`, `Xiaomi`, `Nike`, `ASICS`, `Sequoia`, `Modrinth`, `Canon PowerShot`, `Boulevard Depo`, `Ghostemane`).

## Этап 7 — Полный баг-аудит и фикс P0 + P1 ✅ (2026-12-03)
- **P0:** убран `MainActor.assumeIsolated` из C-колбэка `CGEventTap` через `AtomicPhaseMirror` (`AppState.swift`); сериализован `AVAudioEngineConfigurationChange` на `queue: .main` с перепроверкой `isRecording` (`AudioRecorder.swift`).
- **P1 Hotkeys/Permissions:** единый `onToggleRecording` → `toggleDictation()` без двойного async-хопа; сброс `isHotkeyHeld` при смене пресета/мода/таймауте/потере модификатора; `DistributedNotificationCenter` (`com.apple.accessibility.api`) + `onAccessibilityRevoked` + fallback `NSEvent` при отключении тапа.
- **P1 Paste/Auto-Duck/Backup:** проверка `kAXEnabledAttribute` и `definitelyNonEditableRoles` до `kAXValueAttribute`; отменяемые `DispatchWorkItem` для `Cmd+V` и отката буфера с сохранением исходного snapshot при быстрой повторной диктовке; перечитывание квантованной громкости и `UserDefaults`-персистентность `DuckSnapshot` для восстановления после краша (`MediaControlService.swift`); опциональный `exportedAt`, header-проверка `schemaVersion` и lossy-декод `SmartDictionaryEntry` (`SettingsBackup.swift`, `SmartDictionary.swift`).
- **P1 ASR/Formatter/UI:** паддинг хвоста `1_600..3_199` до `3_200`; `AudioPauseChunker.containsSpeech` по `>= 3` активным фреймам вместо p90; защита от гонки сплита и анти-зависание `LiveTranscriptStabilizer`; автодетект `AppContextProfile` (`.ide`/`.messenger`/`.general`) для `SmartDictionary`; перенос `extractSnippets` до `FillerWordCleaner`/`PunctuationFixer`; авто-сворачивание `liveAnimatedTail` по таймеру для паузы 60 FPS `TimelineView`; единый `.sheet(item: $appState.activeSettingsSheet)`; async `setActivationPolicy(.accessory)` в `DockVisibilityController.windowWillClose`.

## Этап 8 — Фикс всех 15 P2-багов ✅ (2026-12-03, `sdk=27.2, sign=VoicePill`)
- **UI (1–5):** плавный `0.14s` fade-out оверлея через `isHiding`/`lastActivePhase` и `hide(completion:)` с отложенным `meter.reset()`; подписка `OverlayPanelController` на `didChangeScreenParametersNotification` + инклюзивные границы и ближайший экран в `activeScreen()`; убран `.defaultAction` с `"Готово"` и исправлен `emptyState` при фильтре в `DictionaryEditorView`; в `QuickLearnCorrectionView` валидация через `SmartDictionary.parseTriggers`, красный цвет ошибки и `words.joined(separator: " ")` в `prefill`; кнопка `"Повторить"` при `.failed` CTC и fallback-опция недоступного микрофона в `SettingsView`.
- **System (6, 12):** `localMonitor` возвращает `consumed ? nil : event`, независимый трекинг Right Option в fallback `NSEvent` (`HotkeyManager`); сохранение порядка UTI в `SavedPasteboardItem`, проверка `writeObjects` и сохранение буфера в `.unknown` + `smoothPasteEnabled` (`PasteService`).
- **ASR/Formatter (8–11):** частичное восстановление чанков в `BackgroundChunkSession.finishPendingChunks()`; `0.4s` overlap в `AudioPauseChunker` `hardCapFallback`; 60s cooldown и `Task.checkCancellation()` в `VocabularyBooster`/`ParakeetEngine`; статический кэш `NSRegularExpression` и sentinel-плейсхолдеры против каскадной перезаписи в `EnglishDictionary`/`SmartDictionary`; защита URL/email/сокращений/`\n` в `TextFormatter.capitalizeSentences`, сохранение запятой после сокращений (`т.д.,`, `г.,`, `др.,`), защита `"один/два раз"` и эмодзи в `PunctuationFixer`, `\b` в `protectedBefore` и сохранение `"да, да"` в `FillerWordCleaner`.
- **AppState (7, 13–15):** заморозка `frozenLivePrefix` на время декодирования чанка; токен `modelLoadToken` и `!Task.isCancelled` в `loadModelIfNeeded`; сохранение повреждённых `smartDictionaryEntries` без перезаписи; валидация `applySettingsBackup` (`autoTelegramStyle` → `.informal`, пустые записи, недоступный микрофон, предупреждения в `settingsBackupStatus`); задержка `duckDelayTask` увеличена до `180 ms`; однократная очистка legacy-ключей `UserDefaults`.

## Этап 9 — Полный баг-аудит активной базы ✅ (2026-12-07, `sdk=27.2, sign=VoicePill`)
- Исправлено 14 багов (App, Audio/WhisperKit, System/CleanMyKeyboard, UI): гонки `modelLoadTokensByOption`/`quickTestTask`/`PermissionsManager`, `CFMachPortInvalidate` и безопасный `UInt16(exactly:)` в `HotkeyManager`, санитизация `NaN`/`±Inf` в `WhisperEngine.trimSilence`/`AudioFileTranscriber`/`AudioPauseChunker.hasSpeech`, сохранение маркера кэша при отмене `WhisperKit`, фикс `didSet`-клампа и UI-тени/тинта. Тесты `90/90`, `0` `@State`/`.task`.
