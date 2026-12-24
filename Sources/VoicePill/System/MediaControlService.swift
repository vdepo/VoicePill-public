import AudioToolbox
import CoreAudio
import Foundation

/// Temporarily ducks macOS system output volume while dictating if audio is playing,
/// and restores the original volume on stop, cancel, or app termination.
@MainActor
final class MediaControlService {
    private struct DuckSnapshot: Codable {
        let deviceID: AudioDeviceID
        let originalVolume: Float32
        let duckedVolume: Float32
    }

    private static let persistedSnapshotKey = "voicepill.pendingDuckSnapshot"

    struct HardwareHooks {
        var defaultOutputDeviceID: () -> AudioDeviceID?
        var isDeviceRunningSomewhere: (AudioDeviceID) -> Bool
        var isDeviceMuted: (AudioDeviceID) -> Bool
        var getVirtualMainVolume: (AudioDeviceID) -> Float32?
        var setVirtualMainVolume: (Float32, AudioDeviceID) -> Bool
    }

    private final class PendingHalSnapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var value: DuckSnapshot?

        func set(_ snapshot: DuckSnapshot?) {
            lock.withLock { value = snapshot }
        }

        func take() -> DuckSnapshot? {
            lock.withLock {
                let current = value
                value = nil
                return current
            }
        }
    }

    private var snapshot: DuckSnapshot?
    private let pendingHalSnapshot = PendingHalSnapshot()
    private var retryRestoreTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private let halQueue: DispatchQueue?
    private let duckFactor: Float32 = 0.22
    private let minDuckVolume: Float32 = 0.04
    private let defaults: UserDefaults
    private let hooks: HardwareHooks
    private let retryDelayNanoseconds: UInt64

    init(
        defaults: UserDefaults = .standard,
        hooks: HardwareHooks? = nil,
        retryDelayNanoseconds: UInt64 = 1_500_000_000
    ) {
        self.defaults = defaults
        self.retryDelayNanoseconds = retryDelayNanoseconds
        self.halQueue = hooks == nil ? DispatchQueue(label: "VoicePill.mediaControl", qos: .userInitiated) : nil
        self.hooks = hooks ?? HardwareHooks(
            defaultOutputDeviceID: Self.systemDefaultOutputDeviceID,
            isDeviceRunningSomewhere: Self.systemIsDeviceRunningSomewhere,
            isDeviceMuted: Self.systemIsDeviceMuted,
            getVirtualMainVolume: Self.systemGetVirtualMainVolume,
            setVirtualMainVolume: Self.systemSetVirtualMainVolume
        )
        restorePersistedSnapshotIfNeeded()
    }

    var isDucked: Bool {
        snapshot != nil
    }

    func beginDuckingIfNeeded() {
        guard snapshot == nil else { return }
        retryRestoreTask?.cancel()
        retryRestoreTask = nil
        generation &+= 1
        let opGen = generation
        let duckFactor = self.duckFactor
        let minDuckVolume = self.minDuckVolume

        if let halQueue {
            let pendingHalSnapshot = self.pendingHalSnapshot
            halQueue.async { [weak self] in
                guard let deviceID = Self.systemDefaultOutputDeviceID(),
                      Self.systemIsDeviceRunningSomewhere(deviceID),
                      !Self.systemIsDeviceMuted(deviceID),
                      let currentVolume = Self.systemGetVirtualMainVolume(deviceID),
                      currentVolume > 0.08 else { return }
                let targetVolume = max(minDuckVolume, min(currentVolume * duckFactor, currentVolume - 0.05))
                guard Self.systemSetVirtualMainVolume(targetVolume, on: deviceID) else { return }
                let actualDuckedVolume = Self.systemGetVirtualMainVolume(deviceID) ?? targetVolume
                let saved = DuckSnapshot(
                    deviceID: deviceID,
                    originalVolume: currentVolume,
                    duckedVolume: actualDuckedVolume
                )
                pendingHalSnapshot.set(saved)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let pending = self.pendingHalSnapshot.take() else { return }
                        guard self.generation == opGen, self.snapshot == nil else {
                            // Cancelled while HAL call was in flight — restore immediately.
                            halQueue.async {
                                _ = Self.systemSetVirtualMainVolume(pending.originalVolume, on: pending.deviceID)
                            }
                            return
                        }
                        self.snapshot = pending
                        self.persistSnapshot(pending)
                    }
                }
            }
            return
        }

        guard let deviceID = hooks.defaultOutputDeviceID() else { return }

        // Only duck when something is actually outputting audio on the device
        guard hooks.isDeviceRunningSomewhere(deviceID) else { return }
        guard !hooks.isDeviceMuted(deviceID) else { return }
        guard let currentVolume = hooks.getVirtualMainVolume(deviceID) else { return }
        guard currentVolume > 0.08 else { return }

        let targetVolume = max(minDuckVolume, min(currentVolume * duckFactor, currentVolume - 0.05))
        if hooks.setVirtualMainVolume(targetVolume, deviceID) {
            // Re-read actual quantized volume (important for BT/USB devices with discrete volume steps)
            let actualDuckedVolume = hooks.getVirtualMainVolume(deviceID) ?? targetVolume
            let saved = DuckSnapshot(
                deviceID: deviceID,
                originalVolume: currentVolume,
                duckedVolume: actualDuckedVolume
            )
            snapshot = saved
            persistSnapshot(saved)
        }
    }

    func restoreIfNeeded(synchronous: Bool = false) {
        generation &+= 1
        if synchronous, let halQueue {
            halQueue.sync {}
        }
        guard let saved = snapshot ?? pendingHalSnapshot.take() else { return }
        clearSnapshot()

        if let halQueue, !synchronous {
            halQueue.async { [weak self] in
                if let current = Self.systemGetVirtualMainVolume(saved.deviceID),
                   abs(current - saved.duckedVolume) > 0.06 {
                    return
                }
                let restored = Self.systemSetVirtualMainVolume(saved.originalVolume, on: saved.deviceID)
                if !restored {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self?.scheduleDeferredRestore(for: saved)
                        }
                    }
                }
            }
            return
        }

        // If user manually moved volume significantly during dictation, respect their new level
        if let current = hooks.getVirtualMainVolume(saved.deviceID),
           abs(current - saved.duckedVolume) > 0.06 {
            return
        }
        let restored = hooks.setVirtualMainVolume(saved.originalVolume, saved.deviceID)
        // Always clear snapshot after attempting restore so a non-settable / switched device cannot
        // permanently block future ducking for the rest of the session.
        if !restored {
            scheduleDeferredRestore(for: saved)
        }
    }

    private func scheduleDeferredRestore(for saved: DuckSnapshot) {
        retryRestoreTask?.cancel()
        retryRestoreTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.retryDelayNanoseconds)
            guard !Task.isCancelled, self.snapshot == nil else { return }
            if let halQueue = self.halQueue {
                halQueue.async {
                    if let current = Self.systemGetVirtualMainVolume(saved.deviceID),
                       abs(current - saved.duckedVolume) > 0.06 {
                        return
                    }
                    _ = Self.systemSetVirtualMainVolume(saved.originalVolume, on: saved.deviceID)
                }
            } else {
                if let current = self.hooks.getVirtualMainVolume(saved.deviceID),
                   abs(current - saved.duckedVolume) > 0.06 {
                    self.retryRestoreTask = nil
                    return
                }
                _ = self.hooks.setVirtualMainVolume(saved.originalVolume, saved.deviceID)
            }
            self.retryRestoreTask = nil
        }
    }

    func setPendingHalSnapshotForTesting(deviceID: AudioDeviceID, originalVolume: Float32, duckedVolume: Float32) {
        pendingHalSnapshot.set(DuckSnapshot(deviceID: deviceID, originalVolume: originalVolume, duckedVolume: duckedVolume))
    }

    private func restorePersistedSnapshotIfNeeded() {
        guard let data = defaults.data(forKey: Self.persistedSnapshotKey),
              let saved = try? JSONDecoder().decode(DuckSnapshot.self, from: data) else {
            return
        }
        snapshot = saved
        restoreIfNeeded(synchronous: true)
        // Always clear crash-recovery marker after startup attempt
        clearSnapshot()
    }

    private func persistSnapshot(_ saved: DuckSnapshot) {
        if let data = try? JSONEncoder().encode(saved) {
            defaults.set(data, forKey: Self.persistedSnapshotKey)
        }
    }

    private func clearSnapshot() {
        snapshot = nil
        defaults.removeObject(forKey: Self.persistedSnapshotKey)
    }

    // MARK: - CoreAudio Helpers

    private nonisolated static func systemDefaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private nonisolated static func systemIsDeviceRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    private nonisolated static func systemIsDeviceMuted(_ deviceID: AudioDeviceID) -> Bool {
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr && muted != 0
    }

    private nonisolated static func systemGetVirtualMainVolume(_ deviceID: AudioDeviceID) -> Float32? {
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        guard status == noErr else { return nil }
        return volume
    }

    private nonisolated static func systemSetVirtualMainVolume(_ volume: Float32, on deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var isSettable: DarwinBoolean = false
        let settableStatus = AudioObjectIsPropertySettable(deviceID, &address, &isSettable)
        guard settableStatus == noErr, isSettable.boolValue else { return false }

        var clamped = max(0.0, min(1.0, volume))
        let size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &clamped)
        return status == noErr
    }
}
