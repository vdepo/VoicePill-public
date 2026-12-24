import Accelerate
import AVFoundation
import CoreAudio
import Darwin
import Foundation
import Synchronization
import VoicePillObjC

struct AudioInputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

enum AudioRecorderError: LocalizedError {
    case invalidInputFormat
    case converterCreationFailed
    case deviceUnavailable(String)
    case deviceSelectionFailed(OSStatus)
    case engineStartFailed(Error)
    case recordingCancelled

    var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "Не удалось определить формат аудиовхода."
        case .converterCreationFailed:
            return "Не удалось создать конвертер аудио в 16 kHz."
        case .deviceUnavailable(let uid):
            return "Выбранное аудиоустройство недоступно (\(uid))."
        case .deviceSelectionFailed(let status):
            return "Не удалось переключить аудиоустройство (OSStatus=\(status))."
        case .engineStartFailed(let error):
            return "Ошибка запуска записи: \(error.localizedDescription)"
        case .recordingCancelled:
            return "Запись была отменена."
        }
    }
}

final class AudioRecorder {
    /// Access under the recorder lock. One recording can span several engine/tap owners.
    struct CaptureGeneration {
        private(set) var session: UInt64 = 0
        private(set) var tap: UInt64 = 1

        mutating func invalidateSession() {
            session &+= 1
            invalidateTap()
        }

        mutating func invalidateTap() {
            tap &+= 1
            if tap == 0 {
                tap = 1
            }
        }

        func acceptsTap(_ generation: UInt64, recording: Bool) -> Bool {
            recording && tap == generation
        }

        func acceptsSession(_ generation: UInt64, recording: Bool) -> Bool {
            recording && session == generation
        }

        func acceptsInterruption(_ generation: UInt64) -> Bool {
            session == generation
        }
    }

    private enum InputAttemptTarget {
        case explicit(uid: String)
        case systemDefault
        case builtIn(AudioInputDevice)

        var logLabel: String {
            switch self {
            case .explicit(let uid):
                return "explicit(uid=\(uid))"
            case .systemDefault:
                return "systemDefault"
            case .builtIn(let device):
                return "builtIn(id=\(device.id), uid=\(device.uid), name=\(device.name))"
            }
        }

        var activeUID: String? {
            switch self {
            case .explicit(let uid):
                return uid
            case .systemDefault:
                return nil
            case .builtIn(let device):
                return device.uid
            }
        }
    }

    /// Per-tap RT-thread-owned converter state. Eliminates locking and mutable sharing with stop/cancel.
    private final class TapPipeline: @unchecked Sendable {
        let generation: UInt64
        let targetFormat: AVAudioFormat
        let onLevelUpdate: ((Float) -> Void)?
        var converter: AVAudioConverter?
        var converterSampleRate: Double = 0
        var converterChannelCount: AVAudioChannelCount = 0
        var reusableOutputBuffer: AVAudioPCMBuffer?
        var smoothedRMS: Float = 0
        var lastLevelEmitNs: UInt64 = 0
        var lastEmittedLevel: Float = -1

        init(
            generation: UInt64,
            targetFormat: AVAudioFormat,
            initialInputFormat: AVAudioFormat,
            onLevelUpdate: ((Float) -> Void)?
        ) {
            self.generation = generation
            self.targetFormat = targetFormat
            self.onLevelUpdate = onLevelUpdate
            prepareConverter(for: initialInputFormat, minimumOutputCapacity: 1024)
        }

        func prepareConverter(for inputFormat: AVAudioFormat, minimumOutputCapacity: AVAudioFrameCount) {
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { return }
            if converter == nil
                || inputFormat.sampleRate != converterSampleRate
                || inputFormat.channelCount != converterChannelCount
                || converter?.inputFormat != inputFormat {
                converter = AVAudioConverter(from: inputFormat, to: targetFormat)
                converterSampleRate = inputFormat.sampleRate
                converterChannelCount = inputFormat.channelCount
                reusableOutputBuffer = nil
            }
            let ratio = AudioRecorder.targetSampleRate / inputFormat.sampleRate
            let estimated = AVAudioFrameCount(ceil(Double(minimumOutputCapacity) * ratio)) + 16
            if reusableOutputBuffer == nil || (reusableOutputBuffer?.frameCapacity ?? 0) < estimated {
                reusableOutputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: max(estimated, 512))
            }
        }
    }

    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private let reconfigurationQueue = DispatchQueue(label: "VoicePill.audioReconfigure", qos: .userInitiated)
    private let ringBuffer = AudioRingBuffer()
    private let activeTapGeneration = Atomic<UInt64>(0)
    private let receivedTapGeneration = Atomic<UInt64>(0)
    private var retriedMissingTap = false
    private let tapInFlight = Atomic<Int>(0)
    private var capture = CaptureGeneration()
    private var samples: [Float] = []
    private var isRecording = false
    private var isReconfiguring = false
    private var activeDeviceUID: String?
    private var lastStartError: Error?
    private var monitorInput = false
    private var health = InputHealthMonitor()
    func healthSnapshot(now: Double, started: Double) -> (AudioDeviceID?, String?) {
        lock.lock()
        defer { lock.unlock() }
        drainRingBufferLocked()
        return (configuredDeviceID, health.status(now: now, started: started))
    }

    private var configuredDeviceID: AudioDeviceID?
    private var configuredSystemDefaultDeviceID: AudioDeviceID?
    private var configuredUsesNativeDefault = false
    private var configuredInputSampleRate: Double = 0
    private var configuredInputChannelCount: AVAudioChannelCount = 0
    private var recentRestartTimestamps: [CFAbsoluteTime] = []
    private var configChangeObserver: NSObjectProtocol?
    private var devicesChangedListenerBlock: AudioObjectPropertyListenerBlock?
    private var defaultInputChangedListenerBlock: AudioObjectPropertyListenerBlock?

    var onLevelUpdate: ((Float) -> Void)?
    var onRecordingInterrupted: (@MainActor (String) -> Void)?
    var onFallbackDeviceUsed: (@MainActor (String) -> Void)?
    var onAudioDevicesChanged: (() -> Void)?

    private static let targetSampleRate: Double = 16_000
    private static let retryDelays: [TimeInterval] = [0.15]
    private static let defaultMaxAttempts = 2

    init() {
        startAudioDeviceMonitoring()
    }

    deinit {
        stopAudioDeviceMonitoring()
        stopEngineIfNeeded()
    }

    static func availableInputDevices() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return []
        }

        var devices: [AudioInputDevice] = []
        for deviceID in deviceIDs {
            guard hasInputStreams(deviceID: deviceID) else { continue }
            let uid = stringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID) ?? "\(deviceID)"
            let name = stringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName) ?? "Микрофон \(deviceID)"
            if Self.shouldFilterDevice(uid: uid, name: name) {
                continue
            }
            devices.append(AudioInputDevice(id: deviceID, uid: uid, name: name))
        }
        return devices
    }

    private static func hasInputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0 else {
            return false
        }
        let rawBuffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawBuffer.deallocate() }
        let bufferList = rawBuffer.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, bufferList) == noErr else {
            return false
        }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr,
              let cfString = value?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }

    func startRecording(deviceUID: String?, diagnostics: Bool = false) throws {
        lock.lock()
        capture.invalidateSession()
        activeTapGeneration.store(0, ordering: .releasing)
        let session = capture.session
        isReconfiguring = true
        isRecording = true
        lock.unlock()

        stopEngineIfNeeded(expectedSession: session)

        lock.lock()
        guard capture.acceptsSession(session, recording: isRecording) else {
            lock.unlock()
            return
        }
        ringBuffer.reset()
        samples.removeAll(keepingCapacity: true)
        retriedMissingTap = false
        monitorInput = diagnostics
        health = InputHealthMonitor()
        configuredDeviceID = nil
        configuredSystemDefaultDeviceID = nil
        configuredUsesNativeDefault = false
        configuredInputSampleRate = 0
        configuredInputChannelCount = 0
        recentRestartTimestamps.removeAll(keepingCapacity: false)
        activeDeviceUID = deviceUID
        lastStartError = nil
        lock.unlock()

        defer {
            lock.lock()
            if capture.acceptsInterruption(session) {
                isReconfiguring = false
            }
            lock.unlock()
        }

        let requestedDescription = (deviceUID?.isEmpty == false) ? deviceUID! : "<system default>"
        AudioDebugLogger.log("startRecording requested (deviceUID=\(requestedDescription))")

        var lastError: Error?
        var failedPrimaryDeviceID: AudioDeviceID?
        var failedDefaultDeviceID: AudioDeviceID?
        var explicitRequested = false

        let devices = Self.availableInputDevices()
        let pinned = Self.airPodsMicrophone(in: devices)
        if let uid = pinned?.uid ?? deviceUID, !uid.isEmpty {
            explicitRequested = true
            let candidateID = devices.first(where: { $0.uid == uid })?.id
            do {
                try configureAndStartEngineWithRetry(
                    target: pinned.map(InputAttemptTarget.builtIn) ?? .explicit(uid: uid),
                    cachedDevices: devices,
                    maxAttempts: Self.defaultMaxAttempts,
                    expectedSession: session
                )
                return
            } catch AudioRecorderError.recordingCancelled {
                return
            } catch {
                lastError = error
                failedPrimaryDeviceID = candidateID
                AudioDebugLogger.log("Primary device '\(uid)' failed (\(error.localizedDescription))")
            }
        }

        let currentDefaultID = Self.defaultInputDeviceID()
        let skipDuplicateDefaultFallback = explicitRequested
            && failedPrimaryDeviceID != nil
            && currentDefaultID != nil
            && failedPrimaryDeviceID == currentDefaultID

        if pinned != nil {
            // Never reopen the headset input after the pinned microphone fails.
            failedDefaultDeviceID = pinned?.id
        } else if skipDuplicateDefaultFallback {
            failedDefaultDeviceID = currentDefaultID
            AudioDebugLogger.log("Skipping duplicate systemDefault fallback (matches failed explicit device id=\(currentDefaultID!)); checking built-in Mac microphone")
        } else {
            if explicitRequested {
                AudioDebugLogger.log("Falling back to systemDefault")
            }
            do {
                try configureAndStartEngineWithRetry(
                    target: .systemDefault,
                    cachedDevices: devices,
                    maxAttempts: Self.defaultMaxAttempts,
                    expectedSession: session
                )
                lock.lock()
                guard capture.acceptsSession(session, recording: isRecording) else {
                    lock.unlock()
                    return
                }
                let effectiveID = configuredSystemDefaultDeviceID ?? configuredDeviceID
                lock.unlock()

                if explicitRequested {
                    let defaultName = effectiveID.flatMap { id in devices.first(where: { $0.id == id })?.name ?? Self.deviceName(for: id) }
                    let nameSuffix = defaultName.map { " (\($0))" } ?? ""
                    let notice = "Выбранный микрофон недоступен — запись переключена на системный микрофон\(nameSuffix)."
                    AudioDebugLogger.log("Fallback succeeded: switched to systemDefault\(nameSuffix)")
                    notifyFallbackDeviceUsed(notice, session: session)
                }
                return
            } catch AudioRecorderError.recordingCancelled {
                return
            } catch {
                lastError = error
                failedDefaultDeviceID = currentDefaultID
                AudioDebugLogger.log("System default input failed (\(error.localizedDescription)); checking built-in Mac microphone")
            }
        }

        if let builtIn = Self.builtInInputDevice(in: devices),
           builtIn.id != failedPrimaryDeviceID,
           builtIn.id != failedDefaultDeviceID {
            do {
                try configureAndStartEngineWithRetry(
                    target: .builtIn(builtIn),
                    cachedDevices: devices,
                    maxAttempts: Self.defaultMaxAttempts,
                    expectedSession: session
                )
                lock.lock()
                guard capture.acceptsSession(session, recording: isRecording) else {
                    lock.unlock()
                    return
                }
                activeDeviceUID = builtIn.uid
                lock.unlock()

                let notice = "Активный микрофон не ответил — запись переключена на встроенный микрофон (\(builtIn.name))."
                AudioDebugLogger.log("Fallback succeeded: switched to built-in mic '\(builtIn.name)' (id=\(builtIn.id), uid=\(builtIn.uid))")
                notifyFallbackDeviceUsed(notice, session: session)
                return
            } catch AudioRecorderError.recordingCancelled {
                return
            } catch {
                lastError = error
                AudioDebugLogger.log("Built-in fallback mic '\(builtIn.name)' failed: \(error.localizedDescription)")
            }
        } else {
            AudioDebugLogger.log("No distinct built-in fallback device available")
        }

        let finalError = lastError ?? AudioRecorderError.invalidInputFormat
        stopEngineIfNeeded(expectedSession: session)
        lock.lock()
        if capture.acceptsInterruption(session) {
            isRecording = false
            activeDeviceUID = nil
            lastStartError = finalError
        }
        lock.unlock()

        AudioDebugLogger.log("startRecording failed completely: \(finalError.localizedDescription)")
        throw finalError
    }

    private func notifyFallbackDeviceUsed(_ message: String, session: UInt64) {
        Task { @MainActor [weak self] in
            guard let self, self.lock.withLock({ self.capture.acceptsSession(session, recording: self.isRecording) }) else { return }
            self.onFallbackDeviceUsed?(message)
        }
    }

    private func configureAndStartEngineWithRetry(
        target: InputAttemptTarget,
        cachedDevices: [AudioInputDevice],
        maxAttempts: Int,
        expectedSession: UInt64
    ) throws {
        let attempts = max(1, maxAttempts)
        var lastError: Error?

        for attempt in 1...attempts {
            lock.lock()
            let stillRecording = capture.acceptsSession(expectedSession, recording: isRecording)
            lock.unlock()
            guard stillRecording else { throw AudioRecorderError.recordingCancelled }

            do {
                let devicesForAttempt = attempt == 1 ? cachedDevices : Self.availableInputDevices()
                // A headset can appear while the AudioUnit is being initialized.
                let pinned = attempt == 1 ? nil : Self.airPodsMicrophone(in: devicesForAttempt)
                let effective = pinned.map(InputAttemptTarget.builtIn) ?? target
                try configureAndStartEngineOnce(target: effective, cachedDevices: devicesForAttempt, expectedSession: expectedSession)
                return
            } catch AudioRecorderError.recordingCancelled {
                throw AudioRecorderError.recordingCancelled
            } catch {
                lastError = error
                stopEngineIfNeeded(expectedSession: expectedSession)

                if case AudioRecorderError.deviceUnavailable = error {
                    AudioDebugLogger.log("Attempt \(attempt)/\(attempts) for \(target.logLabel) aborted immediately: \(error.localizedDescription)")
                    throw error
                }

                let hasMoreAttempts = attempt < attempts
                if hasMoreAttempts {
                    let delayIndex = min(attempt - 1, Self.retryDelays.count - 1)
                    let delay = Self.retryDelays[delayIndex]
                    AudioDebugLogger.log("Attempt \(attempt)/\(attempts) failed for \(target.logLabel): \(error.localizedDescription); retrying in \(Int(delay * 1000))ms")
                    Thread.sleep(forTimeInterval: delay)
                } else {
                    AudioDebugLogger.log("Attempt \(attempt)/\(attempts) failed for \(target.logLabel): \(error.localizedDescription)")
                }
            }
        }

        if let recorderError = lastError as? AudioRecorderError {
            throw recorderError
        }
        throw AudioRecorderError.engineStartFailed(lastError ?? AudioRecorderError.invalidInputFormat)
    }

    private func configureAndStartEngineOnce(target: InputAttemptTarget, cachedDevices: [AudioInputDevice], expectedSession: UInt64) throws {
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioRecorderError.converterCreationFailed
        }

        guard stopEngineIfNeeded(expectedSession: expectedSession) else {
            throw AudioRecorderError.recordingCancelled
        }

        lock.lock()
        guard capture.acceptsSession(expectedSession, recording: isRecording) else {
            lock.unlock()
            throw AudioRecorderError.recordingCancelled
        }
        let generation = capture.tap
        lock.unlock()
        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode
        let defaultDeviceID = Self.defaultInputDeviceID()
        var targetDeviceID: AudioDeviceID?
        var usesNativeEngineDefault = false

        let desiredID: AudioDeviceID?
        if let uid = target.activeUID {
            guard let device = cachedDevices.first(where: { $0.uid == uid }) else {
                throw AudioRecorderError.deviceUnavailable(uid)
            }
            desiredID = device.id
        } else {
            desiredID = defaultDeviceID
        }

        if let audioUnit = inputNode.audioUnit {
            let initial = Self.currentDeviceID(of: audioUnit)
            if let desiredID, DictationInputPolicy.needsSwitch(desired: desiredID, initial: initial,
                                                               system: defaultDeviceID, inputs: cachedDevices) {
                var id = desiredID
                let status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice,
                                                  kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout.size(ofValue: id)))
                guard status == noErr else { throw AudioRecorderError.deviceSelectionFailed(status) }
                targetDeviceID = desiredID
                usesNativeEngineDefault = target.activeUID == nil
            } else {
                targetDeviceID = initial
                usesNativeEngineDefault = desiredID == defaultDeviceID
            }
        } else {
            guard desiredID == defaultDeviceID else { throw AudioRecorderError.invalidInputFormat }
            usesNativeEngineDefault = true
            targetDeviceID = defaultDeviceID
        }

        var detectedInputFormat: AVAudioFormat?
        let levelCallback = onLevelUpdate
        try Self.executeCatchingObjC {
            let format = inputNode.outputFormat(forBus: 0)
            detectedInputFormat = format
            guard format.sampleRate > 0, format.channelCount > 0 else { return }

            let pipeline = TapPipeline(
                generation: generation,
                targetFormat: targetFormat,
                initialInputFormat: format,
                onLevelUpdate: levelCallback
            )
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                self?.process(buffer: buffer, pipeline: pipeline)
            }
            newEngine.prepare()
        }

        guard let inputFormat = detectedInputFormat,
              inputFormat.sampleRate > 0,
              inputFormat.channelCount > 0 else {
            throw AudioRecorderError.invalidInputFormat
        }

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: newEngine,
            queue: .main
        ) { [weak self, weak newEngine] _ in
            guard let self, let observedEngine = newEngine else { return }
            self.handleConfigurationChange(for: observedEngine)
        }

        lock.lock()
        let stillRecording = capture.acceptsSession(expectedSession, recording: isRecording)
            && capture.acceptsTap(generation, recording: isRecording)
        if stillRecording {
            self.engine = newEngine
            self.configChangeObserver = observer
            self.activeDeviceUID = target.activeUID
            self.configuredDeviceID = targetDeviceID
            self.configuredSystemDefaultDeviceID = defaultDeviceID
            self.configuredUsesNativeDefault = usesNativeEngineDefault
            self.configuredInputSampleRate = inputFormat.sampleRate
            self.configuredInputChannelCount = inputFormat.channelCount
            self.activeTapGeneration.store(generation, ordering: .releasing)
        }
        lock.unlock()

        guard stillRecording else {
            NotificationCenter.default.removeObserver(observer)
            try? Self.executeCatchingObjC {
                newEngine.inputNode.removeTap(onBus: 0)
            }
            throw AudioRecorderError.recordingCancelled
        }

        var startError: Error?
        try Self.executeCatchingObjC {
            do {
                try newEngine.start()
            } catch {
                startError = error
            }
        }
        if let startError {
            throw startError
        }

        // Guard against stopRecording/cancelRecording racing during newEngine.start()
        lock.lock()
        let stillActiveOwner = capture.acceptsSession(expectedSession, recording: isRecording) && self.engine === newEngine
        lock.unlock()
        guard stillActiveOwner else {
            NotificationCenter.default.removeObserver(observer)
            try? Self.executeCatchingObjC {
                newEngine.inputNode.removeTap(onBus: 0)
                newEngine.stop()
                newEngine.reset()
            }
            throw AudioRecorderError.recordingCancelled
        }

        var postStartFormat: AVAudioFormat?
        try? Self.executeCatchingObjC {
            postStartFormat = inputNode.outputFormat(forBus: 0)
        }
        let postStartDeviceID = inputNode.audioUnit.flatMap { Self.currentDeviceID(of: $0) }
        let currentDefault = Self.defaultInputDeviceID()
        let currentInputs = Self.availableInputDevices()
        let expected = Self.airPodsMicrophone(in: currentInputs)?.id
            ?? (target.activeUID == nil ? currentDefault : desiredID)
        guard newEngine.isRunning,
              !usesNativeEngineDefault || currentDefault == defaultDeviceID else {
            throw AudioRecorderError.invalidInputFormat
        }
        if let expected, !DictationInputPolicy.routeMatches(desired: expected, actual: postStartDeviceID,
                                                           system: currentDefault, inputs: currentInputs) {
            throw AudioRecorderError.invalidInputFormat
        }

        lock.lock()
        if capture.acceptsSession(expectedSession, recording: isRecording) && self.engine === newEngine {
            self.configuredDeviceID = postStartDeviceID ?? targetDeviceID
            self.configuredSystemDefaultDeviceID = currentDefault
            if let postStartFormat, postStartFormat.sampleRate > 0, postStartFormat.channelCount > 0 {
                self.configuredInputSampleRate = postStartFormat.sampleRate
                self.configuredInputChannelCount = postStartFormat.channelCount
            }
        }
        lock.unlock()

        // A running engine can lose its tap during a Bluetooth route transition.
        // Count frames, including silence, so a quiet user never triggers recovery.
        reconfigurationQueue.asyncAfter(deadline: .now() + 0.8) { [weak self, weak newEngine] in
            guard let self, let newEngine,
                  self.activeTapGeneration.load(ordering: .acquiring) == generation else { return }
            if self.receivedTapGeneration.load(ordering: .acquiring) == generation {
                AudioDebugLogger.log("Capture active: samples=\(self.ringBuffer.writeCursor)")
                return
            }
            self.handleConfigurationChange(for: newEngine, missingTap: generation)
        }
        let finalRate = postStartFormat?.sampleRate ?? inputFormat.sampleRate
        let finalChannels = postStartFormat?.channelCount ?? inputFormat.channelCount
        AudioDebugLogger.log(
            "Engine started: target=\(target.logLabel), deviceID=\(postStartDeviceID.map(String.init) ?? "nil"), sampleRate=\(finalRate), channels=\(finalChannels)"
        )
    }

    private func handleConfigurationChange(for observedEngine: AVAudioEngine, missingTap: UInt64? = nil) {
        let now = CFAbsoluteTimeGetCurrent()
        let engineIsRunning = observedEngine.isRunning
        var liveFormat: AVAudioFormat?
        var liveUnitDeviceID: AudioDeviceID?
        try? Self.executeCatchingObjC {
            liveFormat = observedEngine.inputNode.outputFormat(forBus: 0)
            liveUnitDeviceID = observedEngine.inputNode.audioUnit.flatMap { Self.currentDeviceID(of: $0) }
        }

        lock.lock()
        guard isRecording,
              !isReconfiguring,
              engine === observedEngine else {
            lock.unlock()
            return
        }

        if let missingTap, !DictationInputPolicy.missingAudio(active: capture.tap, expected: missingTap,
                                                              received: receivedTapGeneration.load(ordering: .acquiring)) {
            lock.unlock()
            return
        }
        if missingTap == nil, engineIsRunning, let liveFormat {
            let liveDefaultDeviceID = configuredUsesNativeDefault ? Self.defaultInputDeviceID() : nil

            // AudioUnitSetProperty or aggregate route setup can asynchronously trigger .AVAudioEngineConfigurationChange
            // while the newly started engine is already running on the expected device/default and format; ignore that echo.
            if Self.isConfigurationChangeEcho(
                engineIsRunning: engineIsRunning,
                liveSampleRate: liveFormat.sampleRate,
                liveChannelCount: liveFormat.channelCount,
                configuredSampleRate: configuredInputSampleRate,
                configuredChannelCount: configuredInputChannelCount,
                liveUnitDeviceID: liveUnitDeviceID,
                configuredDeviceID: configuredDeviceID,
                usesNativeDefault: configuredUsesNativeDefault,
                liveDefaultDeviceID: liveDefaultDeviceID,
                configuredDefaultDeviceID: configuredSystemDefaultDeviceID
            ) {
                lock.unlock()
                return
            }
        }

        let session = capture.session
        let stalled = missingTap != nil && retriedMissingTap
        if missingTap != nil { retriedMissingTap = true }
        if stalled || Self.isRestartRateLimitExceeded(timestamps: &recentRestartTimestamps, now: now) {
            isRecording = false
            activeDeviceUID = nil
            lock.unlock()
            reconfigurationQueue.async { [weak self] in
                self?.stopEngineIfNeeded(expectedSession: session)
            }
            let reason = stalled ? "Микрофон не передаёт звук после повторного запуска." : "Аудиоустройство прервало запись из-за частой смены конфигурации."
            AudioDebugLogger.log("Aborting recording after repeated AVAudioEngineConfigurationChange events")
            notifyInterruption(reason, session: session)
            return
        }
        recentRestartTimestamps.append(now)

        isReconfiguring = true
        capture.invalidateTap()
        activeTapGeneration.store(0, ordering: .releasing)
        let deviceUID = activeDeviceUID
        lock.unlock()

        AudioDebugLogger.log(
            "AVAudioEngineConfigurationChange during recording (activeUID=\(deviceUID ?? "<system default>"), liveDeviceID=\(liveUnitDeviceID.map(String.init) ?? "nil"), liveRate=\(liveFormat?.sampleRate ?? 0)); dispatching restart"
        )

        reconfigurationQueue.async { [weak self] in
            self?.restartAfterConfigurationChange(session: session, deviceUID: deviceUID)
        }
    }

    private func restartAfterConfigurationChange(session: UInt64, deviceUID: String?) {
        lock.lock()
        let stillActive = capture.acceptsSession(session, recording: isRecording)
        lock.unlock()
        guard stillActive else { return }

        var lastError: Error?
        let devices = Self.availableInputDevices()
        let pinned = Self.airPodsMicrophone(in: devices)
        let deviceUID = pinned?.uid ?? deviceUID
        let primaryTarget: InputAttemptTarget = pinned.map(InputAttemptTarget.builtIn)
            ?? ((deviceUID?.isEmpty == false) ? .explicit(uid: deviceUID!) : .systemDefault)
        let primaryExplicitID = (deviceUID?.isEmpty == false)
            ? devices.first(where: { $0.uid == deviceUID })?.id
            : nil

        do {
            try configureAndStartEngineWithRetry(target: primaryTarget, cachedDevices: devices, maxAttempts: Self.defaultMaxAttempts, expectedSession: session)
            lock.lock()
            if capture.acceptsInterruption(session) {
                isReconfiguring = false
            }
            lock.unlock()
            return
        } catch AudioRecorderError.recordingCancelled {
            return
        } catch {
            lastError = error
            AudioDebugLogger.log("Restart on \(primaryTarget.logLabel) failed: \(error.localizedDescription)")
        }

        lock.lock()
        let stillRecordingAfterPrimary = capture.acceptsSession(session, recording: isRecording)
        lock.unlock()

        let currentDefaultID = Self.defaultInputDeviceID()
        let skipDuplicateDefault = (primaryExplicitID != nil && currentDefaultID != nil && primaryExplicitID == currentDefaultID)

        if pinned == nil, stillRecordingAfterPrimary, let uid = deviceUID, !uid.isEmpty, !skipDuplicateDefault {
            do {
                try configureAndStartEngineWithRetry(target: .systemDefault, cachedDevices: devices, maxAttempts: Self.defaultMaxAttempts, expectedSession: session)
                lock.lock()
                let accepted = capture.acceptsSession(session, recording: isRecording)
                let effectiveID = configuredSystemDefaultDeviceID ?? configuredDeviceID
                if accepted {
                    isReconfiguring = false
                }
                lock.unlock()
                guard accepted else { return }

                let defaultName = effectiveID.flatMap { Self.deviceName(for: $0) }
                let nameSuffix = defaultName.map { " (\($0))" } ?? ""
                let notice = "Микрофон отключился во время записи — продолжено на системном микрофоне\(nameSuffix)."
                AudioDebugLogger.log("ConfigurationChange fallback succeeded: systemDefault\(nameSuffix)")
                notifyFallbackDeviceUsed(notice, session: session)
                return
            } catch AudioRecorderError.recordingCancelled {
                return
            } catch {
                lastError = error
                AudioDebugLogger.log("ConfigurationChange systemDefault fallback failed: \(error.localizedDescription)")
            }
        }

        lock.lock()
        let stillRecordingAfterDefault = capture.acceptsSession(session, recording: isRecording)
        lock.unlock()

        if stillRecordingAfterDefault, let builtIn = Self.builtInInputDevice(in: devices), builtIn.uid != deviceUID {
            do {
                try configureAndStartEngineWithRetry(target: .builtIn(builtIn), cachedDevices: devices, maxAttempts: Self.defaultMaxAttempts, expectedSession: session)
                lock.lock()
                let accepted = capture.acceptsSession(session, recording: isRecording)
                if accepted {
                    activeDeviceUID = builtIn.uid
                    isReconfiguring = false
                }
                lock.unlock()
                guard accepted else { return }

                let notice = "Микрофон отключился во время записи — продолжено на встроенном микрофоне (\(builtIn.name))."
                AudioDebugLogger.log("ConfigurationChange fallback succeeded: builtIn '\(builtIn.name)'")
                notifyFallbackDeviceUsed(notice, session: session)
                return
            } catch AudioRecorderError.recordingCancelled {
                return
            } catch {
                lastError = error
                AudioDebugLogger.log("ConfigurationChange built-in fallback failed: \(error.localizedDescription)")
            }
        }

        stopEngineIfNeeded(expectedSession: session)
        lock.lock()
        let wasRecording = capture.acceptsSession(session, recording: isRecording)
        if capture.acceptsInterruption(session) {
            isRecording = false
            isReconfiguring = false
            activeDeviceUID = nil
        }
        lock.unlock()

        guard wasRecording else { return }

        let finalError = lastError ?? AudioRecorderError.invalidInputFormat
        let reason = "Аудиоустройство прервало запись: \(finalError.localizedDescription)"
        AudioDebugLogger.log("Failed to restart engine after configuration change: \(finalError.localizedDescription)")
        notifyInterruption(reason, session: session)
    }

    private func notifyInterruption(_ reason: String, session: UInt64) {
        Task { @MainActor [weak self] in
            guard let self, self.lock.withLock({ self.capture.acceptsInterruption(session) }) else { return }
            self.onRecordingInterrupted?(reason)
        }
    }

    func consumeLastStartError() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        let error = lastStartError
        lastStartError = nil
        return error
    }

    func stopRecording(includeFinalBuffer: Bool = false) -> [Float] {
        if includeFinalBuffer {
            // Called on the audio control queue. Wait for the block containing
            // the key release, without blocking the main or real-time thread.
            let generation = activeTapGeneration.load(ordering: .acquiring)
            ringBuffer.waitForFinalWrite {
                generation != 0 && activeTapGeneration.load(ordering: .acquiring) == generation
            }
        }
        lock.lock()
        capture.invalidateSession()
        activeTapGeneration.store(0, ordering: .releasing)
        isRecording = false
        isReconfiguring = true
        activeDeviceUID = nil
        lock.unlock()

        stopEngineIfNeeded()

        lock.lock()
        isReconfiguring = false
        drainRingBufferLocked()
        ringBuffer.reset()
        let captured = samples
        samples.removeAll(keepingCapacity: false)
        lock.unlock()
        if includeFinalBuffer {
            AudioDebugLogger.log("Capture stopped: samples=\(captured.count)")
        }
        return captured
    }

    func snapshotSamples(maxSamples: Int? = nil) -> [Float] {
        snapshotSamplesWithTotalCount(maxSamples: maxSamples).samples
    }

    func snapshotSamplesWithTotalCount(maxSamples: Int? = nil) -> (samples: [Float], totalCount: Int, isSlidingWindow: Bool) {
        lock.lock()
        defer { lock.unlock() }
        drainRingBufferLocked()
        let total = samples.count
        if let maxSamples, maxSamples >= 0, maxSamples < total {
            return (Array(samples.suffix(maxSamples)), total, true)
        }
        return (Array(samples), total, false)
    }

    func sampleCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        drainRingBufferLocked()
        return samples.count
    }

    /// Returns a slice of samples starting at `startIndex` (optionally capped to the latest `maxCount` samples within that range).
    func snapshotSamplesRange(
        from startIndex: Int,
        maxCount: Int? = nil
    ) -> (samples: [Float], totalCount: Int, isSlidingWindow: Bool) {
        lock.lock()
        defer { lock.unlock() }
        drainRingBufferLocked()
        return lockedSnapshotSamplesRange(from: startIndex, maxCount: maxCount)
    }

    /// Single-lock check + snapshot: returns `nil` without copying if total sample count or available range
    /// does not meet `minTotalCount` / `minAvailable`.
    /// Limit the VAD snapshot to the first `prefixLimit` available samples, before any sliding
    /// window. Readiness and `totalCount` always reflect the complete recording.
    func snapshotSamplesRangeIfReady(
        from startIndex: Int,
        minAvailable: Int,
        minTotalCount: Int = 0,
        maxCount: Int? = nil,
        prefixLimit: Int? = nil
    ) -> (samples: [Float], totalCount: Int, isSlidingWindow: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        drainRingBufferLocked()
        let total = samples.count
        guard total >= minTotalCount else {
            return nil
        }
        let clampedStart = max(0, min(startIndex, total))
        guard (total - clampedStart) >= minAvailable else {
            return nil
        }
        return lockedSnapshotSamplesRange(from: clampedStart, maxCount: maxCount, prefixLimit: prefixLimit)
    }

    private func lockedSnapshotSamplesRange(
        from startIndex: Int,
        maxCount: Int?,
        prefixLimit: Int? = nil
    ) -> (samples: [Float], totalCount: Int, isSlidingWindow: Bool) {
        let total = samples.count
        let clampedStart = max(0, min(startIndex, total))
        let available = min(total - clampedStart, max(0, prefixLimit ?? Int.max))
        guard available > 0 else {
            return ([], total, false)
        }
        let end = clampedStart + available
        if let maxCount, maxCount >= 0, maxCount < available {
            let sliceStart = end - maxCount
            return (Array(samples[sliceStart..<end]), total, true)
        }
        return (Array(samples[clampedStart..<end]), total, false)
    }

    func cancelRecording() {
        lock.lock()
        capture.invalidateSession()
        activeTapGeneration.store(0, ordering: .releasing)
        isRecording = false
        isReconfiguring = true
        activeDeviceUID = nil
        lock.unlock()

        stopEngineIfNeeded()

        lock.lock()
        isReconfiguring = false
        ringBuffer.reset()
        samples.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    @discardableResult
    func stopEngineIfNeeded(expectedSession: UInt64? = nil) -> Bool {
        lock.lock()
        if let expectedSession, !capture.acceptsInterruption(expectedSession) {
            lock.unlock()
            return false
        }
        capture.invalidateTap()
        activeTapGeneration.store(0, ordering: .releasing)
        let observerToRemove = configChangeObserver
        configChangeObserver = nil
        let engineToStop = engine
        engine = nil
        configuredDeviceID = nil
        configuredSystemDefaultDeviceID = nil
        configuredUsesNativeDefault = false
        configuredInputSampleRate = 0
        configuredInputChannelCount = 0
        lock.unlock()

        if let observerToRemove {
            NotificationCenter.default.removeObserver(observerToRemove)
        }
        if let engineToStop {
            do {
                try Self.executeCatchingObjC {
                    engineToStop.inputNode.removeTap(onBus: 0)
                    if engineToStop.isRunning {
                        engineToStop.stop()
                    }
                    engineToStop.reset()
                }
            } catch {
                AudioDebugLogger.log("stopEngineIfNeeded caught ObjC exception: \(error.localizedDescription)")
            }
        }
        waitForInFlightTaps()
        return true
    }

    private func waitForInFlightTaps() {
        let deadlineNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &+ 50_000_000
        while tapInFlight.load(ordering: .acquiring) > 0 {
            if clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= deadlineNs {
                break
            }
            sched_yield()
        }
    }

    private func drainRingBufferLocked() {
        let oldCount = samples.count
        let drained = ringBuffer.drain(into: &samples)
        guard drained > 0 else { return }

        let diagnostics = monitorInput
        let (rms, peak, clipped): (Float, Float, Int) = samples.withUnsafeMutableBufferPointer { buf in
            let slice = UnsafeMutableBufferPointer(rebasing: buf[oldCount..<buf.count])
            return Self.sanitizeInPlace(slice, diagnostics: diagnostics)
        }
        if diagnostics {
            health.receive(rms: rms, peak: peak, clipped: clipped, count: drained, now: Self.monotonicSeconds())
        }
    }

    static func monotonicSeconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000.0
    }

    private func startAudioDeviceMonitoring() {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)

        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            AudioDebugLogger.log("CoreAudio kAudioHardwarePropertyDevices changed")
            self.onAudioDevicesChanged?()
        }
        let devicesStatus = AudioObjectAddPropertyListenerBlock(systemObject, &devicesAddress, DispatchQueue.main, devicesBlock)
        if devicesStatus == noErr {
            devicesChangedListenerBlock = devicesBlock
        } else {
            AudioDebugLogger.log("Failed to add kAudioHardwarePropertyDevices listener (OSStatus=\(devicesStatus))")
        }

        var defaultInputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultInputBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            let defaultID = Self.defaultInputDeviceID()
            AudioDebugLogger.log("CoreAudio kAudioHardwarePropertyDefaultInputDevice changed -> \(defaultID.map(String.init) ?? "nil")")
            self.onAudioDevicesChanged?()
        }
        let defaultStatus = AudioObjectAddPropertyListenerBlock(systemObject, &defaultInputAddress, DispatchQueue.main, defaultInputBlock)
        if defaultStatus == noErr {
            defaultInputChangedListenerBlock = defaultInputBlock
        } else {
            AudioDebugLogger.log("Failed to add kAudioHardwarePropertyDefaultInputDevice listener (OSStatus=\(defaultStatus))")
        }
    }

    private func stopAudioDeviceMonitoring() {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)

        if let block = devicesChangedListenerBlock {
            var devicesAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &devicesAddress, DispatchQueue.main, block)
            devicesChangedListenerBlock = nil
        }

        if let block = defaultInputChangedListenerBlock {
            var defaultInputAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &defaultInputAddress, DispatchQueue.main, block)
            defaultInputChangedListenerBlock = nil
        }
    }

    private static func executeCatchingObjC(_ block: () -> Void) throws {
        var objcError: NSError?
        let ok = VPExecuteCatchingObjCException(block, &objcError)
        if !ok {
            throw objcError ?? NSError(
                domain: "com.voicepill.ObjCException",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Неизвестное исключение AVAudioEngine"]
            )
        }
    }

    private static func builtInInputDevice(in devices: [AudioInputDevice]? = nil) -> AudioInputDevice? {
        let list = devices ?? availableInputDevices()
        return list.first { device in
            transportType(deviceID: device.id) == kAudioDeviceTransportTypeBuiltIn
        }
    }

    private static func transportType(deviceID: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    static func deviceName(for deviceID: AudioDeviceID) -> String? {
        stringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName)
    }

    private static func currentDeviceID(of audioUnit: AudioUnit) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioUnitGetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            &size
        )
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }

    private static func airPodsMicrophone(in devices: [AudioInputDevice]) -> AudioInputDevice? {
        DictationInputPolicy.pinnedMicrophone(
            inputs: devices, output: defaultDeviceID(kAudioHardwarePropertyDefaultOutputDevice),
            label: { deviceName(for: $0) ?? "" },
            model: { stringProperty(deviceID: $0, selector: kAudioDevicePropertyModelUID) ?? "" },
            builtIn: { transportType(deviceID: $0) == kAudioDeviceTransportTypeBuiltIn }
        )
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        defaultDeviceID(kAudioHardwarePropertyDefaultInputDevice)
    }

    private static func defaultDeviceID(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }

    private func process(buffer: AVAudioPCMBuffer, pipeline: TapPipeline) {
        let inputFormat = buffer.format
        guard inputFormat.sampleRate > 0,
              inputFormat.channelCount > 0,
              buffer.frameLength > 0 else {
            return
        }

        // Lock-free RCU-style guard: ensure this tap generation is still active while in flight.
        guard activeTapGeneration.load(ordering: .acquiring) == pipeline.generation else { return }
        tapInFlight.wrappingAdd(1, ordering: .acquiring)
        defer { tapInFlight.wrappingAdd(-1, ordering: .releasing) }
        guard activeTapGeneration.load(ordering: .acquiring) == pipeline.generation else { return }

        pipeline.prepareConverter(for: inputFormat, minimumOutputCapacity: buffer.frameLength)
        guard let activeConverter = pipeline.converter,
              let outputBuffer = pipeline.reusableOutputBuffer else {
            return
        }
        outputBuffer.frameLength = 0

        var error: NSError?
        var inputConsumed = false
        let status = activeConverter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputConsumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error,
              error == nil,
              let channelData = outputBuffer.floatChannelData?[0] else {
            return
        }

        let frameCount = Int(outputBuffer.frameLength)
        guard frameCount > 0 else { return }

        // Wait-free SPSC write: sanitization and InputHealthMonitor run on the consumer side.
        let chunk = UnsafeBufferPointer(start: channelData, count: frameCount)
        ringBuffer.write(chunk)
        receivedTapGeneration.store(pipeline.generation, ordering: .releasing)

        guard let onLevelUpdate = pipeline.onLevelUpdate else { return }
        var sumSquares: Float = 0
        vDSP_svesq(channelData, 1, &sumSquares, vDSP_Length(frameCount))
        let rms: Float = sumSquares.isFinite ? sqrt(sumSquares / Float(frameCount)) : 0
        // Nonlinear boost so normal conversational speech drives lively waveform heights
        let linear = min(1.0, max(0.0, (rms - 0.0025) / 0.09))
        let boosted = pow(linear, 0.58)
        // Fast attack on syllables, smooth natural decay on pauses
        if boosted > pipeline.smoothedRMS {
            pipeline.smoothedRMS = pipeline.smoothedRMS * 0.22 + boosted * 0.78
        } else {
            pipeline.smoothedRMS = pipeline.smoothedRMS * 0.62 + boosted * 0.38
        }
        let nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let elapsedNs = nowNs &- pipeline.lastLevelEmitNs
        if elapsedNs >= 33_000_000 {
            let quantized: Float = pipeline.smoothedRMS < 0.001 ? 0 : pipeline.smoothedRMS
            let delta = abs(quantized - pipeline.lastEmittedLevel)
            let hitZero = quantized == 0 && pipeline.lastEmittedLevel > 0
            if delta >= 0.003 || hitZero || elapsedNs >= 250_000_000 {
                pipeline.lastLevelEmitNs = nowNs
                pipeline.lastEmittedLevel = quantized
                onLevelUpdate(quantized)
            }
        }
    }

    // MARK: - Pure & Testable Helpers

    static func shouldFilterDevice(uid: String, name: String) -> Bool {
        name.hasPrefix("CADefaultDeviceAggregate") || uid.hasPrefix("CADefaultDeviceAggregate")
    }

    static func isConfigurationChangeEcho(
        engineIsRunning: Bool,
        liveSampleRate: Double,
        liveChannelCount: AVAudioChannelCount,
        configuredSampleRate: Double,
        configuredChannelCount: AVAudioChannelCount,
        liveUnitDeviceID: AudioDeviceID?,
        configuredDeviceID: AudioDeviceID?,
        usesNativeDefault: Bool,
        liveDefaultDeviceID: AudioDeviceID?,
        configuredDefaultDeviceID: AudioDeviceID?
    ) -> Bool {
        guard engineIsRunning else { return false }
        let formatMatches = liveSampleRate > 0
            && liveChannelCount > 0
            && liveSampleRate == configuredSampleRate
            && liveChannelCount == configuredChannelCount
        let unitDeviceMatches = (configuredDeviceID == nil) || (liveUnitDeviceID == configuredDeviceID)
        let defaultDeviceMatches = !usesNativeDefault
            || configuredDefaultDeviceID == nil
            || liveDefaultDeviceID == configuredDefaultDeviceID
        return formatMatches && unitDeviceMatches && defaultDeviceMatches
    }

    static func isRestartRateLimitExceeded(
        timestamps: inout [CFAbsoluteTime],
        now: CFAbsoluteTime,
        window: CFAbsoluteTime = 3.0,
        maxCount: Int = 5
    ) -> Bool {
        timestamps.removeAll { now - $0 > window }
        return timestamps.count >= maxCount
    }

    static func sanitizeSamplesAndComputeRMS(_ buffer: UnsafeBufferPointer<Float>) -> (samples: [Float], rms: Float) {
        var copy = Array(buffer)
        let rms = copy.withUnsafeMutableBufferPointer { sanitizeInPlace($0, diagnostics: false).rms }
        return (copy, rms)
    }

    static func sanitizeInPlace(
        _ buffer: UnsafeMutableBufferPointer<Float>, diagnostics: Bool
    ) -> (rms: Float, peak: Float, clipped: Int) {
        let count = buffer.count
        guard count > 0, let base = buffer.baseAddress else { return (0, 0, 0) }
        var sumSquares: Float = 0
        vDSP_svesq(base, 1, &sumSquares, vDSP_Length(count))
        if sumSquares.isFinite {
            var peak: Float = 0
            var clipped = 0
            if diagnostics {
                vDSP_maxmgv(base, 1, &peak, vDSP_Length(count))
                if peak >= 0.99 {
                    for index in buffer.indices where abs(buffer[index]) >= 0.99 {
                        clipped += 1
                    }
                }
            }
            return (sqrt(sumSquares / Float(count)), peak, clipped)
        }
        var peak: Float = 0
        var clipped = 0
        sumSquares = 0
        for index in buffer.indices {
            let safe = buffer[index]
            guard safe.isFinite else {
                buffer[index] = 0
                continue
            }
            if diagnostics {
                let mag = abs(safe)
                peak = max(peak, mag)
                if mag >= 0.99 { clipped += 1 }
            }
            sumSquares += safe * safe
        }
        return (sqrt(sumSquares / Float(count)), peak, clipped)
    }

    func appendSamplesForTesting(_ incoming: [Float]) {
        lock.lock()
        samples.append(contentsOf: incoming)
        lock.unlock()
    }

    func setLastStartErrorForTesting(_ error: Error?) {
        lock.lock()
        lastStartError = error
        lock.unlock()
    }

    func beginActiveSessionForTesting(deviceUID: String? = nil) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        capture.invalidateSession()
        isRecording = true
        isReconfiguring = true
        activeDeviceUID = deviceUID
        return capture.session
    }

    func isReconfiguringForTesting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isReconfiguring
    }

    func dispatchConfigurationRestartForTesting(
        session: UInt64,
        onExecute: @escaping (_ isMainThread: Bool, _ accepted: Bool) -> Void
    ) {
        reconfigurationQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let accepted = self.capture.acceptsSession(session, recording: self.isRecording)
            self.lock.unlock()
            onExecute(Thread.isMainThread, accepted)
        }
    }

    func runStaleConfigurationRestartForTesting(session: UInt64) {
        reconfigurationQueue.sync {
            self.restartAfterConfigurationChange(session: session, deviceUID: nil)
        }
    }
}
