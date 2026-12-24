using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace VoicePill.Windows;

internal sealed record AudioInputDevice(string Id, string Name);

internal sealed class MicrophoneCapture : IDisposable
{
    private static readonly WaveFormat WhisperFormat = new(16000, 16, 1);
    private readonly MMDevice device;
    private readonly WasapiCapture capture;
    private readonly MemoryStream audio = new();
    private readonly TaskCompletionSource<bool> stopped = new(TaskCreationOptions.RunContinuationsAsynchronously);

    internal MicrophoneCapture(string? deviceId = null)
    {
        device = ResolveDevice(deviceId);
        DeviceName = device.FriendlyName;
        capture = new WasapiCapture(device);
        capture.DataAvailable += (_, args) => audio.Write(args.Buffer, 0, args.BytesRecorded);
        capture.RecordingStopped += (_, args) =>
        {
            if (args.Exception is null)
                stopped.TrySetResult(true);
            else
                stopped.TrySetException(args.Exception);
        };
    }

    internal string DeviceName { get; }

    internal Task Completion => stopped.Task;

    internal static IReadOnlyList<AudioInputDevice> ListDevices()
    {
        using var enumerator = new MMDeviceEnumerator();
        var endpoints = enumerator.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active);
        var devices = new List<AudioInputDevice>(endpoints.Count);
        foreach (var endpoint in endpoints)
        {
            using (endpoint)
                devices.Add(new AudioInputDevice(endpoint.ID, endpoint.FriendlyName));
        }

        return devices;
    }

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

    private static MMDevice ResolveDevice(string? deviceId)
    {
        if (!string.IsNullOrWhiteSpace(deviceId))
        {
            try
            {
                using var enumerator = new MMDeviceEnumerator();
                var selected = enumerator.GetDevice(deviceId);
                if (selected.DataFlow == DataFlow.Capture && selected.State == DeviceState.Active)
                    return selected;
                selected.Dispose();
            }
            catch (COMException)
            {
            }
            catch (ArgumentException)
            {
            }
        }

        return WasapiCapture.GetDefaultCaptureDevice();
    }

    public void Dispose()
    {
        capture.Dispose();
        device.Dispose();
        audio.Dispose();
    }
}
