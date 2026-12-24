import AppKit
import Carbon

/// Only for the Electron desktop host. No document text, selection, tree walk,
/// system-wide AX setting or delayed rebind after dictation is permitted here.
struct ElectronEditor {
    static let bundleID = "com.openai.codex"
    static let request = "AXManualAccessibility"
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    let app: AXUIElement
    let pid: pid_t
    let activeBundle: () -> String?
    let trusted: () -> Bool
    let secureInput: () -> Bool
    let owner: (AXUIElement) -> pid_t?
    let read: (AXUIElement, String) throws -> CFTypeRef?
    let requestEditor: () -> Void
    let inBudget: () -> Bool
    let settle: () -> Void

    private enum Failure: Error { case unreadable }

    static func live(_ app: AXUIElement, process: NSRunningApplication, starting: Bool) -> Self {
        let pid = process.processIdentifier
        let deadline = ProcessInfo.processInfo.systemUptime + (starting ? 0.16 : 0.08)
        func withinBudget() -> Bool { ProcessInfo.processInfo.systemUptime < deadline }
        func bound(_ element: AXUIElement) -> Bool {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            return AXUIElementSetMessagingTimeout(element, Float(min(0.06, remaining))) == .success
        }
        return Self(app: app, pid: pid, activeBundle: {
            process.isActive && !process.isTerminated ? process.bundleIdentifier : nil
        }, trusted: { AXIsProcessTrusted() }, secureInput: { IsSecureEventInputEnabled() }, owner: {
            var owner: pid_t = 0
            return AXUIElementGetPid($0, &owner) == .success ? owner : nil
        }, read: { element, key in
            guard bound(element) else { throw Failure.unreadable }
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(element, key as CFString, &value) {
            case .success: return value
            case .attributeUnsupported, .noValue: return nil
            default: throw Failure.unreadable
            }
        }, requestEditor: {
            guard bound(app) else { return }
            // Electron's documented third-party assistive technology switch.
            // A successful request alone is never permission to send keystrokes.
            _ = AXUIElementSetAttributeValue(app, request as CFString, kCFBooleanTrue)
        }, inBudget: withinBudget, settle: {
            if !Thread.isMainThread, deadline - ProcessInfo.processInfo.systemUptime > 0.035 {
                Thread.sleep(forTimeInterval: 0.025)
            }
        })
    }

    private var allowed: Bool {
        inBudget() && trusted() && activeBundle() == Self.bundleID && owner(app) == pid
    }

    private func element(_ object: AXUIElement, _ key: String) throws -> AXUIElement? {
        guard let value = try read(object, key) else { return nil }
        guard let element = PasteService.asAXUIElement(value) else { throw Failure.unreadable }
        return element
    }

    func capture(starting: Bool) -> InsertionTarget {
        func blocked(_ secure: Bool = false) -> InsertionTarget {
            InsertionTarget(pid: pid, window: nil, field: nil, role: nil, secure: secure, editor: true)
        }
        guard !secureInput() else { return blocked(true) }
        do {
            guard allowed, let window = try element(app, kAXFocusedWindowAttribute),
                  owner(window) == pid else { return blocked() }
            var field = try element(app, kAXFocusedUIElementAttribute)
            if starting, field == nil {
                // App AXRole can initialize Chromium's native accessibility path.
                // Only bootstrap while acquiring the original target, never on a
                // subsequent validation or on behalf of another app/window.
                _ = try read(app, kAXRoleAttribute)
                guard allowed, !secureInput(),
                      let sameWindow = try element(app, kAXFocusedWindowAttribute),
                      CFEqual(window, sameWindow) else { return blocked(secureInput()) }
                field = try element(app, kAXFocusedUIElementAttribute)
                if field == nil {
                    guard allowed, !secureInput() else { return blocked(secureInput()) }
                    requestEditor()
                    settle()
                    guard allowed, !secureInput(),
                          let current = try element(app, kAXFocusedWindowAttribute),
                          CFEqual(window, current) else { return blocked(secureInput()) }
                    field = try element(app, kAXFocusedUIElementAttribute)
                }
            }
            guard let field, owner(field) == pid else { return blocked() }
            let role = try read(field, kAXRoleAttribute) as? String
            let subrole = try read(field, kAXSubroleAttribute) as? String
            if secureInput() || role == "AXSecureTextField" || subrole == "AXSecureTextField" {
                return blocked(true)
            }
            guard let role, let parent = try element(field, kAXWindowAttribute),
                  CFEqual(window, parent),
                  try read(field, kAXEnabledAttribute) as? Bool != false else { return blocked() }
            let editable = try read(field, "AXEditable") as? Bool
            let focused = try read(field, kAXFocusedAttribute) as? Bool
            let webEditor = (role == "AXGroup" || role == "AXWebArea") && editable == true && focused == true
            guard (Self.textRoles.contains(role) || webEditor), editable != false, focused != false,
                  let finalWindow = try element(app, kAXFocusedWindowAttribute), CFEqual(window, finalWindow),
                  let finalField = try element(app, kAXFocusedUIElementAttribute), CFEqual(field, finalField),
                  allowed, !secureInput() else { return blocked(secureInput()) }
            return InsertionTarget(pid: pid, window: window, field: field, role: role, secure: false, editor: true)
        } catch {
            // A timeout/error is not an unsupported optional attribute.
            return blocked(secureInput())
        }
    }
}
