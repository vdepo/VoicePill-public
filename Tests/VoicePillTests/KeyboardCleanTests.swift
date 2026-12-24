import CoreGraphics
import Testing
@testable import VoicePill

private final class MockBacklightService: KeyboardBacklightControlling {
    var captureCount = 0
    var restoreCount = 0

    func captureAndTurnOff() {
        captureCount += 1
    }

    func restore() {
        restoreCount += 1
    }
}

private final class MockEventTapHandle: KeyboardEventTapHandle {
    var invalidateCount = 0

    func invalidate() {
        invalidateCount += 1
    }
}

@Suite("KeyboardCleanTests")
struct KeyboardCleanTests {
    @Test("Lock captures backlight and unlock restores it idempotently")
    func lockAndUnlockLifecycle() {
        let backlight = MockBacklightService()
        let tap = MockEventTapHandle()
        var receivedMask: CGEventMask = 0

        let service = KeyboardLockService(backlight: backlight) { mask in
            receivedMask = mask
            return tap
        }

        #expect(!service.isLocked)
        #expect(service.lock() == .locked)
        #expect(service.isLocked)
        #expect(receivedMask == KeyboardLockService.interceptedEventMask)
        #expect(backlight.captureCount == 1)
        #expect(backlight.restoreCount == 0)

        #expect(service.lock() == .alreadyLocked)
        #expect(backlight.captureCount == 1)

        service.unlock()
        #expect(!service.isLocked)
        #expect(tap.invalidateCount == 1)
        #expect(backlight.restoreCount == 1)

        // Idempotent second unlock
        service.unlock()
        #expect(tap.invalidateCount == 1)
        #expect(backlight.restoreCount == 1)
    }

    @Test("Permission failure does not turn off backlight or lock state")
    func permissionRequiredDoesNotTouchBacklight() {
        let backlight = MockBacklightService()
        let service = KeyboardLockService(backlight: backlight) { _ in nil }

        #expect(service.lock() == .permissionRequired)
        #expect(!service.isLocked)
        #expect(backlight.captureCount == 0)
        #expect(backlight.restoreCount == 0)
    }

    @Test("Swallows keyboard and system-defined media keys but allows mouse events")
    func eventSwallowFilter() {
        #expect(KeyboardLockService.shouldSwallow(eventType: .keyDown))
        #expect(KeyboardLockService.shouldSwallow(eventType: .keyUp))
        #expect(KeyboardLockService.shouldSwallow(eventType: .flagsChanged))

        if let sysDefined = CGEventType(rawValue: KeyboardLockService.systemDefinedEventRawValue) {
            #expect(KeyboardLockService.shouldSwallow(eventType: sysDefined))
        }

        #expect(!KeyboardLockService.shouldSwallow(eventType: .leftMouseDown))
        #expect(!KeyboardLockService.shouldSwallow(eventType: .leftMouseUp))
        #expect(!KeyboardLockService.shouldSwallow(eventType: .mouseMoved))
        #expect(!KeyboardLockService.shouldSwallow(eventType: .scrollWheel))
    }
}
