using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using VoicePill.Core;
using Whisper.net;

namespace VoicePill.Windows;

internal static class WhisperRecognizer
{
    internal static Task<string> TranscribeAsync(string modelPath, float[] samples, CancellationToken cancellationToken) =>
        Task.Run(async () =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            using var factory = WhisperFactory.FromPath(modelPath);
            using var processor = factory.CreateBuilder()
                .WithLanguage("ru")
                .WithThreads(Math.Clamp(Environment.ProcessorCount - 1, 1, 8))
                .Build();

            var segments = new List<string>();
            await foreach (var segment in processor.ProcessAsync(samples, cancellationToken))
                segments.Add(segment.Text.Trim());

            cancellationToken.ThrowIfCancellationRequested();
            return TranscriptFormatter.Format(string.Join(' ', segments));
        }, cancellationToken);
}
