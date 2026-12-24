namespace VoicePill.Core;

public sealed record WhisperModel(string FileName, Uri DownloadUri, long Bytes, string Sha256);

public static class WhisperModels
{
    private const string Source =
        "https://huggingface.co/ggerganov/whisper.cpp/resolve/0b364b566045a405be7225ee1e415a073e04da77/";

    public static WhisperModel Base { get; } = new(
        "ggml-base.bin", new Uri(Source + "ggml-base.bin"), 147_951_465,
        "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe");

    public static WhisperModel Turbo { get; } = new(
        "ggml-large-v3-turbo-q5_0.bin", new Uri(Source + "ggml-large-v3-turbo-q5_0.bin"), 574_041_195,
        "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2");
}
