enum DictationPCM {
    /// Copy only a nonempty uncommitted suffix so it cannot retain the entire recording.
    static func pending(_ samples: [Float], committedOffset: Int) -> [Float] {
        guard committedOffset > 0 else { return samples }
        guard committedOffset < samples.count else { return [] }
        return Array(samples[committedOffset...])
    }
}
