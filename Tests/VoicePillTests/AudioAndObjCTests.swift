import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import VoicePill
import VoicePillObjC

private final class UncheckedRecorderBox: @unchecked Sendable {
    let recorder: AudioRecorder

    init(_ recorder: AudioRecorder) {
        self.recorder = recorder
    }
}

@Suite("ObjC Exception Catcher")
struct ObjCExceptionCatcherTests {
    @Test("Normal block returns true and leaves error nil")
    func normalBlockReturnsTrueAndNilError() {
        var executed = false
        var caughtError: NSError?

        let ok = VPExecuteCatchingObjCException({
            executed = true
        }, &caughtError)

        #expect(ok)
        #expect(executed)
        #expect(caughtError == nil)
    }

    @Test("Raised NSException is caught with expected domain, code, description, and userInfo")
    func raisedExceptionIsCaughtAndPopulatesError() throws {
        let customName = NSExceptionName("VoicePillTestException")
        let reason = "Audio unit threw invalid parameter"
        var caughtError: NSError?

        let ok = VPExecuteCatchingObjCException({
            NSException(name: customName, reason: reason, userInfo: nil).raise()
        }, &caughtError)

        #expect(!ok)
        let error = try #require(caughtError)
        #expect(error.domain == "com.voicepill.ObjCException")
        #expect(error.code == 1)
        #expect(error.localizedDescription.contains(reason))
        #expect(error.userInfo["NSExceptionName"] as? String == customName.rawValue)
        #expect(error.userInfo["NSExceptionReason"] as? String == reason)
    }

    @Test("Nil error pointer works safely for both normal and throwing blocks")
    func nilErrorPointerIsSafe() {
        var ran = false
        let okNormal = VPExecuteCatchingObjCException({
            ran = true
        }, nil)
        #expect(okNormal)
        #expect(ran)

        let okException = VPExecuteCatchingObjCException({
            NSException(name: .genericException, reason: "ignored error pointer", userInfo: nil).raise()
        }, nil)
        #expect(!okException)
    }
}

@Suite("AudioRecorder Pure Helpers")
struct AudioRecorderPureHelperTests {
    @Test("Retired engine taps cannot append to a restarted or new recording")
    func retiredTapIsRejected() {
        var capture = AudioRecorder.CaptureGeneration()
        capture.invalidateSession()
        let first = capture.tap
        #expect(capture.acceptsTap(first, recording: true))
        #expect(!capture.acceptsTap(first, recording: false))

        capture.invalidateTap()
        let replacement = capture.tap
        #expect(!capture.acceptsTap(first, recording: true))
        #expect(capture.acceptsTap(replacement, recording: true))

        capture.invalidateSession()
        #expect(!capture.acceptsTap(replacement, recording: true))
        #expect(capture.acceptsTap(capture.tap, recording: true))
    }

    @Test("Queued interruptions survive engine removal but not stop, cancel or another session")
    func interruptionsBelongToOneSession() {
        var capture = AudioRecorder.CaptureGeneration()
        let failed = capture.session
        capture.invalidateTap()
        #expect(capture.acceptsInterruption(failed))
        capture.invalidateSession()
        #expect(!capture.acceptsInterruption(failed))
        capture.invalidateSession()
        #expect(!capture.acceptsInterruption(failed))
        #expect(capture.acceptsInterruption(capture.session))
    }

    @Test("CaptureGeneration rejects stale sessions and stopEngineIfNeeded skips mismatched sessions")
    func staleSessionRejected() {
        var capture = AudioRecorder.CaptureGeneration()
        capture.invalidateSession()
        let oldSession = capture.session
        #expect(capture.acceptsSession(oldSession, recording: true))
        #expect(!capture.acceptsSession(oldSession, recording: false))

        capture.invalidateSession()
        let activeSession = capture.session
        #expect(!capture.acceptsSession(oldSession, recording: true))
        #expect(capture.acceptsSession(activeSession, recording: true))

        let recorder = AudioRecorder()
        #expect(!recorder.stopEngineIfNeeded(expectedSession: 999))
        #expect(recorder.stopEngineIfNeeded(expectedSession: 0))
    }

    @Test("Reusable converter output is sanitized in place without carrying over old frames or diagnostics")
    func sanitizeOwnedPCM() {
        var pcm: [Float] = [.nan, -1, 0.99, .infinity, -.infinity, 0.5]
        let first = pcm.withUnsafeMutableBufferPointer {
            AudioRecorder.sanitizeInPlace($0, diagnostics: true)
        }
        #expect(pcm == [0, -1, 0.99, 0, 0, 0.5])
        #expect(first.peak == 1)
        #expect(first.clipped == 2)
        let expected = sqrt(Float(1 + 0.9801 + 0.25) / 6)
        #expect(abs(first.rms - expected) < 0.00001)

        pcm[0] = 0.25
        pcm[1] = .nan
        let next = pcm.withUnsafeMutableBufferPointer { output in
            AudioRecorder.sanitizeInPlace(UnsafeMutableBufferPointer(rebasing: output.prefix(2)), diagnostics: false)
        }
        #expect(pcm == [0.25, 0, 0.99, 0, 0, 0.5])
        #expect(next.peak == 0)
        #expect(next.clipped == 0)
        #expect(abs(next.rms - sqrt(Float(0.0625) / 2)) < 0.00001)
    }

    @Test("shouldFilterDevice filters CADefaultDeviceAggregate by name or UID and accepts real devices")
    func shouldFilterDeviceBehavior() {
        #expect(AudioRecorder.shouldFilterDevice(uid: "AppleUSBAudioEngine:123", name: "CADefaultDeviceAggregate"))
        #expect(AudioRecorder.shouldFilterDevice(uid: "some-uid", name: "CADefaultDeviceAggregate-1234-0"))
        #expect(AudioRecorder.shouldFilterDevice(uid: "CADefaultDeviceAggregate-5678-1", name: "System Aggregate"))

        #expect(!AudioRecorder.shouldFilterDevice(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"))
        #expect(!AudioRecorder.shouldFilterDevice(uid: "AA-BB-CC-DD-EE-FF:input", name: "AirPods Pro"))
        #expect(!AudioRecorder.shouldFilterDevice(uid: "USB-Mic-01", name: "Shure MV7"))
    }

    @Test("isConfigurationChangeEcho returns true when running and format, unit, and default devices match")
    func configChangeEchoReturnsTrueWhenUnchanged() {
        let isEchoExplicit = AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 48_000,
            liveChannelCount: 1,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 42,
            configuredDeviceID: 42,
            usesNativeDefault: false,
            liveDefaultDeviceID: 99,
            configuredDefaultDeviceID: 10
        )
        #expect(isEchoExplicit)

        let isEchoNativeDefault = AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 16_000,
            liveChannelCount: 1,
            configuredSampleRate: 16_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 77,
            configuredDeviceID: nil,
            usesNativeDefault: true,
            liveDefaultDeviceID: 77,
            configuredDefaultDeviceID: 77
        )
        #expect(isEchoNativeDefault)
    }

    @Test("isConfigurationChangeEcho returns false when stopped, format changes, unit changes/nil, or default changes")
    func configChangeEchoDetectsRealChanges() {
        #expect(!AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: false,
            liveSampleRate: 48_000,
            liveChannelCount: 1,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 42,
            configuredDeviceID: 42,
            usesNativeDefault: false,
            liveDefaultDeviceID: 42,
            configuredDefaultDeviceID: 42
        ))

        // Sample rate change (e.g. AirPods HFP switch 48000 -> 16000)
        #expect(!AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 16_000,
            liveChannelCount: 1,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 42,
            configuredDeviceID: 42,
            usesNativeDefault: false,
            liveDefaultDeviceID: 42,
            configuredDefaultDeviceID: 42
        ))

        // Channel count change
        #expect(!AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 48_000,
            liveChannelCount: 2,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 42,
            configuredDeviceID: 42,
            usesNativeDefault: false,
            liveDefaultDeviceID: 42,
            configuredDefaultDeviceID: 42
        ))

        // Unit device ID changed
        #expect(!AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 48_000,
            liveChannelCount: 1,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 88,
            configuredDeviceID: 42,
            usesNativeDefault: false,
            liveDefaultDeviceID: 42,
            configuredDefaultDeviceID: 42
        ))

        // Regression test: liveUnitDeviceID is nil while configuredDeviceID is non-nil
        #expect(!AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 48_000,
            liveChannelCount: 1,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: nil,
            configuredDeviceID: 42,
            usesNativeDefault: false,
            liveDefaultDeviceID: 42,
            configuredDefaultDeviceID: 42
        ))

        // Default device changed while usesNativeDefault == true
        #expect(!AudioRecorder.isConfigurationChangeEcho(
            engineIsRunning: true,
            liveSampleRate: 48_000,
            liveChannelCount: 1,
            configuredSampleRate: 48_000,
            configuredChannelCount: 1,
            liveUnitDeviceID: 42,
            configuredDeviceID: 42,
            usesNativeDefault: true,
            liveDefaultDeviceID: 99,
            configuredDefaultDeviceID: 42
        ))
    }

    @Test("isRestartRateLimitExceeded allows 4 within 3s, exceeds at 5, and prunes expired timestamps")
    func restartRateLimitBehavior() {
        let now: CFAbsoluteTime = 100.0
        var underLimit: [CFAbsoluteTime] = [97.5, 98.0, 99.0, 99.9]
        #expect(!AudioRecorder.isRestartRateLimitExceeded(
            timestamps: &underLimit,
            now: now,
            window: 3.0,
            maxCount: 5
        ))
        #expect(underLimit.count == 4)

        var atLimit: [CFAbsoluteTime] = [97.1, 97.5, 98.0, 99.0, 99.9]
        #expect(AudioRecorder.isRestartRateLimitExceeded(
            timestamps: &atLimit,
            now: now,
            window: 3.0,
            maxCount: 5
        ))
        #expect(atLimit.count == 5)

        var mixedExpiredAndRecent: [CFAbsoluteTime] = [90.0, 96.9, 97.0, 98.5, 99.5, 99.8]
        #expect(!AudioRecorder.isRestartRateLimitExceeded(
            timestamps: &mixedExpiredAndRecent,
            now: now,
            window: 3.0,
            maxCount: 5
        ))
        #expect(mixedExpiredAndRecent == [97.0, 98.5, 99.5, 99.8])
    }

    @Test("sanitizeSamplesAndComputeRMS sanitizes non-finite values and computes accurate RMS")
    func sanitizeSamplesAndComputeRMSBehavior() {
        let empty: [Float] = []
        let emptyResult = empty.withUnsafeBufferPointer {
            AudioRecorder.sanitizeSamplesAndComputeRMS($0)
        }
        #expect(emptyResult.samples.isEmpty)
        #expect(emptyResult.rms == 0)

        let constant = [Float](repeating: 0.5, count: 100)
        let constantResult = constant.withUnsafeBufferPointer {
            AudioRecorder.sanitizeSamplesAndComputeRMS($0)
        }
        #expect(constantResult.samples == constant)
        #expect(abs(constantResult.rms - 0.5) < 0.0001)

        let dirty: [Float] = [.nan, 0.5, .infinity, -0.5, -.infinity]
        let dirtyResult = dirty.withUnsafeBufferPointer {
            AudioRecorder.sanitizeSamplesAndComputeRMS($0)
        }
        #expect(dirtyResult.samples == [0.0, 0.5, 0.0, -0.5, 0.0])
        #expect(dirtyResult.rms.isFinite)
        let expectedRMS = sqrt((0.25 + 0.25) / Float(5))
        #expect(abs(dirtyResult.rms - expectedRMS) < 0.0001)
    }
}

@Suite("AudioRecorder Buffer & Concurrency")
struct AudioRecorderBufferTests {
    @Test("VAD snapshot takes the oldest pending window and preserves total and overlap")
    func snapshotPrefixLimit() throws {
        let recorder = AudioRecorder()
        var config = AudioPauseChunker.Config.whisper
        config.sampleRate = 1_000 // Keep the synthetic three-window backlog small.
        let limit = config.maxChunkSamples
        let offset = 37
        recorder.appendSamplesForTesting(Array(repeating: -1, count: offset))
        for value: Float in [0.1, 0.2, 0.3] {
            recorder.appendSamplesForTesting(Array(repeating: value, count: limit))
        }
        let total = offset + 3 * limit
        let first = try #require(recorder.snapshotSamplesRangeIfReady(
            from: offset, minAvailable: config.minChunkSamples, minTotalCount: total, prefixLimit: limit
        ))
        #expect(first.totalCount == total)
        #expect(!first.isSlidingWindow)
        #expect(first.samples.count == limit)
        #expect(first.samples.allSatisfy { $0 == 0.1 })
        let split = try #require(AudioPauseChunker.findSplitPoint(in: first.samples, config: config))
        #expect(split.cutOffsetInBuffer - split.nextOffsetInBuffer == config.hardCapOverlapSamples)
        let next = try #require(recorder.snapshotSamplesRangeIfReady(
            from: offset + split.nextOffsetInBuffer, minAvailable: config.minChunkSamples, prefixLimit: limit
        ))
        #expect(next.totalCount == total)
        #expect(next.samples.first == 0.1)
        #expect(next.samples.last == 0.2)
    }

    @Test("Prefix limits clamp safely, keep readiness checks and precede the optional sliding window")
    func snapshotPrefixBounds() throws {
        let recorder = AudioRecorder()
        recorder.appendSamplesForTesting([1, 2, 3, 4, 5])
        #expect(recorder.snapshotSamplesRangeIfReady(from: 2, minAvailable: 4, prefixLimit: 1) == nil)
        let all = try #require(recorder.snapshotSamplesRangeIfReady(from: 1, minAvailable: 1, prefixLimit: Int.max))
        #expect(all.samples == [2, 3, 4, 5])
        let empty = try #require(recorder.snapshotSamplesRangeIfReady(from: 1, minAvailable: 1, prefixLimit: 0))
        #expect(empty.samples.isEmpty)
        #expect(empty.totalCount == 5)
        let sliding = try #require(recorder.snapshotSamplesRangeIfReady(
            from: 1, minAvailable: 4, maxCount: 2, prefixLimit: 3
        ))
        #expect(sliding.samples == [3, 4])
        #expect(sliding.isSlidingWindow)
        #expect(sliding.totalCount == 5)
    }

    @Test("snapshotSamplesRangeIfReady gates on minTotalCount and minAvailable")
    func snapshotGatingThresholds() throws {
        let recorder = AudioRecorder()
        recorder.appendSamplesForTesting([1, 2, 3, 4, 5])

        #expect(recorder.snapshotSamplesRangeIfReady(from: 0, minAvailable: 1, minTotalCount: 6) == nil)
        #expect(recorder.snapshotSamplesRangeIfReady(from: 3, minAvailable: 3, minTotalCount: 5) == nil)

        let ready = try #require(
            recorder.snapshotSamplesRangeIfReady(from: 2, minAvailable: 3, minTotalCount: 5)
        )
        #expect(ready.samples == [3, 4, 5])
        #expect(ready.totalCount == 5)
        #expect(!ready.isSlidingWindow)
    }

    @Test("snapshotSamplesRangeIfReady applies maxCount sliding window and returns tail")
    func snapshotSlidingWindow() throws {
        let recorder = AudioRecorder()
        recorder.appendSamplesForTesting([10, 20, 30, 40, 50, 60])

        let windowed = try #require(
            recorder.snapshotSamplesRangeIfReady(from: 1, minAvailable: 2, minTotalCount: 0, maxCount: 3)
        )
        #expect(windowed.samples == [40, 50, 60])
        #expect(windowed.totalCount == 6)
        #expect(windowed.isSlidingWindow)

        let exact = try #require(
            recorder.snapshotSamplesRangeIfReady(from: 3, minAvailable: 1, minTotalCount: 0, maxCount: 3)
        )
        #expect(exact.samples == [40, 50, 60])
        #expect(exact.totalCount == 6)
        #expect(!exact.isSlidingWindow)
    }

    @Test("snapshotSamplesRangeIfReady clamps negative and out-of-bounds startIndex")
    func snapshotStartIndexClamping() throws {
        let recorder = AudioRecorder()
        recorder.appendSamplesForTesting([1, 2, 3, 4])

        let negativeStart = try #require(
            recorder.snapshotSamplesRangeIfReady(from: -10, minAvailable: 4, minTotalCount: 0)
        )
        #expect(negativeStart.samples == [1, 2, 3, 4])
        #expect(negativeStart.totalCount == 4)
        #expect(!negativeStart.isSlidingWindow)

        #expect(recorder.snapshotSamplesRangeIfReady(from: 100, minAvailable: 1, minTotalCount: 0) == nil)

        let pastEnd = try #require(
            recorder.snapshotSamplesRangeIfReady(from: 100, minAvailable: 0, minTotalCount: 0)
        )
        #expect(pastEnd.samples.isEmpty)
        #expect(pastEnd.totalCount == 4)
        #expect(!pastEnd.isSlidingWindow)
    }

    @Test("Concurrent appends, snapshots, stopRecording, and cancelRecording remain thread-safe and empty buffer")
    func concurrentStressAndBufferClearing() async {
        let recorder = AudioRecorder()
        let box = UncheckedRecorderBox(recorder)

        // Phase 1: Parallel DispatchQueue.concurrentPerform writers/readers + stopRecording
        DispatchQueue.concurrentPerform(iterations: 60) { index in
            let r = box.recorder
            switch index % 4 {
            case 0, 1:
                r.appendSamplesForTesting([Float(index), Float(index) + 0.5])
            case 2:
                _ = r.snapshotSamplesRangeIfReady(from: 0, minAvailable: 1, minTotalCount: 1, maxCount: 16)
            default:
                if index == 59 {
                    _ = r.stopRecording()
                } else {
                    _ = r.snapshotSamplesRange(from: index, maxCount: 8)
                }
            }
        }

        _ = recorder.stopRecording()
        #expect(recorder.sampleCount() == 0)

        // Phase 2: Swift TaskGroup concurrent writers/readers + cancelRecording
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                group.addTask {
                    let r = box.recorder
                    if i % 3 == 0 {
                        r.appendSamplesForTesting([Float(i), Float(i + 1), Float(i + 2)])
                    } else if i % 3 == 1 {
                        _ = r.snapshotSamplesRangeIfReady(from: 0, minAvailable: 2, minTotalCount: 2, maxCount: 10)
                    } else if i == 38 {
                        r.cancelRecording()
                    } else {
                        _ = r.sampleCount()
                    }
                }
            }
        }

        recorder.cancelRecording()
        #expect(recorder.sampleCount() == 0)

        recorder.appendSamplesForTesting([0.25, 0.75])
        let captured = recorder.stopRecording()
        #expect(captured == [0.25, 0.75])
        #expect(recorder.sampleCount() == 0)
    }

    @Test("BH-05: configuration restart dispatches off main thread and rejects stale sessions")
    func configurationRestartOffMainAndRejectsStaleSession() {
        let recorder = AudioRecorder()
        let sessionA = recorder.beginActiveSessionForTesting()

        let activeExecuted = DispatchSemaphore(value: 0)
        var activeIsMain = true
        var activeAccepted = false
        recorder.dispatchConfigurationRestartForTesting(session: sessionA) { isMain, accepted in
            activeIsMain = isMain
            activeAccepted = accepted
            activeExecuted.signal()
        }
        #expect(activeExecuted.wait(timeout: .now() + 2.0) == .success)
        #expect(!activeIsMain)
        #expect(activeAccepted)

        // Start a newer session B; stale session A restart must be rejected and leave B untouched.
        let sessionB = recorder.beginActiveSessionForTesting()
        #expect(sessionB != sessionA)
        var interrupted = false
        recorder.onRecordingInterrupted = { _ in interrupted = true }
        recorder.runStaleConfigurationRestartForTesting(session: sessionA)
        #expect(recorder.isReconfiguringForTesting())
        #expect(!interrupted)

        let staleExecuted = DispatchSemaphore(value: 0)
        var staleAccepted = true
        recorder.dispatchConfigurationRestartForTesting(session: sessionA) { _, accepted in
            staleAccepted = accepted
            staleExecuted.signal()
        }
        #expect(staleExecuted.wait(timeout: .now() + 2.0) == .success)
        #expect(!staleAccepted)
    }

    @Test("BH-11: lastStartError survives cancelRecording for ultra-short stop and clears on consume")
    func lastStartErrorSurvivesCancelAndClearsOnConsume() {
        let recorder = AudioRecorder()
        recorder.setLastStartErrorForTesting(AudioRecorderError.invalidInputFormat)
        recorder.cancelRecording()

        let samples = recorder.stopRecording()
        #expect(samples.isEmpty)

        let first = recorder.consumeLastStartError()
        #expect(first != nil)
        #expect(first?.localizedDescription == AudioRecorderError.invalidInputFormat.localizedDescription)
        #expect(recorder.consumeLastStartError() == nil)
    }

    @Test("AudioRingBuffer handles wrap-around, overflow drops, reset, and concurrent SPSC streaming")
    func audioRingBufferWrapOverflowAndSPSC() {
        let ring = AudioRingBuffer(capacity: 8)
        #expect(ring.capacity == 8)
        #expect(ring.availableToRead == 0)

        let first: [Float] = [1, 2, 3, 4, 5]
        #expect(first.withUnsafeBufferPointer { ring.write($0) } == 5)
        var out: [Float] = []
        #expect(ring.drain(into: &out) == 5)
        #expect(out == first)

        // Force wrap-around and overflow beyond capacity 8.
        let overflow: [Float] = [10, 11, 12, 13, 14, 15, 16, 17, 18, 19]
        let written = overflow.withUnsafeBufferPointer { ring.write($0) }
        #expect(written == 8)
        #expect(ring.droppedFrameCount == 2)
        out.removeAll(keepingCapacity: true)
        #expect(ring.drain(into: &out) == 8)
        #expect(out == Array(overflow.prefix(8)))

        ring.reset()
        #expect(ring.availableToRead == 0)
        #expect(ring.droppedFrameCount == 0)

        // Concurrent SPSC exact-order check across wrap-arounds.
        let streamRing = AudioRingBuffer(capacity: 256)
        let totalCount = 50_000
        let done = DispatchSemaphore(value: 0)
        let producer = DispatchQueue(label: "VoicePill.test.ringProducer")
        let consumer = DispatchQueue(label: "VoicePill.test.ringConsumer")
        var collected: [Float] = []
        collected.reserveCapacity(totalCount)

        var expectedDrops: UInt64 = 0
        producer.async {
            var sent = 0
            var chunk = [Float](repeating: 0, count: 37)
            while sent < totalCount {
                let n = min(chunk.count, totalCount - sent)
                for i in 0..<n { chunk[i] = Float(sent + i) }
                var offset = 0
                while offset < n {
                    let remaining = n - offset
                    let wrote = chunk.withUnsafeBufferPointer { buf in
                        streamRing.write(UnsafeBufferPointer(rebasing: buf[offset..<n]))
                    }
                    expectedDrops += UInt64(remaining - wrote)
                    offset += wrote
                    if wrote == 0 { sched_yield() }
                }
                sent += n
            }
        }
        consumer.async {
            while collected.count < totalCount {
                if streamRing.drain(into: &collected) == 0 {
                    sched_yield()
                }
            }
            done.signal()
        }
        #expect(done.wait(timeout: .now() + 5.0) == .success)
        #expect(collected.count == totalCount)
        #expect(streamRing.droppedFrameCount == expectedDrops)
        for i in stride(from: 0, to: totalCount, by: 113) {
            #expect(collected[i] == Float(i))
        }
        #expect(collected.last == Float(totalCount - 1))
    }
}
