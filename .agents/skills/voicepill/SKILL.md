---
name: voicepill
description: Пайплайн разработки и релиза macOS VoicePill.
---

# VoicePill — локальный пайплайн

## 1. Старт и экономия токенов
1. Прочитай `PROJECT_CONTEXT.md`; запусти `.agents/skills/voicepill/scripts/preflight.sh` (проверит `git status` и инварианты).
2. Крупные `.swift` (`AppState` 1769L, `WhisperEngine`, `AudioRecorder`, `SettingsView`, `LiquidGlassTheme`) читай **строго блоками** по `VOICEPILL_MAP.md` (`update_maps.sh`) или `./scripts/symbols.sh <file> [фильтр]`.
3. Тесты/сборка — через `./scripts/quiet.sh <cmd>` (лог `.cache/last_run.log`, читать `grep -n -C 5`); крэш — `./scripts/crash.sh [N]`.
4. `.geminiignore` скрывает `.build/`, ресурсы и Parakeet/live; при прямом запросе читай их по полному пути.

## 2. Чек-лист реализации («с первого раза»)
- **SwiftUI (macOS 27 CLT):** `0` `@State`, `0` `.task`/`.task(id:)`. Только `ObservableObject`/`@ObservedObject`, `.onAppear`/`.onDisappear`/`.onChange` и `Task` в сторе.
- **UI (Sequoia 15+ / Liquid Glass 26+):** `.glassEffect`, `.buttonStyle(.glass)`, `.scrollEdgeEffectStyle(.soft)` строго под `if #available(macOS 26.0, *)` с fallback (`.ultraThinMaterial`/`.bordered`). Во вложенные `.sheet` прокидывать `.preferredColorScheme`, `.tint`, `.environment(\.accentTheme, ...)`; `TextEditor` — `.scrollContentBackground(.hidden)`.
- **Оверлей и idle CPU:** высокочастотные `audioLevels`/`liveText` — в `OverlayMeterModel`; `OverlayPanel` паддинг `>= shadow.radius + abs(shadow.y)`; пауза `TimelineView` в фоне.
- **Audio/AirPods:** новый `AVAudioEngine` на запись, `installTap(onBus: 0, bufferSize: 1024, format: nil)`, ленивый `AVAudioConverter`; не звать `kAudioOutputUnitProperty_CurrentDevice` если уже выбрано (эхо ~130 мс); игнорировать эхо при неизменных `(deviceID, sampleRate, channelCount)`.
- **MenuBar/AX:** в `MenuBarExtra` — `Toggle` с `Binding`; для `CFTypeRef` сначала `CFGetTypeID` (без `as!`).
- **WhisperEngine:** `language: "ru"`, `detectLanguage: false`, `temperature: 0.0`, `temperatureFallbackCount: 0`, `withoutTimestamps: true`, `usePrefillCache: true`, `.cpuAndNeuralEngine`, `prewarm: true`. Валидность кэша: `.voicepill-download-complete` + непустые `coremldata.bin` и `weights/weight.bin` в 4 `.mlmodelc`. Изолировать отмену caller-а и обнулять `NaN`/`±Inf`.

## 3. Проверка и выпуск
- Итерации: только таргетный тест `./scripts/quiet.sh ./scripts/run_tests.sh <SuiteOrTestFilter>` (флаг `TestingMacros` уже внутри `run_tests.sh`).
- Финал (1 раз): `.agents/skills/voicepill/scripts/preflight.sh --ship` (инварианты, тесты, сборка + `vtool` + подпись `sign=VoicePill`, проверка `codesign`, запуск).
- После `--ship`: обнови `PROJECT_CONTEXT.md`, сделай `git commit` и `git push origin main` (по запросу).

## 4. Крупные задачи
- Разделяй на 2 чата: ТЗ (пути + инварианты) → реализация. Для простых правок — `Helium High`, для нативных багов CoreAudio/AX/SIGSEGV — `Neon High`.
