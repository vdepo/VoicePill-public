import AppKit
import Carbon.HIToolbox
import Foundation

enum HotkeyMode: String, CaseIterable, Identifiable {
    case hold
    case toggle
    case hybrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hold: return "Удержание"
        case .toggle: return "Переключение"
        case .hybrid: return "Удержание или переключение"
        }
    }
}

enum HotkeyPreset: String, CaseIterable, Identifiable {
    case optionSpace
    case controlSpace
    case fnF5
    case f5
    case rightOption

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionSpace: return "⌥ Пробел"
        case .controlSpace: return "⌃ Пробел"
        case .fnF5: return "fn F5"
        case .f5: return "F5"
        case .rightOption: return "Правый ⌥"
        }
    }

    var keyCode: UInt16 {
        switch self {
        case .optionSpace, .controlSpace: return UInt16(kVK_Space)
        case .fnF5, .f5: return UInt16(kVK_F5)
        case .rightOption: return UInt16(kVK_RightOption)
        }
    }

    var isModifierOnly: Bool {
        self == .rightOption
    }

    var requiredModifiers: NSEvent.ModifierFlags {
        switch self {
        case .optionSpace: return [.option]
        case .controlSpace: return [.control]
        case .fnF5: return [.function]
        case .f5: return []
        case .rightOption: return [.option]
        }
    }
}

enum RepeatKey: String, CaseIterable, Identifiable {
    case off
    case controlCommandShiftF6
    case controlCommandShiftF7

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Выключено"
        case .controlCommandShiftF6: return "⌃⌘⇧ F6"
        case .controlCommandShiftF7: return "⌃⌘⇧ F7"
        }
    }

    func matches(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let expectedKey: Int
        switch self {
        case .off: return false
        case .controlCommandShiftF6: expectedKey = kVK_F6
        case .controlCommandShiftF7: expectedKey = kVK_F7
        }
        let relevant = modifiers.intersection([.control, .command, .shift, .option])
        return keyCode == UInt16(expectedKey) && relevant == [.control, .command, .shift]
    }
}

final class HotkeyManager {
    var preset: HotkeyPreset = .optionSpace {
        willSet { if newValue != preset { finishHeldPress() } }
    }
    var mode: HotkeyMode = .hybrid {
        willSet { if newValue != mode { finishHeldPress() } }
    }
    var isRecordingProvider: (() -> Bool)?
    var canCancelProvider: (() -> Bool)?

    var onStartRecording: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onToggleRecording: (() -> Void)?
    var onCancelRecording: (() -> Void)?
    var repeatKey: RepeatKey = .off {
        didSet {
            if oldValue != repeatKey {
                cancelRepeatSelection()
            }
        }
    }
    var onRepeatBegin: (() -> Void)?
    var onRepeat: ((Int) -> Void)?
    var repeatPreviews: (() -> [String])?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalKeyDownMonitor: Any?
    private var globalKeyUpMonitor: Any?
    private var globalFlagsMonitor: Any?
    private var localMonitor: Any?
    private var sleepObserver: NSObjectProtocol?
    private var screenLockObserver: NSObjectProtocol?
    private var applicationSwitchObserver: NSObjectProtocol?

    var allowsSilenceAutoStop: Bool {
        mode == .toggle || (mode == .hybrid && !isHotkeyHeld)
    }

    private var isHotkeyHeld = false
    private var pressStartTime: Date?
    // Core Audio can stall the main run loop between key-down and key-up.
    // The hardware event timestamps still describe the user's actual press.
    private var pressEventTime: TimeInterval?
    private var startedByThisPress = false
    private var lastToggleUptime: TimeInterval?

    private static let holdThreshold: TimeInterval = 0.30
    private static let toggleDebounceInterval: TimeInterval = 0.18
    private static let repeatLimit = 5

    private struct RepeatPress {
        let trigger: UInt16
        let previews: [String]
        let startedAt: TimeInterval
        var selection: Int?
    }

    private var repeatPress: RepeatPress?
    private var repeatGeneration = 0
    private var consumedRepeatKeys: Set<UInt16> = []
    @MainActor private var repeatPanel: RepeatPanel?

    func start() {
        finishHeldPress()
        stop()
        installSystemInterruptionObservers()
        if installCGEventTap() {
            return
        }
        installFallbackMonitors()
    }

    func stop() {
        removeSystemInterruptionObservers()
        resetRepeatForInterruption()
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil

        if let m = globalKeyDownMonitor { NSEvent.removeMonitor(m) }
        if let m = globalKeyUpMonitor { NSEvent.removeMonitor(m) }
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalKeyDownMonitor = nil
        globalKeyUpMonitor = nil
        globalFlagsMonitor = nil
        localMonitor = nil

        isHotkeyHeld = false
        pressStartTime = nil
        pressEventTime = nil
        startedByThisPress = false
        lastToggleUptime = nil
    }

    deinit {
        stop()
    }

    private func installCGEventTap() -> Bool {
        let mask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
                return manager.handleCGEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        return true
    }

    private func installFallbackMonitors() {
        globalKeyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            _ = self?.handleNSEvent(event, canSuppress: false)
        }
        globalKeyUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyUp) { [weak self] event in
            _ = self?.handleNSEvent(event, canSuppress: false)
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            _ = self?.handleNSEvent(event, canSuppress: false)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            let consumed = self.handleNSEvent(event, canSuppress: true)
            return consumed ? nil : event
        }
    }

    // Replacing a shortcut or its monitor can lose the real key-up. Complete
    // the press under the old mode, in the same FIFO as the pending key-down.
    private func finishHeldPress() {
        guard isHotkeyHeld else { return }
        handleHotkeyUp(isRecording: isRecordingProvider?() ?? false)
    }

    private func resetHeldState() {
        isHotkeyHeld = false
        pressStartTime = nil
        pressEventTime = nil
        startedByThisPress = false
    }

    // The lock consumes releases, so abandon pending gestures without
    // dispatching another stop for the recording that AppState cancelled.
    func resetForKeyboardClean() {
        resetHeldState()
        lastToggleUptime = nil
        resetRepeatForInterruption()
    }

    func setHeldStateForTesting(isHotkeyHeld: Bool, pressStartTime: Date?, startedByThisPress: Bool) {
        self.isHotkeyHeld = isHotkeyHeld
        self.pressStartTime = pressStartTime
        self.startedByThisPress = startedByThisPress
    }

    func shouldStopRecordingOnTapDisabled(
        type: CGEventType,
        isRecording: Bool,
        now: Date = Date()
    ) -> Bool {
        guard type == .tapDisabledByTimeout else { return false }
        return shouldStopHoldRecordingOnInterruption(isRecording: isRecording, now: now)
    }

    func handleSystemInterruption(now: Date = Date()) {
        let isRecording = isRecordingProvider?() ?? false
        let shouldStop = shouldStopHoldRecordingOnInterruption(isRecording: isRecording, now: now)
        resetHeldState()
        resetRepeatForInterruption()
        guard shouldStop else { return }
        if Thread.isMainThread {
            onStopRecording?()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onStopRecording?()
            }
        }
    }

    private func shouldStopHoldRecordingOnInterruption(isRecording: Bool, now: Date) -> Bool {
        switch mode {
        case .hold:
            return startedByThisPress || (isHotkeyHeld && isRecording)
        case .hybrid:
            guard isHotkeyHeld && (startedByThisPress || isRecording),
                  let start = pressStartTime else {
                return false
            }
            return now.timeIntervalSince(start) >= Self.holdThreshold
        case .toggle:
            return false
        }
    }

    private func installSystemInterruptionObservers() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemInterruption()
        }
        screenLockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemInterruption()
        }
        applicationSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cancelRepeatSelection()
        }
    }

    private func removeSystemInterruptionObservers() {
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let screenLockObserver {
            DistributedNotificationCenter.default().removeObserver(screenLockObserver)
            self.screenLockObserver = nil
        }
        if let applicationSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(applicationSwitchObserver)
            self.applicationSwitchObserver = nil
        }
    }

    func handleTapInterruption(type: CGEventType, recovered: Bool) {
        resetRepeatForInterruption()
        // A temporary user interruption is not a release. Preserve the
        // gesture so the next real key-up can still finish a held recording.
        if type == .tapDisabledByUserInput, recovered, mode != .toggle { return }
        let recording = isRecordingProvider?() ?? false
        let stop = shouldStopRecordingOnTapDisabled(type: type, isRecording: recording)
        let cancel = !recovered && startedByThisPress && type == .tapDisabledByUserInput
            && shouldStopHoldRecordingOnInterruption(isRecording: recording, now: Date())
        resetHeldState()
        guard stop || cancel else { return }
        DispatchQueue.main.async { [weak self] in
            if cancel { self?.onCancelRecording?() }
            else { self?.onStopRecording?() }
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let tap = eventTap
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            let recovered = tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
            handleTapInterruption(type: type, recovered: recovered)
            if let tap, !recovered {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.eventTap === tap else { return }
                    self.stop()
                    self.installSystemInterruptionObservers()
                    self.installFallbackMonitors()
                }
            }
            return Unmanaged.passUnretained(event)
        }

        // Fast-path: ignore unrelated keys and modifiers before touching locks or MainActor.
        if type == .flagsChanged {
            if !preset.isModifierOnly && !isHotkeyHeld {
                return Unmanaged.passUnretained(event)
            }
        }
        let rawKeyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard let keyCode = UInt16(exactly: rawKeyCode) else {
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown || type == .keyUp {
            let isEsc = keyCode == UInt16(kVK_Escape)
            let isPresetKey = !preset.isModifierOnly && keyCode == preset.keyCode
            let repeatActive = repeatKey != .off || !consumedRepeatKeys.isEmpty || repeatPress != nil
            if !isEsc && !isPresetKey && !repeatActive {
                return Unmanaged.passUnretained(event)
            }
        }
        let flags = modifierFlags(from: event.flags)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        let consumed = processEvent(
            isKeyDown: type == .keyDown,
            isKeyUp: type == .keyUp,
            isFlagsChanged: type == .flagsChanged,
            keyCode: keyCode,
            modifiers: flags,
            isRepeat: isRepeat,
            rawCGFlags: event.flags.rawValue,
            eventTime: Double(event.timestamp) / 1_000_000_000
        )
        return consumed ? nil : Unmanaged.passUnretained(event)
    }

    @discardableResult
    private func handleNSEvent(_ event: NSEvent, canSuppress: Bool) -> Bool {
        processEvent(
            isKeyDown: event.type == .keyDown,
            isKeyUp: event.type == .keyUp,
            isFlagsChanged: event.type == .flagsChanged,
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            isRepeat: event.type == .keyDown ? event.isARepeat : false,
            rawCGFlags: event.cgEvent?.flags.rawValue,
            canSuppress: canSuppress,
            eventTime: event.timestamp
        )
    }

    static let rightOptionDeviceMask: UInt64 = 0x00000040 // NX_DEVICERALTKEYMASK

    static func isRightOptionPressed(modifiers: NSEvent.ModifierFlags, rawCGFlags: UInt64?) -> Bool {
        if let rawCGFlags {
            return (rawCGFlags & rightOptionDeviceMask) != 0
        }
        return modifiers.contains(.option)
    }

    private func modifierFlags(from cgFlags: CGEventFlags) -> NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        if cgFlags.contains(.maskSecondaryFn) { result.insert(.function) }
        return result
    }

    func processEvent(
        isKeyDown: Bool,
        isKeyUp: Bool,
        isFlagsChanged: Bool,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool,
        rawCGFlags: UInt64? = nil,
        canSuppress: Bool = true,
        eventTime: TimeInterval? = nil
    ) -> Bool {
        let isRecording = isRecordingProvider?() ?? false
        let canCancel = canCancelProvider?() ?? isRecording

        if canSuppress, (isKeyDown || isKeyUp), repeatKey != .off || !consumedRepeatKeys.isEmpty {
            let consumed = MainActor.assumeIsolated {
                handleRepeatKeyEvent(
                    isKeyDown: isKeyDown,
                    keyCode: keyCode,
                    modifiers: modifiers,
                    isRepeat: isRepeat,
                    isBusy: isRecording || canCancel || isHotkeyHeld
                )
            }
            if consumed { return true }
        }

        // Esc cancels active recording or transcription
        if isKeyDown && keyCode == UInt16(kVK_Escape) && canCancel {
            resetHeldState()
            DispatchQueue.main.async { [weak self] in
                self?.onCancelRecording?()
            }
            return true
        }

        if preset.isModifierOnly {
            guard isFlagsChanged else { return false }
            if !modifiers.contains(.option) {
                if isHotkeyHeld {
                    handleHotkeyUp(isRecording: isRecording, eventTime: eventTime)
                }
                return false
            }
            guard keyCode == preset.keyCode else { return false }
            let pressed = Self.isRightOptionPressed(modifiers: modifiers, rawCGFlags: rawCGFlags)
            if pressed && !isHotkeyHeld {
                handleHotkeyDown(isRecording: isRecording, eventTime: eventTime)
            } else if !pressed && isHotkeyHeld {
                handleHotkeyUp(isRecording: isRecording, eventTime: eventTime)
            }
            return false
        }

        if isFlagsChanged && isHotkeyHeld && !preset.requiredModifiers.isEmpty && !matchesModifiers(modifiers, for: preset) {
            handleHotkeyUp(isRecording: isRecording, eventTime: eventTime)
            return false
        }

        if isKeyDown && keyCode == preset.keyCode {
            if isRepeat {
                return isHotkeyHeld
            }
            if matchesModifiers(modifiers, for: preset) {
                if !isHotkeyHeld {
                    handleHotkeyDown(isRecording: isRecording, eventTime: eventTime)
                }
                return true
            }
        }

        if isKeyUp && keyCode == preset.keyCode && isHotkeyHeld {
            handleHotkeyUp(isRecording: isRecording, eventTime: eventTime)
            return true
        }

        return false
    }

    @MainActor
    @discardableResult
    func handleRepeatKeyEvent(
        isKeyDown: Bool,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool = false,
        isBusy: Bool = false,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        if isBusy, repeatPress != nil {
            clearRepeatPress()
        }
        if !isKeyDown {
            guard consumedRepeatKeys.remove(keyCode) != nil else { return false }
            if let press = repeatPress, press.trigger == keyCode, press.selection == nil {
                if uptime - press.startedAt >= Self.holdThreshold {
                    showRepeatChoices()
                } else {
                    finishRepeat(press, index: 0)
                }
            }
            return true
        }

        if consumedRepeatKeys.contains(keyCode) {
            if isRepeat, let press = repeatPress, press.selection != nil {
                moveRepeatSelection(press, keyCode: keyCode)
            }
            return true
        }

        let matchesRepeat = repeatKey.matches(keyCode: keyCode, modifiers: modifiers)
        if let press = repeatPress {
            if keyCode == UInt16(kVK_Escape) || matchesRepeat {
                consumedRepeatKeys.insert(keyCode)
                clearRepeatPress()
                return true
            }
            if let index = press.selection {
                switch Int(keyCode) {
                case kVK_UpArrow, kVK_DownArrow:
                    consumedRepeatKeys.insert(keyCode)
                    moveRepeatSelection(press, keyCode: keyCode)
                    return true
                case kVK_Return, kVK_ANSI_KeypadEnter:
                    consumedRepeatKeys.insert(keyCode)
                    finishRepeat(press, index: index)
                    return true
                default:
                    break
                }
            }
            clearRepeatPress()
            return false
        }

        guard matchesRepeat, !isRepeat, !isBusy, onRepeat != nil else { return false }
        let previews = availableRepeatPreviews()
        guard !previews.isEmpty else { return false }
        consumedRepeatKeys.insert(keyCode)
        repeatPress = RepeatPress(trigger: keyCode, previews: previews, startedAt: uptime)
        repeatGeneration &+= 1
        let generation = repeatGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.repeatGeneration == generation else { return }
            self.onRepeatBegin?()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdThreshold) { [weak self] in
            guard let self, self.repeatGeneration == generation else { return }
            self.showRepeatChoices()
        }
        return true
    }

    @MainActor
    private func availableRepeatPreviews() -> [String] {
        guard !(isRecordingProvider?() ?? false), !(canCancelProvider?() ?? false), !isHotkeyHeld else { return [] }
        return Array((repeatPreviews?() ?? []).prefix(Self.repeatLimit))
    }

    @MainActor
    private func showRepeatChoices() {
        guard var press = repeatPress, press.selection == nil else { return }
        guard press.previews == availableRepeatPreviews() else {
            clearRepeatPress()
            return
        }
        press.selection = 0
        repeatPress = press
        refreshRepeatPanel()
    }

    @MainActor
    private func moveRepeatSelection(_ press: RepeatPress, keyCode: UInt16) {
        guard var index = press.selection else { return }
        switch Int(keyCode) {
        case kVK_UpArrow: index = max(0, index - 1)
        case kVK_DownArrow: index = min(press.previews.count - 1, index + 1)
        default: return
        }
        guard press.selection != index else { return }
        repeatPress?.selection = index
        refreshRepeatPanel()
    }

    @MainActor
    private func finishRepeat(_ press: RepeatPress, index: Int) {
        repeatPress = nil
        refreshRepeatPanel()
        let generation = repeatGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.repeatGeneration == generation,
                  self.availableRepeatPreviews() == press.previews else { return }
            self.onRepeat?(index)
        }
    }

    @MainActor
    private func refreshRepeatPanel() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let press = self.repeatPress, let index = press.selection {
                let panel = self.repeatPanel ?? RepeatPanel()
                panel.show(previews: press.previews, selectedIndex: index)
                self.repeatPanel = panel
            } else {
                self.repeatPanel?.hide()
                self.repeatPanel = nil
            }
        }
    }

    @MainActor
    private func clearRepeatPress() {
        repeatGeneration &+= 1
        repeatPress = nil
        if repeatPanel != nil {
            refreshRepeatPanel()
        }
    }

    func cancelRepeatSelection() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { clearRepeatPress() }
        } else {
            DispatchQueue.main.async { [weak self] in self?.clearRepeatPress() }
        }
    }

    private func resetRepeatForInterruption() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                consumedRepeatKeys.removeAll()
                clearRepeatPress()
            }
        } else {
            DispatchQueue.main.async { [weak self] in self?.resetRepeatForInterruption() }
        }
    }

    private func matchesModifiers(_ modifiers: NSEvent.ModifierFlags, for preset: HotkeyPreset) -> Bool {
        let relevant = modifiers.intersection([.option, .control, .command, .shift])
        switch preset {
        case .optionSpace:
            return relevant == [.option]
        case .controlSpace:
            return relevant == [.control]
        case .fnF5:
            return relevant.isEmpty && modifiers.contains(.function)
        case .f5:
            return relevant.isEmpty
        case .rightOption:
            return modifiers.contains(.option)
        }
    }

    private func handleHotkeyDown(isRecording: Bool, eventTime: TimeInterval?) {
        isHotkeyHeld = true
        pressEventTime = eventTime
        pressStartTime = Date()

        switch mode {
        case .hold:
            if !isRecording {
                startedByThisPress = true
                DispatchQueue.main.async { [weak self] in
                    self?.onStartRecording?()
                }
            }
        case .toggle, .hybrid:
            let now = ProcessInfo.processInfo.systemUptime
            if let last = lastToggleUptime, now - last < Self.toggleDebounceInterval {
                startedByThisPress = false
                return
            }
            lastToggleUptime = now
            startedByThisPress = !isRecording
            DispatchQueue.main.async { [weak self] in
                if let toggle = self?.onToggleRecording {
                    toggle()
                } else if isRecording {
                    self?.onStopRecording?()
                } else {
                    self?.onStartRecording?()
                }
            }
        }
    }

    private func handleHotkeyUp(isRecording: Bool, eventTime: TimeInterval? = nil) {
        let elapsed: TimeInterval
        if let down = pressEventTime, let up = eventTime, up >= down {
            elapsed = up - down
        } else {
            elapsed = pressStartTime.map { Date().timeIntervalSince($0) } ?? 0
        }
        let didStart = startedByThisPress
        resetHeldState()

        switch mode {
        case .hold:
            if didStart || isRecording {
                DispatchQueue.main.async { [weak self] in
                    self?.onStopRecording?()
                }
            }
        case .toggle:
            break
        case .hybrid:
            if didStart && elapsed >= Self.holdThreshold {
                DispatchQueue.main.async { [weak self] in
                    self?.onStopRecording?()
                }
            }
        }
    }
}
