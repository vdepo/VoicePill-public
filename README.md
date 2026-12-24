# VoicePill

VoicePill — приложение для голосовой диктовки. Нажми горячую клавишу, продиктуй фразу, и VoicePill вставит распознанный текст в поле, где стоит курсор. Во время записи на экране появляется индикатор микрофона.

Диктовка настроена на русский. На macOS приложение работает из строки меню, распознаёт речь через WhisperKit и применяет пользовательский словарь. На Windows бета работает из системного трея и использует Whisper.net на CPU. Для первой загрузки модели нужен интернет. После загрузки распознавание работает офлайн.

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

## Установка на Windows 11 (бета)

Сборка рассчитана на Windows 11 x64 и включает .NET 8. Для Whisper установи [Microsoft Visual C++ Redistributable x64](https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist?view=msvc-170). На Windows 11 ARM64 эта сборка запускается через эмуляцию x64.

1. Скачай `VoicePill-Windows-x64.zip` и `SHA256SUMS` из одного [релиза](https://github.com/vdepo/VoicePill-public/releases), в котором есть сборка для Windows. В PowerShell из папки загрузки сверь SHA-256.

   ```powershell
   $entry = Get-Content .\SHA256SUMS | Where-Object { $_ -match '^[0-9a-f]{64}  VoicePill-Windows-x64\.zip$' }
   $hash = (Get-FileHash .\VoicePill-Windows-x64.zip -Algorithm SHA256).Hash
   if (-not $entry -or $hash -ne ($entry -split '\s+')[0]) { throw 'SHA-256 не совпадает' }
   ```

2. Распакуй ZIP целиком и запусти `VoicePill.exe`. Бета не подписана. Если Microsoft Defender SmartScreen показывает предупреждение и SHA-256 совпала, выбери «Подробнее», затем «Выполнить в любом случае», если эта кнопка доступна.
3. В параметрах Windows в разделе «Конфиденциальность и безопасность → Микрофон» разреши доступ классическим приложениям. Дождись статуса «Готово к диктовке» в системном трее. По умолчанию загружается Whisper Base (148 МБ). В меню «Модель» можно выбрать Large v3 Turbo (574 МБ). Модели хранятся в `%LOCALAPPDATA%\VoicePill\Models`.
4. Поставь курсор в поле ввода и нажми **Ctrl+Shift+Space**. После фразы нажми то же сочетание. Дождись вставки, оставив окно назначения активным. Для проверки подойдёт Блокнот, запущенный с обычными правами.

## Сборка из исходников

Нужны Git и Swift 6.2 или новее (Xcode 26 или совместимые Command Line Tools). Скрипт собирает `arm64`-приложение и помещает его в `build/VoicePill.app`.

```sh
git clone https://github.com/vdepo/VoicePill-public.git
cd VoicePill-public
./scripts/quiet.sh ./scripts/build_app.sh
open build/VoicePill.app
```

Чтобы запустить тесты, выполни `./scripts/quiet.sh ./scripts/run_tests.sh`.

Для Windows используй официальный .NET 8 SDK. Сборку и тесты можно запустить на Windows и macOS. WPF-приложение запускается на Windows.

```sh
dotnet build windows/VoicePill.Windows.sln -c Release
dotnet test windows/VoicePill.Windows.sln -c Release --no-build
dotnet publish windows/VoicePill.Windows/VoicePill.Windows.csproj -c Release -r win-x64 --self-contained true
```

## Лицензия

[MIT](LICENSE).
