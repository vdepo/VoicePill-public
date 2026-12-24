using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;
using VoicePill.Core;
using Forms = System.Windows.Forms;

namespace VoicePill.Windows;

internal sealed class TrayController : IDisposable
{
    private const int HotkeyId = 1;
    private const string Shortcut = "Ctrl+Shift+Space";
    private const string ReadyMessage = "Готово к диктовке";
    private static readonly TimeSpan RecordingLimit = TimeSpan.FromMinutes(3);

    private readonly Application app;
    private readonly string modelSetting;
    private readonly string microphoneSetting;
    private readonly HttpClient http = new() { Timeout = TimeSpan.FromMinutes(10) };
    private readonly CancellationTokenSource lifetime = new();
    private readonly DictationSession session = new();
    private readonly ModelStore models;
    private readonly WhisperRecognizer recognizer = new();
    private readonly PillWindow pill = new();
    private readonly Forms.ContextMenuStrip menu = new();
    private readonly Forms.ToolStripMenuItem status = new() { Enabled = false };
    private readonly Forms.ToolStripMenuItem notice = new() { Enabled = false, Visible = false };
    private readonly Forms.ToolStripMenuItem baseModel = new("Whisper Base");
    private readonly Forms.ToolStripMenuItem turboModel = new("Whisper Large v3 Turbo");
    private readonly Forms.ToolStripMenuItem microphoneMenu = new("Микрофон");
    private readonly Icon? customIcon;
    private readonly Forms.NotifyIcon tray;

    private WhisperModel preferredModel;
    private string? preferredMicrophoneId;
    private string? modelPath;
    private HwndSource? hotkeyWindow;
    private MicrophoneCapture? capture;
    private Task currentOperation = Task.CompletedTask;
    private bool hotkeyRegistered;
    private bool closing;

    internal TrayController(Application app, string dataDirectory)
    {
        this.app = app;
        models = new ModelStore(http, Path.Combine(dataDirectory, "Models"));
        modelSetting = Path.Combine(dataDirectory, "model.txt");
        microphoneSetting = Path.Combine(dataDirectory, "microphone.txt");
        preferredModel = ReadModelPreference();
        preferredMicrophoneId = ReadMicrophonePreference();

        var modelMenu = new Forms.ToolStripMenuItem("Модель");
        modelMenu.DropDownItems.AddRange([baseModel, turboModel]);
        baseModel.Click += (_, _) => SelectModel(WhisperModels.Base);
        turboModel.Click += (_, _) => SelectModel(WhisperModels.Turbo);
        microphoneMenu.DropDownOpening += (_, _) => PopulateMicrophoneMenu();
        PopulateMicrophoneMenu();
        var openLog = new Forms.ToolStripMenuItem("Открыть лог");
        openLog.Click += (_, _) => OpenLog();
        var exit = new Forms.ToolStripMenuItem("Выйти");
        exit.Click += (_, _) => Exit();
        menu.Items.AddRange([
            status,
            notice,
            new Forms.ToolStripMenuItem(Shortcut) { Enabled = false },
            new Forms.ToolStripSeparator(),
            microphoneMenu,
            modelMenu,
            openLog,
            exit
        ]);

        customIcon = LoadAppIcon();
        tray = new Forms.NotifyIcon
        {
            Text = $"VoicePill · {Shortcut}",
            Icon = customIcon ?? SystemIcons.Application,
            ContextMenuStrip = menu
        };
        UpdateMenu("Запуск");
    }

    internal void Start()
    {
        tray.Visible = true;
        hotkeyWindow = new HwndSource(new HwndSourceParameters("VoicePill Hotkey") { ParentWindow = new nint(-3) });
        hotkeyWindow.AddHook(OnMessage);
        hotkeyRegistered = NativeMethods.RegisterHotKey(hotkeyWindow.Handle, HotkeyId,
            NativeMethods.HotkeyModifiers, NativeMethods.Space);
        if (!hotkeyRegistered)
        {
            Notify($"Не удалось зарегистрировать {Shortcut}. Закрой приложение с этой клавишей и перезапусти VoicePill.");
            UpdateMenu("Горячая клавиша недоступна");
            return;
        }

        SelectModel(preferredModel, remember: false);
    }

    private nint OnMessage(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        if (message != NativeMethods.HotkeyMessage || wParam != HotkeyId || closing)
            return 0;

        handled = true;
        if (session.TryStopRecording())
        {
            capture?.Stop();
        }
        else if (session.State == DictationState.Idle)
        {
            if (modelPath is null)
                SelectModel(preferredModel, remember: false);
            else
                currentOperation = RecordAndPasteAsync(modelPath);
        }

        return 0;
    }

    private void SelectModel(WhisperModel model, bool remember = true)
    {
        if (closing || !hotkeyRegistered || !session.TryLoadModel())
            return;

        notice.Visible = false;
        currentOperation = LoadModelAsync(model, remember);
    }

    private async Task LoadModelAsync(WhisperModel model, bool remember)
    {
        var percentage = new Progress<int>(value =>
        {
            if (session.State == DictationState.LoadingModel && !closing)
                UpdateMenu($"Загрузка модели {value}%");
        });
        UpdateMenu("Проверка модели");
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            timeout.CancelAfter(TimeSpan.FromMinutes(10));
            var resolvedPath = await models.EnsureAsync(model, percentage, timeout.Token);
            modelPath = resolvedPath;
            preferredModel = model;
            if (remember)
                SaveModelPreference();

            UpdateMenu("Прогрев модели");
            try
            {
                await recognizer.WarmUpAsync(resolvedPath, timeout.Token);
            }
            catch (OperationCanceledException) when (closing)
            {
            }
            catch (Exception error)
            {
                AppLog.Error($"Model warmup failed for {model.FileName}", error);
                Notify($"Прогрев модели не удался. {error.Message}");
            }
        }
        catch (OperationCanceledException) when (closing)
        {
        }
        catch (Exception error)
        {
            AppLog.Error($"Failed to load model {model.FileName}", error);
            Notify($"Модель недоступна. {error.Message}");
        }
        finally
        {
            ResetStatus();
        }
    }

    private async Task RecordAndPasteAsync(string path)
    {
        var target = NativeMethods.GetForegroundWindow();
        NativeMethods.GetWindowThreadProcessId(target, out var owner);
        if (target == 0 || owner == Environment.ProcessId)
        {
            Notify("Поставь курсор в поле ввода и нажми горячую клавишу.");
            return;
        }

        if (!session.TryStartRecording())
            return;

        notice.Visible = false;
        try
        {
            using var microphone = new MicrophoneCapture(preferredMicrophoneId);
            capture = microphone;
            microphone.Start();
            UpdateMenu("Запись");
            pill.Display("Запись", recording: true);

            using var limit = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            if (await Task.WhenAny(microphone.Completion, Task.Delay(RecordingLimit, limit.Token)) != microphone.Completion)
                microphone.Stop();
            limit.Cancel();
            await microphone.Completion;
            lifetime.Token.ThrowIfCancellationRequested();

            session.TryStopRecording();
            UpdateMenu("Распознавание");
            pill.Display("Распознавание");
            var samples = await Task.Run(microphone.ReadSamples, lifetime.Token);
            if (samples.Length < 4800 || !samples.Any(sample => Math.Abs(sample) > 0.001f))
            {
                Notify($"Микрофон «{microphone.DeviceName}» не записал речь. Выбери другой в меню «Микрофон» или проверь права Windows.");
                return;
            }

            var text = await recognizer.TranscribeAsync(path, samples, lifetime.Token);
            if (text.Length == 0)
            {
                Notify("Речь не распознана.");
                return;
            }

            await ClipboardPaste.PasteAsync(text, target, lifetime.Token);
        }
        catch (OperationCanceledException) when (closing)
        {
        }
        catch (Exception error)
        {
            AppLog.Error("Dictation failed", error);
            Notify($"Диктовка прервана. {error.Message}");
        }
        finally
        {
            capture = null;
            pill.Hide();
            ResetStatus();
        }
    }

    private void PopulateMicrophoneMenu()
    {
        microphoneMenu.DropDownItems.Clear();

        var systemDefault = new Forms.ToolStripMenuItem("По умолчанию (Windows)")
        {
            Checked = preferredMicrophoneId is null
        };
        systemDefault.Click += (_, _) => SelectMicrophone(null);
        microphoneMenu.DropDownItems.Add(systemDefault);

        try
        {
            var devices = MicrophoneCapture.ListDevices();
            if (devices.Count == 0)
            {
                microphoneMenu.DropDownItems.Add(new Forms.ToolStripSeparator());
                microphoneMenu.DropDownItems.Add(new Forms.ToolStripMenuItem("Активные микрофоны не найдены") { Enabled = false });
                return;
            }

            microphoneMenu.DropDownItems.Add(new Forms.ToolStripSeparator());
            foreach (var device in devices)
            {
                var deviceId = device.Id;
                var item = new Forms.ToolStripMenuItem(device.Name)
                {
                    Checked = preferredMicrophoneId == deviceId
                };
                item.Click += (_, _) => SelectMicrophone(deviceId);
                microphoneMenu.DropDownItems.Add(item);
            }
        }
        catch (Exception)
        {
            microphoneMenu.DropDownItems.Add(new Forms.ToolStripSeparator());
            microphoneMenu.DropDownItems.Add(new Forms.ToolStripMenuItem("Не удалось получить список микрофонов") { Enabled = false });
        }
    }

    private void SelectMicrophone(string? deviceId)
    {
        if (closing || session.State != DictationState.Idle)
            return;

        preferredMicrophoneId = string.IsNullOrWhiteSpace(deviceId) ? null : deviceId;
        SaveMicrophonePreference();
        PopulateMicrophoneMenu();
    }

    private string? ReadMicrophonePreference()
    {
        try
        {
            if (File.Exists(microphoneSetting))
            {
                var value = File.ReadAllText(microphoneSetting).Trim();
                return value.Length == 0 ? null : value;
            }
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }

        return null;
    }

    private void SaveMicrophonePreference()
    {
        try
        {
            if (preferredMicrophoneId is null)
            {
                if (File.Exists(microphoneSetting))
                    File.Delete(microphoneSetting);
            }
            else
            {
                File.WriteAllText(microphoneSetting, preferredMicrophoneId);
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Notify("Не удалось сохранить выбор микрофона для следующего запуска.");
        }
    }

    private WhisperModel ReadModelPreference()
    {
        try
        {
            if (File.Exists(modelSetting) && File.ReadAllText(modelSetting).Trim() == WhisperModels.Turbo.FileName)
                return WhisperModels.Turbo;
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }

        return WhisperModels.Base;
    }

    private void SaveModelPreference()
    {
        try
        {
            File.WriteAllText(modelSetting, preferredModel.FileName);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Notify("Не удалось сохранить выбор модели для следующего запуска.");
        }
    }

    private void ResetStatus()
    {
        session.Reset();
        if (!closing)
            UpdateMenu(modelPath is null ? "Модель недоступна" : ReadyMessage);
    }

    private void UpdateMenu(string message)
    {
        status.Text = message;
        tray.Text = $"VoicePill · {message}";
        baseModel.Checked = preferredModel == WhisperModels.Base;
        turboModel.Checked = preferredModel == WhisperModels.Turbo;
        var idle = hotkeyRegistered && session.State == DictationState.Idle;
        baseModel.Enabled = turboModel.Enabled = microphoneMenu.Enabled = idle;
    }

    private void Notify(string message)
    {
        if (!closing)
        {
            notice.Text = message;
            notice.Visible = true;
            tray.ShowBalloonTip(5000, "VoicePill", message, Forms.ToolTipIcon.Info);
        }
    }

    private static Icon? LoadAppIcon()
    {
        try
        {
            var processPath = Environment.ProcessPath;
            return string.IsNullOrEmpty(processPath) ? null : Icon.ExtractAssociatedIcon(processPath);
        }
        catch (Exception error)
        {
            AppLog.Error("Failed to load application icon", error);
            return null;
        }
    }

    private void OpenLog()
    {
        try
        {
            if (!File.Exists(AppLog.LogPath))
                File.WriteAllText(AppLog.LogPath, string.Empty);
            Process.Start(new ProcessStartInfo(AppLog.LogPath) { UseShellExecute = true });
        }
        catch (Exception error)
        {
            AppLog.Error("Failed to open log file", error);
            Notify($"Не удалось открыть лог. {error.Message}");
        }
    }

    private async void Exit()
    {
        if (closing)
            return;

        closing = true;
        lifetime.Cancel();
        await currentOperation;
        app.Shutdown();
    }

    public void Dispose()
    {
        if (hotkeyWindow is not null)
        {
            if (hotkeyRegistered)
                NativeMethods.UnregisterHotKey(hotkeyWindow.Handle, HotkeyId);
            hotkeyWindow.Dispose();
        }

        recognizer.Dispose();
        tray.Dispose();
        customIcon?.Dispose();
        menu.Dispose();
        lifetime.Dispose();
        http.Dispose();
    }
}
