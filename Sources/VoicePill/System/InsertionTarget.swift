import AppKit
import Carbon

enum Delivery: Equatable {
    case pending, sent, copied, changed, interrupted, protected, unavailable, accessRequired, editorUnavailable
    var notice: String? {
        switch self {
        case .changed: return "Окно или поле изменилось. Повтори вставку."
        case .protected: return "Защищённое поле"
        case .interrupted: return "Ввод прерван. При повторе возможен дубль."
        case .unavailable: return "Поле недоступно. Если фраза есть в истории, скопируй её оттуда."
        case .accessRequired: return "Для вставки нужен универсальный доступ. Проверь разрешения VoicePill."
        case .editorUnavailable: return "Не удалось подтвердить поле ввода. Щёлкни в редакторе и повтори вставку."
        default: return nil
        }
    }
}

struct InsertionTarget: @unchecked Sendable {
    let pid: pid_t
    let window: AXUIElement?
    let field: AXUIElement?
    let role: String?
    let secure: Bool
    private(set) var editor = false

    static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    static func capture(_ pid: pid_t, starting: Bool = false) -> Self {
        let app = AXUIElementCreateApplication(pid)
        if let process = NSRunningApplication(processIdentifier: pid), process.bundleIdentifier == ElectronEditor.bundleID {
            return ElectronEditor.live(app, process: process, starting: starting).capture(starting: starting)
        }
        AXUIElementSetMessagingTimeout(app, 0.06)
        let field = PasteService.asAXUIElement(attribute(app, kAXFocusedUIElementAttribute))
        let window = PasteService.asAXUIElement(attribute(app, kAXFocusedWindowAttribute))
        if let field { AXUIElementSetMessagingTimeout(field, 0.06) }
        let role = field.flatMap { attribute($0, kAXRoleAttribute) as? String }
        let subrole = field.flatMap { attribute($0, kAXSubroleAttribute) as? String }
        return Self(pid: pid, window: window, field: field, role: role,
                    secure: IsSecureEventInputEnabled() || subrole == "AXSecureTextField" || role == "AXSecureTextField")
    }

    func compare(_ other: Self) -> Delivery {
        if secure || other.secure { return .protected }
        guard pid == other.pid else { return .changed }
        guard editor == other.editor else { return .changed }
        if editor && (window == nil || field == nil || other.window == nil || other.field == nil) {
            return .editorUnavailable
        }
        guard let field, let current = other.field, let role, role == other.role else { return .unavailable }
        guard CFEqual(field, current) else { return .changed }
        if let window {
            guard let now = other.window, CFEqual(window, now) else { return .changed }
        }
        return .pending
    }

    @MainActor func validate() -> Delivery {
        guard AXIsProcessTrusted() else { return .accessRequired }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .changed }
        let current = Self.capture(pid)
        // AX reads can block while the frontmost app changes. Never dispatch
        // based only on the process that was active before those reads.
        guard AXIsProcessTrusted() else { return .accessRequired }
        guard !IsSecureEventInputEnabled() else { return .protected }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .changed }
        return compare(current)
    }
}

extension InsertionTarget {
    func selectionRange() -> CFRange? {
        guard let field, let value = PasteService.asAXValue(Self.attribute(field, kAXSelectedTextRangeAttribute)) else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return range
    }

    func string(in range: CFRange) -> String? {
        var copy = range
        guard let field, !secure, let value = AXValueCreate(.cfRange, &copy) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString, value, &result) == .success else { return nil }
        return result as? String
    }

    /// Optional two-character spacing hint. This never requires an AX window,
    /// verifies an editor identity, activates accessibility or reads a full value.
    @MainActor static func cursorPrefix() -> String? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.025) == .success,
              let field = PasteService.asAXUIElement(attribute(app, kAXFocusedUIElementAttribute)),
              AXUIElementSetMessagingTimeout(field, 0.025) == .success,
              attribute(field, kAXRoleAttribute) as? String != "AXSecureTextField",
              attribute(field, kAXSubroleAttribute) as? String != "AXSecureTextField",
              !IsSecureEventInputEnabled() else { return nil }
        return Self(pid: pid, window: nil, field: field, role: nil, secure: false).preceding()
    }

    func preceding() -> String? {
        guard let end = selectionRange()?.location, end > 0 else { return nil }
        let length = min(2, end)
        return string(in: CFRange(location: end - length, length: length))
    }
}
