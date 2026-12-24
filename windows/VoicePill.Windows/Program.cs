using System;
using System.IO;
using System.Threading;
using System.Windows;

namespace VoicePill.Windows;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var instance = new Mutex(initiallyOwned: true, @"Local\VoicePill.Windows", out var ownsMutex);
        if (!ownsMutex)
            return;

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        var dataDirectory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "VoicePill");
        using var controller = new TrayController(app, dataDirectory);
        app.Startup += (_, _) => controller.Start();
        app.Run();
    }
}
