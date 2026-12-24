/// Tracks an uninterrupted pause after speech, using monotonic time.
struct DictationSilenceAutoStop {
    private var hasSpeech = false
    private var silenceStartedAt: Double?

    mutating func update(level: Float, now: Double, delay: Double, canStop: Bool) -> Bool {
        if level >= 0.08 { hasSpeech = true }
        guard canStop, hasSpeech, level < 0.03 else {
            silenceStartedAt = nil
            return false
        }
        guard let started = silenceStartedAt else {
            silenceStartedAt = now
            return false
        }
        return now - started >= delay
    }
}
