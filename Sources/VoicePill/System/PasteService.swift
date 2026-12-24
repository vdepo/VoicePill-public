import AppKit
import ApplicationServices
import Carbon
import Foundation

@MainActor
final class PasteService {
    // Current-cursor delivery is explicit; a missing target on a repeat or a
    // template must never turn it into an ordinary dictation.
    enum Destination {
        case currentCursor
        case pinned(InsertionTarget)

        static func resolve(_ value: PreparedDictation, repeating: Bool, target: InsertionTarget?) -> Self? {
            if !repeating && value.templates.isEmpty { return .currentCursor }
            return target.map(Self.pinned)
        }
    }

    private enum FocusTextState {
        case editable
        case notEditable
        case unknown
    }

    struct SavedPasteboardItem {
        let entries: [(NSPasteboard.PasteboardType, Data)]
    }

    // A local receiver exercises the normal scheduling and restore path without
    // touching system focus, the general pasteboard or posting global events.
    @MainActor struct LocalReceiver {
        let pasteboard = NSPasteboard.withUniqueName()
        let validate: (InsertionTarget) -> Delivery
        let insert: (String) -> Void
        var canPostUnicode: () -> Bool = { true }
        var cursorAccess: () -> Delivery = { .pending }
    }

    private let local: LocalReceiver?
    init(local: LocalReceiver? = nil) { self.local = local }

    private var streamTask: Task<Void, Never>?
    private var pendingCommandVDownWorkItem: DispatchWorkItem?
    private var pendingCommandVUpWorkItem: DispatchWorkItem?
    private var isCommandVKeyDown = false
    private var pendingCommandVSource: CGEventSource?
    private var pendingRestoreWorkItem: DispatchWorkItem?
    private var pendingOriginalSnapshot: [SavedPasteboardItem]?
    private var pendingInjectedChangeCount: Int?

    private var destination: Destination?
    private var result: ((Delivery) -> Void)?
    private var sentAny = false

    private func finish(_ status: Delivery) {
        let callback = result
        destination = nil
        result = nil
        callback?(status)
    }

    private func validTarget() -> Bool {
        let status: Delivery
        switch destination {
        case .currentCursor:
            if let local { status = local.cursorAccess() }
            else if !AXIsProcessTrusted() { status = .accessRequired }
            else { status = IsSecureEventInputEnabled() ? .protected : .pending }
        case .pinned(let target):
            status = local?.validate(target) ?? target.validate()
        case nil:
            status = .unavailable
        }
        if status != .pending { finish(sentAny ? .interrupted : status); return false }
        return true
    }

    func waitUntilFinished() async {
        await streamTask?.value
    }

    func cancelStreaming() {
        streamTask?.cancel()
        streamTask = nil
        pendingCommandVDownWorkItem?.cancel()
        pendingCommandVDownWorkItem = nil
        pendingCommandVUpWorkItem?.cancel()
        pendingCommandVUpWorkItem = nil
        postCommandVKeyUpIfNeeded()
        if result != nil { finish(sentAny ? .interrupted : .changed) }
    }

    @discardableResult
    func canStreamIncrementally() -> Bool {
        detectFocusedTextState() != .notEditable
    }

    func typeIncrementalChunk(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        Self.typeUnicodeChunk(chunk)
    }

    func paste(text: String, smooth: Bool = true, target: InsertionTarget, completion: @escaping (Delivery) -> Void) -> UInt64 {
        paste(text: text, smooth: smooth, destination: .pinned(target), completion: completion)
    }

    func paste(text: String, smooth: Bool, destination: Destination, completion: @escaping (Delivery) -> Void) -> UInt64 {
        guard !text.isEmpty else { completion(.unavailable); return 0 }
        cancelStreaming()

        self.destination = destination
        result = completion
        sentAny = false
        guard validTarget() else { return 0 }
        // A validated editor uses the app-scoped focus, not a second, possibly
        // unrelated system-wide element. Preserve the existing unknown AX route.
        let pid: pid_t?
        switch destination {
        case .currentCursor:
            pid = nil // macOS routes each event to the current first responder
        case .pinned(let target):
            if local == nil && !target.editor && detectFocusedTextState() == .notEditable {
                finish(.unavailable)
                return 0
            }
            pid = target.pid
        }

        // Swift treats CRLF as a single Character. Checking "\r" and "\n"
        // separately misses it. Never synthesize Return, Tab or other controls.
        if smooth, !text.contains(where: \.isNewline),
           !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return startSmoothStream(text: text, pid: pid)
        }
        return pasteViaClipboardAndRestore(text: text, pasteboard: local?.pasteboard ?? .general)
    }

    private func pasteViaClipboardAndRestore(text: String, pasteboard: NSPasteboard) -> UInt64 {
        // If a previous temporary clipboard restore is still pending and untouched,
        // keep the user's original snapshot instead of snapshotting our own previous text.
        let changeCount = pasteboard.changeCount
        let savedItems: [SavedPasteboardItem]
        if let existingOriginal = pendingOriginalSnapshot,
           let expectedCount = pendingInjectedChangeCount,
           pasteboard.changeCount == expectedCount {
            savedItems = existingOriginal
        } else {
            savedItems = snapshot(pasteboard: pasteboard)
        }
        // The previous restore must stay scheduled until this paste can actually
        // take over. AX validation can fail or a different app can copy meanwhile.
        guard validTarget() else { return 0 }
        guard pasteboard.changeCount == changeCount else {
            finish(.interrupted)
            return 0
        }
        pendingRestoreWorkItem?.cancel()
        pendingRestoreWorkItem = nil
        pendingOriginalSnapshot = nil
        pendingInjectedChangeCount = nil
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            restore(items: savedItems, to: pasteboard)
            finish(.unavailable)
            return 0
        }
        let injectedChangeCount = pasteboard.changeCount
        pendingOriginalSnapshot = savedItems
        pendingInjectedChangeCount = injectedChangeCount

        sendCommandV(using: pasteboard)

        let restoreItem = DispatchWorkItem { [weak self] in
            self?.restorePendingClipboard(on: pasteboard)
        }
        pendingRestoreWorkItem = restoreItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: restoreItem)
        // Return right after Cmd+V keyDown (25ms) + keyUp (15ms); clipboard restores asynchronously.
        return 60_000_000
    }

    /// Flush a pending restore at normal app termination, before the delay expires.
    func restorePendingClipboard() {
        guard pendingInjectedChangeCount != nil else { return }
        restorePendingClipboard(on: local?.pasteboard ?? .general)
    }

    private func restorePendingClipboard(on pasteboard: NSPasteboard) {
        pendingRestoreWorkItem?.cancel()
        pendingRestoreWorkItem = nil
        let original = pendingOriginalSnapshot
        let expected = pendingInjectedChangeCount
        pendingOriginalSnapshot = nil
        pendingInjectedChangeCount = nil
        guard let original, let expected, pasteboard.changeCount == expected else { return }
        restore(items: original, to: pasteboard)
    }

    /// Splits text into ChatGPT-style streaming word chunks with adaptive pacing so total duration stays <= ~1.0s.
    nonisolated static func makeStreamPlan(for text: String) -> (chunks: [String], intervalNanoseconds: UInt64) {
        // Split into word tokens keeping trailing whitespace attached to each word
        var words: [String] = []
        var current = ""
        var seenWhitespace = false

        for ch in text {
            if ch.isWhitespace {
                current.append(ch)
                seenWhitespace = true
            } else {
                if seenWhitespace && !current.isEmpty {
                    words.append(current)
                    current = ""
                    seenWhitespace = false
                }
                current.append(ch)
            }
        }
        if !current.isEmpty {
            words.append(current)
        }

        guard words.count > 1 else {
            return (words.isEmpty ? [text] : words, 0)
        }

        // Group words for longer dictations so total animation never drags beyond ~0.95s
        let wordsPerChunk: Int
        if words.count <= 22 {
            wordsPerChunk = 1
        } else if words.count <= 55 {
            wordsPerChunk = 2
        } else {
            // 67 intervals at the 14 ms floor fit in 950 ms. A fixed
            // three-word batch otherwise adds seconds to long dictations.
            wordsPerChunk = max(3, (words.count + 67) / 68)
        }

        var chunks: [String] = []
        chunks.reserveCapacity((words.count + wordsPerChunk - 1) / wordsPerChunk)
        var idx = 0
        while idx < words.count {
            let end = min(idx + wordsPerChunk, words.count)
            chunks.append(words[idx..<end].joined())
            idx = end
        }

        // Target ~28ms/chunk for short phrases, shrinking smoothly to cap total time at ~950ms
        let maxTotalMs = 950.0
        let idealStepMs = 28.0
        let steps = max(1, chunks.count - 1)
        let stepMs = min(idealStepMs, max(14.0, maxTotalMs / Double(steps)))
        let intervalNs = UInt64(stepMs * 1_000_000)

        return (chunks, intervalNs)
    }

    private func startSmoothStream(text: String, pid: pid_t?) -> UInt64 {
        let plan = Self.makeStreamPlan(for: text)
        streamTask = Task { [weak self] in
            // Tiny initial pause so modifier keys from hotkey release settle cleanly
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard !Task.isCancelled, let self else { return }
            let source = self.local == nil ? CGEventSource(stateID: .privateState) : nil
            let validationIntervalNs: UInt64 = 120_000_000
            var lastValidationNs: UInt64 = 0
            var lastFrontmostPID: pid_t?
            var didValidateFirst = false
            for (index, chunk) in plan.chunks.enumerated() {
                // A long word can require several events. For local test receivers validate
                // every packet; for live system delivery throttle AX checks to ~120ms or PID switch.
                for (part, units) in Self.splitUTF16Chunks(chunk).enumerated() {
                    if part > 0 { await Task.yield() }
                    guard !Task.isCancelled else { return }
                    let shouldValidate: Bool
                    if self.local != nil || !didValidateFirst {
                        shouldValidate = true
                    } else {
                        let now = DispatchTime.now().uptimeNanoseconds
                        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                        shouldValidate = (frontmostPID != lastFrontmostPID) || (now &- lastValidationNs >= validationIntervalNs)
                    }
                    if shouldValidate {
                        guard self.validTarget() else { return }
                        didValidateFirst = true
                        lastValidationNs = DispatchTime.now().uptimeNanoseconds
                        lastFrontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    }
                    let posted: Bool
                    if let local = self.local {
                        posted = local.canPostUnicode()
                    } else {
                        posted = Self.postUnicode(units, source: source, pid: pid)
                    }
                    guard posted else {
                        self.finish(self.sentAny ? .interrupted : .unavailable)
                        return
                    }
                    self.sentAny = true
                    self.local?.insert(String(decoding: units, as: UTF16.self))
                    guard !Task.isCancelled else { return }
                }
                if index + 1 < plan.chunks.count && plan.intervalNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: plan.intervalNanoseconds)
                }
            }
            self.streamTask = nil
            self.finish(.sent)
        }
        return 20_000_000
    }

    nonisolated static func splitUTF16Chunks(_ chunk: String, maxUnitsPerEvent: Int = 16) -> [[UInt16]] {
        let utf16 = Array(chunk.utf16)
        guard !utf16.isEmpty else { return [] }

        let limit = max(1, maxUnitsPerEvent)
        let string = chunk as NSString
        var chunks: [[UInt16]] = []
        var offset = 0
        while offset < utf16.count {
            var end = min(offset + limit, utf16.count)
            // Keep a combining sequence/emoji together when it fits in one
            // packet. Oversized graphemes still need scalar-safe splitting.
            if end < utf16.count {
                let boundary = string.rangeOfComposedCharacterSequence(at: end).location
                if boundary > offset { end = boundary }
            }
            if end < utf16.count && UTF16.isLeadSurrogate(utf16[end - 1]) {
                end -= 1
                if end == offset {
                    end = min(offset + 2, utf16.count)
                }
            }
            chunks.append(Array(utf16[offset..<end]))
            offset = end
        }
        return chunks
    }

    private nonisolated static func typeUnicodeChunk(_ chunk: String) {
        let source = CGEventSource(stateID: .privateState)
        for units in splitUTF16Chunks(chunk) {
            guard postUnicode(units, source: source, pid: nil) else { break }
        }
    }

    private nonisolated static func postUnicode(_ units: [UInt16], source: CGEventSource?, pid: pid_t?) -> Bool {
        // Prepare the pair before posting either half. A failed allocation is
        // not success, and retrying an already started stream risks duplicates.
        guard let source,
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            if let pid { event.postToPid(pid) }
            else { event.post(tap: .cgSessionEventTap) }
        }
        return true
    }

    private func detectFocusedTextState() -> FocusTextState {
        guard AXIsProcessTrusted() else {
            return .notEditable
        }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.05)
        var focusedRef: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )

        // Note: Electron / Chromium apps (including full-screen Antigravity) often return .noValue
        // when AXManualAccessibility is not enabled — treat as .unknown so Cmd+V is still sent!
        guard focusErr == .success,
              let element = Self.asAXUIElement(focusedRef) else {
            return .unknown
        }
        AXUIElementSetMessagingTimeout(element, 0.05)

        // 0. Reject disabled controls and definitely non-editable native controls first
        // (controls like AXCheckBox/AXSlider/AXPopUpButton have settable kAXValueAttribute).
        var enabledRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledRef) == .success,
           let isEnabled = enabledRef as? Bool, !isEnabled {
            return .notEditable
        }

        var roleRef: CFTypeRef?
        let role: String? = (AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success)
            ? (roleRef as? String)
            : nil

        let definitelyNonEditableRoles: Set<String> = [
            kAXButtonRole as String,
            kAXMenuRole as String,
            kAXMenuBarRole as String,
            kAXMenuItemRole as String,
            kAXToolbarRole as String,
            kAXCheckBoxRole as String,
            kAXRadioButtonRole as String,
            kAXPopUpButtonRole as String,
            kAXSliderRole as String,
            kAXTabGroupRole as String,
            "AXDockItem",
        ]
        if let role, definitelyNonEditableRoles.contains(role) {
            return .notEditable
        }

        // 1. Direct editability checks (most reliable across native & Electron/WebKit apps)
        var isValueSettable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &isValueSettable) == .success,
           isValueSettable.boolValue {
            return .editable
        }

        var isSelectedTextSettable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &isSelectedTextSettable) == .success,
           isSelectedTextSettable.boolValue {
            return .editable
        }

        var editableRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editableRef) == .success,
           let isEditable = editableRef as? Bool, isEditable {
            return .editable
        }

        // 2. Role-based fallback
        guard let role else {
            return .unknown
        }

        let editableRoles: Set<String> = [
            kAXTextFieldRole as String,
            kAXTextAreaRole as String,
            kAXComboBoxRole as String,
            "AXSearchField",
        ]
        if editableRoles.contains(role) {
            return .editable
        }

        return .unknown
    }

    private static let maxBinaryBlobBytes = 2 * 1024 * 1024
    private static let maxTotalSnapshotBytes = 8 * 1024 * 1024
    private static let lightweightPasteboardTypes: Set<NSPasteboard.PasteboardType> = [
        .string, .rtf, .rtfd, .html, .fileURL, .URL
    ]

    func snapshot(pasteboard: NSPasteboard) -> [SavedPasteboardItem] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        var totalBytes = 0
        let captured: [SavedPasteboardItem] = items.compactMap { item in
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard totalBytes < Self.maxTotalSnapshotBytes else { break }
                guard let data = item.data(forType: type) else { continue }
                let isTextLike = Self.lightweightPasteboardTypes.contains(type)
                if !isTextLike && data.count > Self.maxBinaryBlobBytes {
                    continue
                }
                if totalBytes + data.count > Self.maxTotalSnapshotBytes && !isTextLike {
                    continue
                }
                entries.append((type, data))
                totalBytes += data.count
            }
            return entries.isEmpty ? nil : SavedPasteboardItem(entries: entries)
        }
        if captured.isEmpty && items.contains(where: { !$0.types.isEmpty }) {
            return [SavedPasteboardItem(entries: [])]
        }
        return captured
    }

    func restore(items: [SavedPasteboardItem], to pasteboard: NSPasteboard) {
        if items.isEmpty {
            pasteboard.clearContents()
            return
        }

        let restored: [NSPasteboardItem] = items.compactMap { saved in
            guard !saved.entries.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in saved.entries {
                item.setData(data, forType: type)
            }
            return item
        }
        guard !restored.isEmpty else {
            NSLog("[VoicePill] PasteService: skipped clearing pasteboard because no item data could be captured")
            return
        }
        pasteboard.clearContents()
        let ok = pasteboard.writeObjects(restored)
        if !ok {
            NSLog("[VoicePill] PasteService: failed to restore %d pasteboard items", restored.count)
        }
    }

    private func sendCommandV(using pasteboard: NSPasteboard) {
        pendingCommandVDownWorkItem?.cancel()
        pendingCommandVDownWorkItem = nil
        pendingCommandVUpWorkItem?.cancel()
        pendingCommandVUpWorkItem = nil
        postCommandVKeyUpIfNeeded()

        // Small delay after pasteboard write + separate keyDown/keyUp for reliable paste in Electron/Chromium
        let downItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingCommandVDownWorkItem = nil
            guard self.validTarget() else { return }
            guard self.pendingInjectedChangeCount == pasteboard.changeCount else {
                self.finish(.interrupted)
                return
            }
            if let local = self.local {
                guard let text = pasteboard.string(forType: .string) else { self.finish(.unavailable); return }
                local.insert(text)
                self.sentAny = true
                self.finish(.sent)
                return
            }
            let source = CGEventSource(stateID: .privateState)
            self.postCommandVKeyDown(source: source)
            self.sentAny = self.isCommandVKeyDown
            self.finish(self.sentAny ? .sent : .unavailable)

            let upItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingCommandVUpWorkItem = nil
                self.postCommandVKeyUpIfNeeded()
            }
            self.pendingCommandVUpWorkItem = upItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: upItem)
        }
        pendingCommandVDownWorkItem = downItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: downItem)
    }

    private func postCommandVKeyDown(source: CGEventSource?) {
        let keyCode = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) else {
            return
        }
        keyDown.flags = .maskCommand
        keyDown.post(tap: .cgSessionEventTap)
        pendingCommandVSource = source
        isCommandVKeyDown = true
    }

    private func postCommandVKeyUpIfNeeded() {
        guard isCommandVKeyDown else { return }
        isCommandVKeyDown = false
        let source = pendingCommandVSource ?? CGEventSource(stateID: .privateState)
        pendingCommandVSource = nil
        let keyCode = CGKeyCode(kVK_ANSI_V)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyUp?.flags = .maskCommand
        keyUp?.post(tap: .cgSessionEventTap)
    }

    nonisolated static func asAXUIElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return (ref as! AXUIElement)
    }

    nonisolated static func asAXValue(_ ref: CFTypeRef?) -> AXValue? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else {
            return nil
        }
        return (ref as! AXValue)
    }

    nonisolated static func slicePrecedingCharacters(
        in fullText: String,
        utf16Location: Int,
        maxCount: Int
    ) -> String? {
        guard maxCount > 0, !fullText.isEmpty else { return nil }
        let nsText = fullText as NSString
        let location = min(utf16Location, nsText.length)
        guard location > 0 else { return nil }

        var rawStart = max(0, location - maxCount)
        // Align start onto a composed character boundary so surrogate pairs / emojis aren't split into U+FFFD
        if rawStart > 0 && rawStart < location {
            let composed = nsText.rangeOfComposedCharacterSequence(at: rawStart)
            if composed.location < rawStart {
                let afterComposed = composed.location + composed.length
                rawStart = min(afterComposed, location)
            }
        }
        guard rawStart < location else {
            // Single composed character (e.g. emoji/flag) wider than maxCount right before cursor: return it whole
            let prevComposed = nsText.rangeOfComposedCharacterSequence(at: location - 1)
            return nsText.substring(with: prevComposed)
        }
        return nsText.substring(with: NSRange(location: rawStart, length: location - rawStart))
    }

    /// Читает до `maxCount` символов непосредственно перед курсором в активном текстовом поле.
    /// Возвращает `nil`, если Accessibility недоступен или приложение (например, Electron) не отдаёт значение.
    func readPrecedingCharacters(maxCount: Int = 2) -> String? {
        guard maxCount > 0, AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let element = Self.asAXUIElement(focusedRef) else {
            return nil
        }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeValue = Self.asAXValue(rangeRef) else {
            return nil
        }

        var cfRange = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rangeValue, .cfRange, &cfRange), cfRange.location > 0 else {
            return nil
        }

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let fullText = valueRef as? String, !fullText.isEmpty else {
            return nil
        }

        return Self.slicePrecedingCharacters(in: fullText, utf16Location: cfRange.location, maxCount: maxCount)
    }
}
