import Testing
@testable import VoicePill

struct DictationPCMTests {
    @Test func pendingSamplesExcludeOnlyAlreadyCommittedAudio() {
        let samples: [Float] = [1, 2, 3, 4]
        #expect(DictationPCM.pending(samples, committedOffset: 0) == samples)
        #expect(DictationPCM.pending(samples, committedOffset: 2) == [3, 4])
        #expect(DictationPCM.pending(samples, committedOffset: 4).isEmpty)
        #expect(DictationPCM.pending(samples, committedOffset: 10).isEmpty)
        #expect(DictationPCM.pending([], committedOffset: 0).isEmpty)
    }
}
