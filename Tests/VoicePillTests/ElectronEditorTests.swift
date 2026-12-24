import AppKit
import Testing
@testable import VoicePill

// Opaque handles are only compared. No test queries another process or sets AX.
private final class FakeEditor {
    enum Failure: Error { case timeout }
    let app = AXUIElementCreateApplication(4100)
    let window = AXUIElementCreateApplication(4101)
    let field = AXUIElementCreateApplication(4102)
    let other = AXUIElementCreateApplication(4103)
    var active: String? = "com.openai.codex"
    var trusted = true, secure = false, inBudget = true
    var hidden = true, revealOnRole = false, revealOnRequest = true
    var requests = 0, waits = 0
    var swappedWindow = false, swappedField = false, foreignWindow = false, foreignField = false
    var missingWindow = false, mismatchedParent = false
    var role = "AXTextArea", subrole: String?
    var editable: Bool?, focused: Bool?, enabled = true
    var failure: String?
    var onRoleRead: (() -> Void)?
    var afterRequest: (() -> Void)?
    var attributes: Set<String> = []

    func capture(starting: Bool = true) -> InsertionTarget {
        ElectronEditor(app: app, pid: 4100, activeBundle: { self.active },
                       trusted: { self.trusted }, secureInput: { self.secure }, owner: { object in
            if (self.foreignField && CFEqual(object, self.field)) ||
                (self.foreignWindow && CFEqual(object, self.window)) { return 8100 }
            return 4100
        }, read: { element, key in
            self.attributes.insert(key)
            if key == self.failure { throw Failure.timeout }
            if CFEqual(element, self.app) {
                switch key {
                case kAXRoleAttribute:
                    if self.revealOnRole { self.hidden = false }
                    return "AXApplication" as CFString
                case kAXFocusedWindowAttribute:
                    return self.missingWindow ? nil : (self.swappedWindow ? self.other : self.window)
                case kAXFocusedUIElementAttribute:
                    return self.hidden ? nil : (self.swappedField ? self.other : self.field)
                default: return nil
                }
            }
            switch key {
            case kAXWindowAttribute: return self.mismatchedParent ? self.other : self.window
            case kAXRoleAttribute: self.onRoleRead?(); return self.role as CFString
            case kAXSubroleAttribute: return self.subrole as CFString?
            case kAXEnabledAttribute: return NSNumber(value: self.enabled)
            case kAXFocusedAttribute: return self.focused.map { NSNumber(value: $0) }
            case "AXEditable": return self.editable.map { NSNumber(value: $0) }
            default: return nil
            }
        }, requestEditor: {
            self.requests += 1
            if self.revealOnRequest { self.hidden = false }
            self.afterRequest?()
        }, inBudget: { self.inBudget }, settle: { self.waits += 1 }).capture(starting: starting)
    }
}

struct ElectronEditorTests {
    @Test func noValueAtStartRevealsAndPinsTheSameEditor() {
        let ax = FakeEditor()
        let unavailable = ax.capture(starting: false)
        #expect(unavailable.field == nil && ax.requests == 0)
        let start = ax.capture()
        let current = ax.capture(starting: false)
        #expect(unavailable.compare(current) == .editorUnavailable)
        #expect(start.compare(current) == .pending)
        #expect(ax.requests == 1 && ax.waits == 1)
        ax.swappedField = true
        #expect(start.compare(ax.capture(starting: false)) == .changed)
        ax.hidden = true
        #expect(start.compare(ax.capture(starting: false)) == .editorUnavailable)
        #expect(ax.requests == 1 && ax.waits == 1)
        #expect(ax.attributes.isDisjoint(with: ["AXValue", "AXTitle", "AXSelectedText", "AXChildren"]))
    }

    @Test func existingEditorAndRoleOnlyInitializationNeverSetAnAttribute() {
        for visible in [true, false] {
            let ax = FakeEditor()
            ax.hidden = !visible
            ax.revealOnRole = true
            let start = ax.capture()
            #expect(start.compare(ax.capture(starting: false)) == .pending)
            #expect(ax.requests == 0 && ax.waits == 0)
        }
    }

    @Test func noPermissionNoWindowAndWrongBundleNeverBootstrap() {
        for change: (FakeEditor) -> Void in [
            { $0.trusted = false }, { $0.active = nil }, { $0.active = "com.openai.codex.other" },
            { $0.secure = true }, { $0.foreignWindow = true }, { $0.missingWindow = true },
            { $0.inBudget = false }, { $0.failure = kAXFocusedUIElementAttribute }
        ] {
            let ax = FakeEditor()
            change(ax)
            #expect(ax.capture().field == nil)
            #expect(ax.requests == 0)
        }
    }

    @Test func coldActivationNeverRetargetsWhenConditionsChange() {
        for change: (FakeEditor) -> Void in [
            { $0.swappedWindow = true }, { $0.active = nil }, { $0.trusted = false },
            { $0.secure = true }, { $0.inBudget = false }, { $0.foreignField = true },
            { $0.mismatchedParent = true }, { $0.failure = kAXSubroleAttribute }
        ] {
            let ax = FakeEditor()
            ax.afterRequest = { [unowned ax] in change(ax) }
            #expect(ax.capture().field == nil)
            #expect(ax.requests == 1)
        }
    }

    @Test func ambiguousDisabledAndProtectedTargetsNeverReceiveInput() {
        let ax = FakeEditor()
        ax.hidden = false
        let start = ax.capture()
        ax.subrole = "AXSecureTextField"
        #expect(start.compare(ax.capture(starting: false)) == .protected)
        ax.subrole = nil
        ax.enabled = false
        #expect(ax.capture().field == nil)
        ax.enabled = true
        for role in ["AXButton", "AXWebArea", "AXGroup", "AXStaticText"] {
            ax.role = role
            #expect(ax.capture().field == nil)
        }
        ax.role = "AXGroup"
        ax.editable = true
        #expect(ax.capture().field == nil)
        ax.focused = true
        let contentEditable = ax.capture()
        #expect(contentEditable.compare(ax.capture(starting: false)) == .pending)
        ax.focused = false
        #expect(contentEditable.compare(ax.capture(starting: false)) != .pending)
        #expect(ax.requests == 0)
    }

    @Test func focusMustStayStableThroughoutEachInspection() {
        for swapWindow in [true, false] {
            let ax = FakeEditor()
            let start = ax.capture()
            ax.onRoleRead = { [unowned ax] in
                if swapWindow { ax.swappedWindow = true } else { ax.swappedField = true }
            }
            #expect(start.compare(ax.capture(starting: false)) != .pending)
        }
    }

    @Test func unsupportedRequestStopsUntilTheNextExplicitStart() {
        let ax = FakeEditor()
        ax.revealOnRequest = false
        let first = ax.capture()
        #expect(first.field == nil && ax.requests == 1)
        ax.hidden = false
        #expect(first.compare(ax.capture(starting: false)) == .editorUnavailable)
        let retry = ax.capture()
        #expect(retry.compare(ax.capture(starting: false)) == .pending)
        #expect(ax.requests == 1)
        #expect(OverlayEvent.delivery(.editorUnavailable, repeating: false, partial: false) == .editorUnavailable)
        #expect(OverlayEvent.delivery(.accessRequired, repeating: false, partial: false) == .accessRequired)
    }
}

@MainActor
@Test func editorDeliveryRevalidatesBeforeEachChunkInAHiddenWindow() async throws {
    _ = NSApplication.shared
    let frame = NSRect(x: 0, y: 0, width: 240, height: 48)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
    let field = NSTextView(frame: frame)
    window.contentView = field
    try #require(!window.isVisible && !window.isKeyWindow)
    let ax = FakeEditor()
    let target = ax.capture()
    var changeAfterFirst = false
    let local = PasteService.LocalReceiver(validate: { original in
        original.compare(ax.capture(starting: false))
    }, insert: { chunk in
        field.textStorage?.append(NSAttributedString(string: chunk))
        if changeAfterFirst { ax.swappedField = true }
    })
    let board = local.pasteboard
    defer { board.releaseGlobally() }
    try #require(board.setString("Оригинал", forType: .string))
    let service = PasteService(local: local)
    var results = [Delivery]()
    service.paste(text: "Раз два", target: target) { results.append($0) }
    await service.waitUntilFinished()
    #expect(field.string == "Раз два")
    #expect(results == [.sent])

    changeAfterFirst = true
    service.paste(text: "Три четыре", target: target) { results.append($0) }
    await service.waitUntilFinished()
    #expect(results == [.sent, .interrupted])
    #expect(field.string == "Раз дваТри ")
    ax.swappedField = false
    ax.secure = true
    service.paste(text: "Запрещено", smooth: false, target: target) { results.append($0) }
    #expect(results == [.sent, .interrupted, .protected])
    #expect(!field.string.contains("Запрещено"))
    #expect(board.string(forType: .string) == "Оригинал")
    #expect(ax.requests == 1)
    #expect(!window.isVisible && !window.isKeyWindow)
}
