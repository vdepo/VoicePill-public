import CoreAudio
import Foundation

enum DictationInputPolicy {
    static func isAirPods(_ label: String) -> Bool {
        label.lowercased().filter(\.isLetter).contains("airpods")
    }

    static func pinnedMicrophone(inputs: [AudioInputDevice], output: AudioDeviceID?,
                                 label: (AudioDeviceID) -> String, model: (AudioDeviceID) -> String,
                                 builtIn: (AudioDeviceID) -> Bool) -> AudioInputDevice? {
        let headset = inputs.contains { isAirPods($0.name) || isAirPods(model($0.id)) }
            || output.map { isAirPods(label($0)) || isAirPods(model($0)) } == true
        return headset ? inputs.first { builtIn($0.id) } : nil
    }

    /// The native default may be a private Core Audio aggregate, not a physical input.
    static func needsSwitch(desired: AudioDeviceID, initial: AudioDeviceID?,
                            system: AudioDeviceID?, inputs: [AudioInputDevice]) -> Bool {
        !routeMatches(desired: desired, actual: initial, system: system, inputs: inputs)
    }

    /// A private aggregate can stand in for the current system default only.
    static func routeMatches(desired: AudioDeviceID, actual: AudioDeviceID?,
                             system: AudioDeviceID?, inputs: [AudioInputDevice]) -> Bool {
        if actual == desired { return true }
        return desired == system && !inputs.contains { $0.id == actual }
    }

    static func missingAudio(active: UInt64, expected: UInt64, received: UInt64) -> Bool {
        active != 0 && active == expected && received != expected
    }
}
