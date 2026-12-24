using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using VoicePill.Core;
using Whisper.net;
using Whisper.net.LibraryLoader;

namespace VoicePill.Windows;

internal sealed class WhisperRecognizer : IDisposable
{
    private readonly SemaphoreSlim gate = new(1, 1);
    private string? loadedModelPath;
    private WhisperFactory? factory;
    private bool disposed;

    internal Task WarmUpAsync(string modelPath, CancellationToken cancellationToken) =>
        Task.Run(async () =>
        {
            await gate.WaitAsync(cancellationToken);
            try
            {
                var sw = Stopwatch.StartNew();
                EnsureFactory(modelPath);
                AppLog.Info($"Model warmed up: {Path.GetFileName(modelPath)}, runtime={RuntimeOptions.LoadedLibrary?.ToString() ?? "unknown"}, elapsed={sw.ElapsedMilliseconds}ms");
            }
            finally
            {
                gate.Release();
            }
        }, cancellationToken);

    internal Task<string> TranscribeAsync(string modelPath, float[] samples, CancellationToken cancellationToken) =>
        Task.Run(async () =>
        {
            await gate.WaitAsync(cancellationToken);
            try
            {
                cancellationToken.ThrowIfCancellationRequested();
                var sw = Stopwatch.StartNew();
                var activeFactory = EnsureFactory(modelPath);
                using var processor = activeFactory.CreateBuilder()
                    .WithLanguage("ru")
                    .WithThreads(Math.Clamp(Environment.ProcessorCount - 1, 1, 8))
                    .Build();

                var segments = new List<string>();
                await foreach (var segment in processor.ProcessAsync(samples, cancellationToken))
                    segments.Add(segment.Text.Trim());

                cancellationToken.ThrowIfCancellationRequested();
                var result = TranscriptFormatter.Format(string.Join(' ', segments));
                AppLog.Info($"Transcribed {samples.Length / 16000.0:F1}s audio in {sw.ElapsedMilliseconds}ms (runtime={RuntimeOptions.LoadedLibrary?.ToString() ?? "unknown"}, chars={result.Length})");
                return result;
            }
            finally
            {
                gate.Release();
            }
        }, cancellationToken);

    private WhisperFactory EnsureFactory(string modelPath)
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (factory is not null && string.Equals(loadedModelPath, modelPath, StringComparison.OrdinalIgnoreCase))
            return factory;

        factory?.Dispose();
        factory = WhisperFactory.FromPath(modelPath);
        loadedModelPath = modelPath;
        return factory;
    }

    public void Dispose()
    {
        if (disposed)
            return;

        disposed = true;
        gate.Wait();
        try
        {
            factory?.Dispose();
            factory = null;
            loadedModelPath = null;
        }
        finally
        {
            gate.Release();
            gate.Dispose();
        }
    }
}
