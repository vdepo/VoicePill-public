# VoicePill

VoicePill — приложение для голосовой диктовки из строки меню macOS. Нажми горячую клавишу, продиктуй фразу, и VoicePill вставит распознанный текст в поле, где стоит курсор. Во время записи на экране появляется индикатор микрофона.

Диктовка по умолчанию настроена на русский. WhisperKit распознаёт речь на Mac, а VoicePill обрабатывает пунктуацию и применяет пользовательский словарь. Для первой загрузки модели Whisper нужен интернет. После загрузки распознавание работает офлайн.

## Установка на macOS

Понадобится Mac с Apple Silicon (M1 или новее) и macOS 15 Sequoia или новее.

1. Скачай `VoicePill-macOS-arm64.zip` из [GitHub Releases](https://github.com/vdepo/VoicePill-public/releases).
2. Если в релизе есть файл `SHA256SUMS`, скачай его в ту же папку, что и ZIP. Сверь контрольную сумму macOS-архива из этой папки.

   ```sh
   grep '  VoicePill-macOS-arm64.zip$' SHA256SUMS | shasum -a 256 -c
   ```

3. Распакуй ZIP и перенеси `VoicePill.app` в папку «Программы» (`/Applications`).
4. Сборка из Releases не проходит нотарификацию Apple. Если Gatekeeper блокирует запуск, сними атрибуты карантина с приложения, скачанного из Releases.

   ```sh
   xattr -cr /Applications/VoicePill.app
   ```

5. Открой VoicePill. Разреши доступ к микрофону для записи и к Универсальному доступу для вставки текста. Дождись загрузки модели. Назначение горячей клавиши можно посмотреть и изменить в настройках VoicePill.

## Сборка из исходников

Нужны Git и Swift 6.2 или новее (Xcode 26 или совместимые Command Line Tools). Скрипт собирает `arm64`-приложение и помещает его в `build/VoicePill.app`.

```sh
git clone https://github.com/vdepo/VoicePill-public.git
cd VoicePill-public
./scripts/quiet.sh ./scripts/build_app.sh
open build/VoicePill.app
```

Чтобы запустить тесты, выполни `./scripts/quiet.sh ./scripts/run_tests.sh`.

## Лицензия

[MIT](LICENSE).
