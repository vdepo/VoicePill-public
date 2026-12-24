using System.Net;
using System.Security.Cryptography;
using VoicePill.Core;

namespace VoicePill.Core.Tests;

public sealed class CoreTests
{
    [Fact]
    public void DictationSerializesDownloadRecordingAndRecognition()
    {
        var session = new DictationSession();
        Assert.False(session.TryStopRecording());
        Assert.True(session.TryLoadModel());
        Assert.False(session.TryStartRecording());
        Assert.False(session.TryLoadModel());
        session.Reset();
        Assert.True(session.TryStartRecording());
        Assert.False(session.TryStartRecording());
        Assert.False(session.TryLoadModel());
        Assert.True(session.TryStopRecording());
        Assert.False(session.TryStopRecording());
        Assert.False(session.TryStartRecording());
        session.Reset();
        Assert.Equal(DictationState.Idle, session.State);
    }

    [Theory]
    [InlineData("  привет  ,\n как дела ? ", "Привет, как дела?")]
    [InlineData("[BLANK_AUDIO] (музыка)", "")]
    [InlineData("версия .NET 8", "Версия .NET 8")]
    [InlineData("1,5 литра", "1,5 литра")]
    public void FormatsTranscript(string raw, string expected) =>
        Assert.Equal(expected, TranscriptFormatter.Format(raw));

    [Fact]
    public async Task ModelStoreRepairsCorruptionAndReusesVerifiedCache()
    {
        using var fixture = new ModelFixture("model"u8.ToArray());
        var path = await fixture.Store.EnsureAsync(fixture.Model);
        Assert.Equal(fixture.Payload, await File.ReadAllBytesAsync(path));
        Assert.Equal(path, await fixture.Store.EnsureAsync(fixture.Model));
        Assert.Equal(1, fixture.Requests);

        await File.WriteAllBytesAsync(path, "wrong"u8.ToArray());
        Assert.Equal(path, await fixture.Store.EnsureAsync(fixture.Model));
        Assert.Equal(2, fixture.Requests);
        Assert.Equal(fixture.Payload, await File.ReadAllBytesAsync(path));
        Assert.Single(Directory.GetFiles(fixture.DirectoryPath));
    }

    [Fact]
    public async Task ModelStoreRejectsWrongDigestWithoutInstallingPartialFile()
    {
        using var fixture = new ModelFixture("model"u8.ToArray());
        var badModel = fixture.Model with { Sha256 = new string('0', 64) };
        await Assert.ThrowsAsync<InvalidDataException>(() => fixture.Store.EnsureAsync(badModel));
        Assert.Empty(Directory.GetFiles(fixture.DirectoryPath));
    }

    [Fact]
    public async Task ModelStoreRejectsTruncatedDownload()
    {
        using var fixture = new ModelFixture("model"u8.ToArray());
        var badModel = fixture.Model with { Bytes = fixture.Payload.Length + 1 };
        await Assert.ThrowsAsync<InvalidDataException>(() => fixture.Store.EnsureAsync(badModel));
        Assert.Empty(Directory.GetFiles(fixture.DirectoryPath));
    }

    [Fact]
    public async Task ModelStoreDoesNotInstallCancelledDownload()
    {
        using var fixture = new ModelFixture("model"u8.ToArray());
        using var cancellation = new CancellationTokenSource();
        var progress = new CancelOnProgress(cancellation);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            fixture.Store.EnsureAsync(fixture.Model, progress, cancellation.Token));
        Assert.Empty(Directory.GetFiles(fixture.DirectoryPath));
    }

    private sealed class CancelOnProgress(CancellationTokenSource source) : IProgress<int>
    {
        public void Report(int value) => source.Cancel();
    }

    private sealed class ModelFixture(byte[] payload) : IDisposable
    {
        private readonly ModelHandler handler = new(payload);
        private HttpClient? modelHttp;
        public string DirectoryPath { get; } = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        public byte[] Payload => payload;
        public WhisperModel Model => new("model.bin", new Uri("https://example.test/model.bin"),
            payload.Length, Convert.ToHexString(SHA256.HashData(payload)));
        public ModelStore Store => new(modelHttp ??= new HttpClient(handler), DirectoryPath);
        public int Requests => handler.Requests;

        public void Dispose()
        {
            modelHttp?.Dispose();
            Directory.Delete(DirectoryPath, recursive: true);
        }
    }

    private sealed class ModelHandler(byte[] payload) : HttpMessageHandler
    {
        public int Requests { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Requests++;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new ByteArrayContent(payload)
            });
        }
    }
}
