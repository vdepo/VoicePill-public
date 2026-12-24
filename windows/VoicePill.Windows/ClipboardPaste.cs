using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using static VoicePill.Windows.NativeMethods;

namespace VoicePill.Windows;

internal static class ClipboardPaste
{
    internal static async Task PasteAsync(string text, nint target, CancellationToken cancellationToken)
    {
        for (var attempt = 0; ModifiersAreDown(); attempt++)
        {
            if (attempt == 40)
                throw new InvalidOperationException("Отпусти клавиши горячей клавиши и повтори диктовку.");
            await Task.Delay(25, cancellationToken);
        }

        VerifyFocus(target);
        var (snapshot, sequence) = await RetryClipboardAsync(() =>
        {
            VerifyFocus(target);
            var originalSequence = GetClipboardSequenceNumber();
            var previous = SnapshotClipboard();
            if (GetClipboardSequenceNumber() != originalSequence)
                throw new ExternalException("Буфер обмена изменился во время чтения.");

            Clipboard.SetText(text, TextDataFormat.UnicodeText);
            return (previous, GetClipboardSequenceNumber());
        });

        try
        {
            cancellationToken.ThrowIfCancellationRequested();
            VerifyFocus(target);
            Input[] keys = [Input.Key(Control), Input.Key(V), Input.Key(V, up: true), Input.Key(Control, up: true)];
            var sent = SendInput((uint)keys.Length, keys, Marshal.SizeOf<Input>());
            if (sent != keys.Length)
            {
                if (sent > 0)
                    SendInput(2, [Input.Key(V, up: true), Input.Key(Control, up: true)], Marshal.SizeOf<Input>());
                throw new InvalidOperationException("Windows отклонила вставку. Проверь права окна назначения.");
            }

            // Give the target's message loop time to consume CF_UNICODETEXT.
            await Task.Delay(500);
        }
        finally
        {
            await RetryClipboardAsync(() =>
            {
                if (GetClipboardSequenceNumber() == sequence)
                {
                    if (snapshot is null)
                        Clipboard.Clear();
                    else
                        Clipboard.SetDataObject(snapshot, copy: true);
                }

                return true;
            });
        }
    }

    private static DataObject? SnapshotClipboard()
    {
        var original = Clipboard.GetDataObject();
        var formats = original?.GetFormats(autoConvert: false);
        if (original is null || formats is null || formats.Length == 0)
            return null;

        var snapshot = new DataObject();
        foreach (var format in formats)
        {
            var value = original.GetData(format, autoConvert: false)
                ?? throw new InvalidOperationException("Не удалось сохранить содержимое буфера обмена.");
            snapshot.SetData(format, value, autoConvert: false);
        }

        return snapshot;
    }

    private static async Task<T> RetryClipboardAsync<T>(Func<T> operation)
    {
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                return operation();
            }
            catch (ExternalException) when (attempt < 9)
            {
                await Task.Delay(50);
            }
        }
    }

    private static void VerifyFocus(nint target)
    {
        if (target == 0 || target != GetForegroundWindow())
            throw new InvalidOperationException("Окно назначения сменилось. Повтори диктовку в нужном поле.");
    }

    private static bool ModifiersAreDown() =>
        GetAsyncKeyState(Control) < 0 || GetAsyncKeyState(Shift) < 0 || GetAsyncKeyState(Alt) < 0 ||
        GetAsyncKeyState(LeftWin) < 0 || GetAsyncKeyState(RightWin) < 0;
}
