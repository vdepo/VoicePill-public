using System.Buffers;
using System.Security.Cryptography;

namespace VoicePill.Core;

public sealed class ModelStore(HttpClient http, string directory)
{
    public async Task<string> EnsureAsync(WhisperModel model, IProgress<int>? progress = null,
        CancellationToken cancellationToken = default)
    {
        Directory.CreateDirectory(directory);
        var path = Path.Combine(directory, model.FileName);

        if (File.Exists(path) && await IsValidAsync(path, model, cancellationToken).ConfigureAwait(false))
            return path;

        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".part";
        var buffer = ArrayPool<byte>.Shared.Rent(128 * 1024);
        try
        {
            using var response = await http.GetAsync(model.DownloadUri, HttpCompletionOption.ResponseHeadersRead,
                cancellationToken).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            if (response.Content.Headers.ContentLength is long length && length != model.Bytes)
                throw new InvalidDataException("Неверный размер модели Whisper.");

            await using var source = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false);
            using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using (var destination = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write,
                             FileShare.None, bufferSize: 1, useAsync: true))
            {
                long total = 0;
                var lastPercentage = -1;
                int read;
                while ((read = await source.ReadAsync(buffer.AsMemory(), cancellationToken).ConfigureAwait(false)) > 0)
                {
                    total += read;
                    if (total > model.Bytes)
                        throw new InvalidDataException("Неверный размер модели Whisper.");

                    hash.AppendData(buffer, 0, read);
                    await destination.WriteAsync(buffer.AsMemory(0, read), cancellationToken).ConfigureAwait(false);
                    var percentage = (int)(100 * total / model.Bytes);
                    if (percentage != lastPercentage)
                    {
                        lastPercentage = percentage;
                        progress?.Report(percentage);
                    }
                }

                if (total != model.Bytes || !Matches(hash.GetHashAndReset(), model))
                    throw new InvalidDataException("Модель Whisper не прошла проверку SHA-256.");
            }

            cancellationToken.ThrowIfCancellationRequested();
            File.Move(temporary, path, overwrite: true);
            return path;
        }
        finally
        {
            ArrayPool<byte>.Shared.Return(buffer);
            File.Delete(temporary);
        }
    }

    private static async Task<bool> IsValidAsync(string path, WhisperModel model, CancellationToken cancellationToken)
    {
        await using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete,
            bufferSize: 128 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan);
        return stream.Length == model.Bytes &&
               Matches(await SHA256.HashDataAsync(stream, cancellationToken).ConfigureAwait(false), model);
    }

    private static bool Matches(byte[] hash, WhisperModel model) =>
        Convert.ToHexString(hash).Equals(model.Sha256, StringComparison.OrdinalIgnoreCase);
}
