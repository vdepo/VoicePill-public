using System;
using System.IO;
using System.Threading.Tasks;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace VoicePill.Windows;

internal sealed class MicrophoneCapture : IDisposable
{
    private static readonly WaveFormat WhisperFormat = new(16000, 16, 1);
    private readonly WasapiCapture capture = new();
    private readonly MemoryStream audio = new();
    private readonly TaskCompletionSource<bool> stopped = new(TaskCreationOptions.RunContinuationsAsynchronously);

    internal MicrophoneCapture()
    {
        capture.DataAvailable += (_, args) => audio.Write(args.Buffer, 0, args.BytesRecorded);
        capture.RecordingStopped += (_, args) =>
        {
            if (args.Exception is null)
                stopped.TrySetResult(true);
            else
                stopped.TrySetException(args.Exception);
        };
    }

    internal Task Completion => stopped.Task;

    internal void Start() => capture.StartRecording();

    internal void Stop() => capture.StopRecording();

    internal float[] ReadSamples()
    {
        audio.Position = 0;
        using var source = new RawSourceWaveStream(audio, capture.WaveFormat);
        using var resampler = new MediaFoundationResampler(source, WhisperFormat);
        using var pcm = new MemoryStream();
        var buffer = new byte[WhisperFormat.AverageBytesPerSecond];
        int read;
        while ((read = resampler.Read(buffer, 0, buffer.Length)) > 0)
            pcm.Write(buffer, 0, read);

        var bytes = pcm.GetBuffer();
        var samples = new float[pcm.Length / sizeof(short)];
        for (var index = 0; index < samples.Length; index++)
            samples[index] = BitConverter.ToInt16(bytes, index * sizeof(short)) / 32768f;

        return samples;
    }

    public void Dispose()
    {
        capture.Dispose();
        audio.Dispose();
    }
}
