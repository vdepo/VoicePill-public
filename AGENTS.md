# VoicePill — правила проекта (жёсткие триггеры; рецепты и детали — скилл `voicepill`)

- **Старт:** `PROJECT_CONTEXT.md` (карта кода), не сканировать базу. Для любых правок кода/UI/ASR/аудио/релиза — сначала прочитать `.agents/skills/voicepill/SKILL.md`.
- **SwiftUI:** `0` `@State` (нет `SwiftUIMacros` в macOS 27 CLT → ломает `swift build`) и `0` `.task`/`.task(id:)` (SIGSEGV в `NSHostingView.layout()` на macOS 26/27). Вместо — `ObservableObject`/`@ObservedObject`, `.onAppear`/`.onChange`, `TimelineView` с автопаузой.
- **Liquid Glass API** — только под `if #available(macOS 26.0, *)` с fallback.
- **Аудио/AX:** новый `AVAudioEngine` на запись, `installTap(format: nil)`; без лишнего `kAudioOutputUnitProperty_CurrentDevice`; никаких `as! AXUIElement/AXValue` без `CFGetTypeID`. `MenuBarExtra` галочки — `Toggle`.
- **Оверлей:** высокочастотное — в `OverlayMeterModel`, не в `AppState`. Новая логика — в отдельные файлы, в `AppState.swift` только хуки.
- **ASR:** только `WhisperKit` (`openai_whisper-large-v3-v20240930_turbo_632MB`), `language: "ru"`, `detectLanguage: false` — инварианты `WhisperEngine` не менять (полный список в скилле). `Parakeet` и live-транскрипцию не трогать без прямого запроса.
- **Тесты:** `./scripts/quiet.sh ./scripts/run_tests.sh [Filter]` (Swift Testing из CLT, без XCTest; проверяет `0` `@State`/`.task`).
- **Сборка (1 раз в конце подэтапа, `NotificationTimeoutSeconds: 180`):**
  `(pkill -x VoicePill || true) && ./scripts/quiet.sh ./scripts/build_app.sh && ditto ./build/VoicePill.app /Applications/VoicePill.app && codesign --verify --deep --strict /Applications/VoicePill.app && open /Applications/VoicePill.app`
- **Git:** перед правками `git status --short` → при грязном дереве checkpoint-коммит; после успешной сборки commit + push в `origin/main`.
- **Экономия токенов:** длинные команды — через `scripts/quiet.sh` (полный лог в `.cache/last_run.log`, читать grep-ом); большие файлы — сначала `VOICEPILL_MAP.md` / `scripts/symbols.sh <file> [фильтр]` → **1** точечный `read_file` по диапазону (не листать кусками); крэши — `scripts/crash.sh`, не читать `.ips` целиком; при `~100k` ctx — `/handoff` до `ship`/пуша и без `enter_plan_mode` на разогретом `Orchestrator`-чате.
