using System.Text.RegularExpressions;

namespace VoicePill.Core;

public static partial class TranscriptFormatter
{
    public static string Format(string text)
    {
        text = NonSpeech().Replace(text, " ");
        text = Whitespace().Replace(text, " ");
        text = SpacesBeforePunctuation().Replace(text, "$1");
        text = text.Trim(' ', ',', ';', ':');

        if (!text.Any(char.IsLetterOrDigit))
            return string.Empty;

        return char.ToUpperInvariant(text[0]) + text[1..];
    }

    [GeneratedRegex(@"\[[^\[\]]*\]|\((?:музыка|тишина|аплодисменты|шум|music|silence|applause)\)", RegexOptions.IgnoreCase)]
    private static partial Regex NonSpeech();

    [GeneratedRegex(@"\s+")]
    private static partial Regex Whitespace();

    [GeneratedRegex(@"\s+([,;:!?…]|\.(?!\p{L}))")]
    private static partial Regex SpacesBeforePunctuation();
}
