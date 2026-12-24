using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using VoicePill.Core;
using Whisper.net;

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
                EnsureFactory(modelPath);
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
                var activeFactory = EnsureFactory(modelPath);
                using var processor = activeFactory.CreateBuilder()
                    .WithLanguage("ru")
                    .WithThreads(Math.Clamp(Environment.ProcessorCount - 1, 1, 8))
                    .Build();

                var segments = new List<string>();
                await foreach (var segment in processor.ProcessAsync(samples, cancellationToken))
                    segments.Add(segment.Text.Trim());

                cancellationToken.ThrowIfCancellationRequested();
                return TranscriptFormatter.Format(string.Join(' ', segments));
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
