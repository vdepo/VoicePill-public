import ApplicationServices
import Testing
@testable import VoicePill

@Test func insertionTargetIdentity() {
    let a = AXUIElementCreateApplication(100), b = AXUIElementCreateApplication(101)
    func target(_ pid: pid_t = 100, field: AXUIElement? = a, window: AXUIElement? = a, secure: Bool = false) -> InsertionTarget {
        InsertionTarget(pid: pid, window: window, field: field, role: "AXTextField", secure: secure)
    }
    #expect(target().compare(target()) == .pending)
    #expect(target().compare(target(101)) == .changed)
    #expect(target().compare(target(field: b)) == .changed)
    #expect(target().compare(target(window: b)) == .changed)
    #expect(target().compare(target(window: nil)) == .changed)
    #expect(target().compare(target(field: nil)) == .unavailable)
    #expect(target().compare(target(secure: true)) == .protected)
    #expect(target(secure: true).compare(target()) == .protected)
}
