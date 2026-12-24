import AppKit
import ApplicationServices
import Foundation

enum KeyboardLockStartResult: Equatable {
    case locked
    case alreadyLocked
    case permissionRequired
}

protocol KeyboardEventTapHandle: AnyObject {
    func invalidate()
}

private final class SystemKeyboardEventTapHandle: KeyboardEventTapHandle {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    init?(mask: CGEventMask) {
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let userInfo {
                    let handle = Unmanaged<SystemKeyboardEventTapHandle>
                        .fromOpaque(userInfo)
                        .takeUnretainedValue()
                    handle.reenableIfNeeded()
                }
                return Unmanaged.passUnretained(event)
            }

            if KeyboardLockService.shouldSwallow(eventType: type) {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        ) else {
            return nil
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        self.runLoopSource = source
    }

    private func reenableIfNeeded() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func invalidate() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
    }

    deinit {
        invalidate()
    }
}

final class KeyboardLockService {
    static let systemDefinedEventRawValue: UInt32 = 14

    static let interceptedEventMask: CGEventMask = {
        let keyDown = CGEventMask(1) << CGEventType.keyDown.rawValue
        let keyUp = CGEventMask(1) << CGEventType.keyUp.rawValue
        let flagsChanged = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        let systemDefined = CGEventMask(1) << systemDefinedEventRawValue
        return keyDown | keyUp | flagsChanged | systemDefined
    }()

    static func shouldSwallow(eventType: CGEventType) -> Bool {
        switch eventType {
        case .keyDown, .keyUp, .flagsChanged:
            return true
        default:
            return eventType.rawValue == systemDefinedEventRawValue
        }
    }

    private let backlight: KeyboardBacklightControlling
    private let createTap: (CGEventMask) -> KeyboardEventTapHandle?
    private var tapHandle: KeyboardEventTapHandle?

    private(set) var isLocked = false

    init(
        backlight: KeyboardBacklightControlling = CoreBrightnessBacklightService(),
        createTap: @escaping (CGEventMask) -> KeyboardEventTapHandle? = { mask in
            SystemKeyboardEventTapHandle(mask: mask)
        }
    ) {
        self.backlight = backlight
        self.createTap = createTap
    }

    deinit {
        unlock()
    }

    func lock() -> KeyboardLockStartResult {
        if isLocked {
            return .alreadyLocked
        }
        guard let handle = createTap(Self.interceptedEventMask) else {
            return .permissionRequired
        }
        tapHandle = handle
        isLocked = true
        backlight.captureAndTurnOff()
        return .locked
    }

    func unlock() {
        guard isLocked else { return }
        tapHandle?.invalidate()
        tapHandle = nil
        isLocked = false
        backlight.restore()
    }
}
