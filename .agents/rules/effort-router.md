# VoicePill — локальный роутер экономии

- **0 tok:** `./check.sh [--test]`, `./scripts/quiet.sh ./scripts/run_tests.sh [Filter]`, `./scripts/quiet.sh ./scripts/build_app.sh`, `./scripts/symbols.sh <file> [фильтр]`, `./scripts/crash.sh`.
- **Карта:** `AppState.swift`, `AudioRecorder.swift`, `WhisperEngine.swift` — по `VOICEPILL_MAP.md` (`update_maps.sh`), строго блоками.
- **Хрупкие зоны (не на `Low`):** `AppState.swift`, `WhisperEngine.swift`, `AudioRecorder.swift`, `HotkeyManager.swift`, `PasteService.swift`, `UI/`, `Package.swift`, `scripts/build_app.sh` (инварианты — см. `AGENTS.md`).
