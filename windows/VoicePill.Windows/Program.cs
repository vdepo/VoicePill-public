using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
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

        var dataDirectory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "VoicePill");
        AppLog.Initialize(dataDirectory);
        AppLog.Info($"Startup: VoicePill {typeof(Program).Assembly.GetName().Version}, OS={Environment.OSVersion}, 64bit={Environment.Is64BitProcess}");

        AppDomain.CurrentDomain.UnhandledException += (_, args) =>
            AppLog.Error($"UnhandledException (terminating={args.IsTerminating})", args.ExceptionObject as Exception);
        TaskScheduler.UnobservedTaskException += (_, args) =>
        {
            AppLog.Error("UnobservedTaskException", args.Exception);
            args.SetObserved();
        };

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.DispatcherUnhandledException += (_, args) =>
            AppLog.Error("DispatcherUnhandledException", args.Exception);

        using var controller = new TrayController(app, dataDirectory);
        app.Startup += (_, _) => controller.Start();
        app.Run();
    }
}
