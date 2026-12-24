import Foundation
import ObjectiveC

protocol KeyboardBacklightControlling: AnyObject {
    func captureAndTurnOff()
    func restore()
}

final class CoreBrightnessBacklightService: KeyboardBacklightControlling {
    private struct Snapshot {
        let keyboardID: UInt64
        let brightness: Float
        let autoBrightnessEnabled: Bool?
    }

    private typealias CopyIDsIMP = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
    private typealias GetBrightnessIMP = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetBrightnessIMP = @convention(c) (AnyObject, Selector, Float, UInt64) -> ObjCBool
    private typealias GetAutoIMP = @convention(c) (AnyObject, Selector, UInt64) -> ObjCBool
    private typealias SetAutoIMP = @convention(c) (AnyObject, Selector, ObjCBool, UInt64) -> ObjCBool

    private static let frameworkPath = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
    private static let loadedHandle: UnsafeMutableRawPointer? = dlopen(frameworkPath, RTLD_LAZY)

    private var client: NSObject?
    private var snapshots: [Snapshot] = []

    init() {
        _ = Self.loadedHandle
        if let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
            self.client = cls.init()
        }
    }

    func captureAndTurnOff() {
        guard snapshots.isEmpty else { return }
        guard let client else { return }

        let ids = copyKeyboardIDs(client: client)
        guard !ids.isEmpty else { return }

        var captured: [Snapshot] = []
        for id in ids {
            guard let brightness = getBrightness(client: client, keyboardID: id) else { continue }
            let autoEnabled = isAutoBrightnessEnabled(client: client, keyboardID: id)
            captured.append(
                Snapshot(
                    keyboardID: id,
                    brightness: brightness,
                    autoBrightnessEnabled: autoEnabled
                )
            )
            if autoEnabled == true {
                setAutoBrightness(client: client, enabled: false, keyboardID: id)
            }
            setBrightness(client: client, brightness: 0.0, keyboardID: id)
        }
        snapshots = captured
    }

    func restore() {
        guard !snapshots.isEmpty, let client else {
            snapshots.removeAll()
            return
        }
        let toRestore = snapshots
        snapshots.removeAll()

        for snapshot in toRestore {
            setBrightness(client: client, brightness: snapshot.brightness, keyboardID: snapshot.keyboardID)
            if let autoEnabled = snapshot.autoBrightnessEnabled {
                setAutoBrightness(client: client, enabled: autoEnabled, keyboardID: snapshot.keyboardID)
            }
        }
    }

    private func copyKeyboardIDs(client: NSObject) -> [UInt64] {
        let sel = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else {
            return []
        }
        let fn = unsafeBitCast(imp, to: CopyIDsIMP.self)
        guard let unmanaged = fn(client, sel) else { return [] }
        let array = unmanaged.takeRetainedValue()
        return array.compactMap { ($0 as? NSNumber)?.uint64Value }
    }

    private func getBrightness(client: NSObject, keyboardID: UInt64) -> Float? {
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else {
            return nil
        }
        let fn = unsafeBitCast(imp, to: GetBrightnessIMP.self)
        let value = fn(client, sel, keyboardID)
        return value.isFinite ? max(0.0, min(1.0, value)) : nil
    }

    @discardableResult
    private func setBrightness(client: NSObject, brightness: Float, keyboardID: UInt64) -> Bool {
        let sel = NSSelectorFromString("setBrightness:forKeyboard:")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else {
            return false
        }
        let fn = unsafeBitCast(imp, to: SetBrightnessIMP.self)
        return fn(client, sel, max(0.0, min(1.0, brightness)), keyboardID).boolValue
    }

    private func isAutoBrightnessEnabled(client: NSObject, keyboardID: UInt64) -> Bool? {
        let sel = NSSelectorFromString("isAutoBrightnessEnabledForKeyboard:")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else {
            return nil
        }
        let fn = unsafeBitCast(imp, to: GetAutoIMP.self)
        return fn(client, sel, keyboardID).boolValue
    }

    @discardableResult
    private func setAutoBrightness(client: NSObject, enabled: Bool, keyboardID: UInt64) -> Bool {
        let sel = NSSelectorFromString("enableAutoBrightness:forKeyboard:")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else {
            return false
        }
        let fn = unsafeBitCast(imp, to: SetAutoIMP.self)
        return fn(client, sel, ObjCBool(enabled), keyboardID).boolValue
    }
}
