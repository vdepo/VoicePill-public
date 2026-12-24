using System;
using System.IO;

namespace VoicePill.Windows;

internal static class AppLog
{
    private const long MaxBytes = 512 * 1024;
    private static readonly object Sync = new();

    internal static string LogPath { get; private set; } = Path.Combine(Path.GetTempPath(), "voicepill.log");

    internal static void Initialize(string dataDirectory)
    {
        try
        {
            Directory.CreateDirectory(dataDirectory);
            LogPath = Path.Combine(dataDirectory, "voicepill.log");
            lock (Sync)
            {
                if (File.Exists(LogPath) && new FileInfo(LogPath).Length > MaxBytes)
                {
                    var backupPath = LogPath + ".old";
                    File.Move(LogPath, backupPath, overwrite: true);
                }
            }
        }
        catch
        {
        }
    }

    internal static void Info(string message) => Write("INFO", message, null);

    internal static void Error(string message, Exception? error = null) => Write("ERROR", message, error);

    private static void Write(string level, string message, Exception? error)
    {
        try
        {
            var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} [{level}] {message}";
            if (error is not null)
                line += Environment.NewLine + error;

            lock (Sync)
            {
                File.AppendAllText(LogPath, line + Environment.NewLine);
            }
        }
        catch
        {
        }
    }
}
