# VoicePill — контекст проекта

Локальное macOS-приложение (Apple Silicon, macOS 26/27 Liquid Glass) для голосовой диктовки. Основной ASR — **WhisperKit (`whisper-large-v3-turbo`, 632 MB)**; legacy/опц. — **FluidAudio (`Parakeet TDT 0.6B v3`, 470 MB)**. Постобработка без LLM (`FillerWordCleaner`, `PunctuationFixer`, `SmartDictionary`, `TextFormatter`).

- **Установлено:** `/Applications/VoicePill.app` (`com.voicepill.app`, `sdk=27.3, sign=VoicePill`)
- **Модели:** `~/Library/Application Support/VoicePill/Models/whisper-large-v3-turbo` (legacy: `~/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3`).
- **Стек:** Swift 5 (`swiftLanguageMode(.v5)`), SwiftUI, AppKit, AVFoundation, CoreAudio, Carbon/CGEvent, `AXUIElement`, `WhisperKit >= 0.9.0`, `FluidAudio v0.18.5`.
- **Правила и история версий:** [AGENTS.md](AGENTS.md), [CHANGELOG.md](CHANGELOG.md).

## Карта кода (`Sources/VoicePill/`)
> Перед чтением `.swift > 150` строк смотри номера в [VOICEPILL_MAP.md](VOICEPILL_MAP.md) (обновить: `~/.agents/skills/token-economy/scripts/update_maps.sh`).

- **App:** `VoicePillApp.swift`, `AppState.swift` (фасад), `ModelStore.swift`, `SettingsStore.swift`, `DictationCoordinator.swift`, `DockVisibilityController.swift`, `DictationHistoryStore.swift`, `DictationSession.swift`, `TranscriptionQueue.swift`, `OverlayNotification.swift`.
- **ASR:** `WhisperEngine.swift` (`language: "ru", detectLanguage: false`, маркер `.voicepill-download-complete` + 4 `.mlmodelc`), `ASREngineRouter.swift`, `ParakeetEngine.swift`, `ChunkedDownloader.swift`, `AudioPauseChunker.swift`, `BackgroundChunkSession.swift`, `WhisperDictation.swift` (повтор сбойного фрагмента, окончание записи), `AudioFileTranscriber.swift`, `LiveTranscriptStabilizer.swift`, `FillerWordCleaner.swift`, `PunctuationFixer.swift`, `TextFormatter.swift`, `SmartDictionary.swift`, `EnglishDictionary.swift`.
- **Audio / System:** `AudioRecorder.swift` (16 kHz, AirPods/HFP echo guard), `AudioRingBuffer.swift`, `DictationInputPolicy.swift` (AirPods), `HotkeyManager.swift`, `PasteService.swift`, `PermissionsManager.swift`, `SoundService.swift`, `MediaControlService.swift`, `SettingsBackup.swift`, `KeyboardLockService.swift`, `KeyboardBacklightService.swift`.
- **UI:** `OverlayPanel.swift`, `PillOverlayView.swift`, `LiquidGlassTheme.swift`, `SettingsView.swift`, `DictionaryEditorView.swift`, `HistorySettingsView.swift`, `TranscriptionQueueView.swift` (`0` `@State`, `0` `.task`).

## Тесты и сборка (0 токенов)
- Таргетный тест: `./scripts/quiet.sh ./scripts/run_tests.sh [Suite]` (инварианты `AGENTS.md` + Swift Testing без Xcode).
- Выпуск: `.agents/skills/voicepill/scripts/preflight.sh --ship` (сборка + `vtool` + подпись `sign=VoicePill`).
- Утилиты: `./scripts/quiet.sh`, `./scripts/symbols.sh`, `./scripts/crash.sh`.

## Публикация и Windows
- CI выпускает macOS arm64 ZIP и SHA256SUMS для существующего тега `v*`. Ручной запуск принимает тег.
- Этап 2 — проверить `df -h /` (45–50 ГБ), установить UTM и SDK .NET 8 через Homebrew, поднять Windows 11 ARM. `autounattend.xml`: локальная учётка, OpenSSH Server, доступ со стороны Mac по SCP. Если потребуется клик для ISO или разрешение macOS, остановиться и передать handoff.
- Этап 3 — `windows/VoicePill.Windows.sln`: Core (`net8.0`) и Core.Tests для стейт-машины, скачивания/проверки `ggml-base` и `ggml-large-v3-turbo-q5_0`, постобработки; App (`net8.0-windows` WPF, `EnableWindowsTargeting`) для трея, глобального хоткея, 16 kHz mono NAudio, Whisper.net CPU, pill с `WS_EX_NOACTIVATE`, вставки через буфер/SendInput по VK с восстановлением буфера.
- На этапе 3 добавить `build-windows` на `windows-latest` с `dotnet test` и self-contained `win-x64` ZIP, включить job в `release.needs`, README дополнить Windows-бетой и SmartScreen. Проверить macOS, Mac .NET build/test, передачу ZIP и работу диктовки в UTM.

## Следующий шаг: файлы
- На этапе 2 проверить `df -h /`, затем `./scripts/quiet.sh dotnet --list-sdks` после установки. Конфиг VM вне Git, ZIP приложения на этапе 3 проверить по SHA256 и передать по SCP.
- `.github/workflows/build-release.yml` — `jobs.build-macos`, `jobs.release.needs` и шаг `Download platform ZIPs`. Имя Windows-артефакта и ZIP — `VoicePill-Windows-x64` и `VoicePill-Windows-x64.zip`.
- `README.md` — после «Установка на macOS» добавить Windows на этапе 3. Проверка macOS — `./scripts/quiet.sh ./scripts/run_tests.sh`.
