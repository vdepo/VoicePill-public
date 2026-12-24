/// Admission for microphone dictation only. File imports, live ASR and Parakeet
/// keep their own policies. Count captured PCM, not device startup or UI latency.
enum WhisperRecordingGate {
    enum Decision: Equatable {
        case tooShort, silence, transcribe
    }

    static let minimumSamples = 5_600 // 350 ms of 16 kHz mono PCM

    /// A conservative signal check, not a second speech recognizer. Use the same
    /// three 20 ms frames for normal stops and background commits. The lower
    /// threshold keeps quiet utterances eligible for Whisper's own trimming.
    static let chunkConfig: AudioPauseChunker.Config = {
        var config = AudioPauseChunker.Config.whisper
        config.speechPresenceRMS = 0.0005
        return config
    }()

    static func containsSignal(_ samples: [Float]) -> Bool {
        AudioPauseChunker.hasSpeech(samples, config: chunkConfig)
    }

    static func evaluate(
        _ pendingSamples: [Float],
        totalSampleCount: Int? = nil,
        hadSpeechChunk: Bool = false
    ) -> Decision {
        guard (totalSampleCount ?? pendingSamples.count) >= minimumSamples else { return .tooShort }
        // Never cancel a previous decode just because the user ended on a pause.
        if hadSpeechChunk { return .transcribe }
        return containsSignal(pendingSamples) ? .transcribe : .silence
    }
}
