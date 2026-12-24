import AppKit
import SwiftUI
import Testing
@testable import VoicePill

// Never activate a window, query another app, post CGEvents, or use the system clipboard.
@MainActor private final class LocalWindow {
    let first: NSTextView
    let second: NSTextView
    let window: NSWindow
    var checks = 0
    var switchAt: Int?
    var onCheck: ((Int) -> Void)?
    var switchAfterInsert = false
    var target: InsertionTarget {
        InsertionTarget(pid: getpid(), window: nil, field: nil, role: "AXTextArea", secure: false)
    }
    init() {
        _ = NSApplication.shared
        first = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 50))
        second = NSTextView(frame: NSRect(x: 0, y: 50, width: 240, height: 50))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100),
                          styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView?.addSubview(first)
        window.contentView?.addSubview(second)
        window.makeFirstResponder(first)
    }

    func receiver() -> PasteService.LocalReceiver {
        PasteService.LocalReceiver(validate: { [self] target in
            checks += 1
            onCheck?(checks)
            if switchAt == checks { window.makeFirstResponder(second) }
            guard !target.secure else { return .protected }
            return window.firstResponder === first ? .pending : .changed
        }, insert: { [self] text in
            let field = window.firstResponder as? NSTextView
            field?.textStorage?.append(NSAttributedString(string: text))
            if switchAfterInsert { window.makeFirstResponder(second) }
        })
    }
}

@MainActor struct LocalDeliveryTests {
    @Test func ordinaryDictationFollowsCurrentCursorWithoutAX() async throws {
        for (text, smooth) in [("Один два 🧪", true), ("Обычная вставка", false), ("Раз\nДва", true)] {
            let host = LocalWindow()
            let receiver = PasteService.LocalReceiver(validate: { _ in
                Issue.record("Ordinary dictation must not require a pinned field")
                return .unavailable
            }, insert: { chunk in
                guard let field = host.window.firstResponder as? NSTextView else {
                    Issue.record("Missing isolated text view")
                    return
                }
                field.insertText(chunk, replacementRange: field.selectedRange())
            })
            let board = receiver.pasteboard
            defer { board.releaseGlobally() }
            board.clearContents()
            try #require(board.setString("Оригинал", forType: .string))
            let initial = board.changeCount
            let service = PasteService(local: receiver)
            let prepared = PreparedDictation(text: text)
            let destination = try #require(PasteService.Destination.resolve(prepared, repeating: false, target: nil))
            var statuses = [Delivery]()
            _ = service.paste(text: prepared.text, smooth: smooth, destination: destination) { statuses.append($0) }
            // Simulate moving the caret after dispatch is scheduled. Neither
            // field nor window has a system AX identity in this test.
            try #require(host.window.makeFirstResponder(host.second))
            host.second.string = "[]"
            host.second.setSelectedRange(NSRange(location: 1, length: 0))
            if smooth && !text.contains(where: \.isNewline) {
                await service.waitUntilFinished()
                #expect(board.changeCount == initial)
            } else {
                #expect(board.string(forType: .string) == text)
                try await Task.sleep(for: .milliseconds(520))
            }
            #expect(statuses == [.sent])
            #expect(host.first.string.isEmpty)
            #expect(host.second.string == "[\(text)]")
            #expect(board.string(forType: .string) == "Оригинал")
            #expect(!host.window.isVisible && !host.window.isKeyWindow)
        }
    }

    @Test func ordinaryDictationCannotBypassSecurityOrOverwriteNewCopy() async throws {
        let host = LocalWindow()
        var access = Delivery.accessRequired
        var receiver = host.receiver()
        receiver.cursorAccess = { access }
        let board = receiver.pasteboard
        defer { board.releaseGlobally() }
        board.clearContents()
        try #require(board.setString("Оригинал", forType: .string))
        let service = PasteService(local: receiver)
        var statuses = [Delivery]()
        func request(_ smooth: Bool) {
            _ = service.paste(text: "Тест", smooth: smooth, destination: .currentCursor) { statuses.append($0) }
        }
        request(false)
        #expect(statuses == [.accessRequired])
        #expect(board.string(forType: .string) == "Оригинал")
        access = .pending
        request(true)
        access = .protected
        await service.waitUntilFinished()
        #expect(statuses == [.accessRequired, .protected])
        access = .pending
        request(false)
        board.clearContents()
        try #require(board.setString("Новое копирование", forType: .string))
        try await Task.sleep(for: .milliseconds(520))
        #expect(statuses == [.accessRequired, .protected, .interrupted])
        #expect(board.string(forType: .string) == "Новое копирование")
        #expect(host.first.string.isEmpty && host.second.string.isEmpty)
        #expect(host.checks == 0)
    }

    @Test func onlyPlainDictationUsesUnpinnedCursor() {
        let plain = PreparedDictation(text: "Фраза")
        let template = SmartDictionaryEntry(triggers: ["тест"], replacement: "{selection}",
                                            mode: .snippet, isTemplate: true)
        let special = PreparedDictation(text: "TOKEN", templates: ["TOKEN": template])
        #expect(PasteService.Destination.resolve(plain, repeating: true, target: nil) == nil)
        #expect(PasteService.Destination.resolve(special, repeating: false, target: nil) == nil)
        let old = InsertionTarget(pid: 101, window: nil, field: nil, role: nil, secure: false)
        guard case .currentCursor = PasteService.Destination.resolve(plain, repeating: false, target: old),
              case .pinned = PasteService.Destination.resolve(special, repeating: false, target: old),
              case .pinned = PasteService.Destination.resolve(plain, repeating: true, target: old) else {
            Issue.record("A stale capture must not rebind ordinary dictation or unpin repeats/templates")
            return
        }
    }

    @Test func changedSecondTargetStillRestoresFirstClipboard() async throws {
        let host = LocalWindow()
        let receiver = host.receiver()
        let service = PasteService(local: receiver)
        let board = receiver.pasteboard
        defer { board.releaseGlobally() }
        try #require(!host.window.isVisible && host.window.firstResponder === host.first)
        board.clearContents()
        try #require(board.setString("Оригинал", forType: .string))
        var statuses = [Delivery]()
        _ = service.paste(text: "Первый\nтекст", smooth: false, target: host.target) { statuses.append($0) }
        try #require(board.string(forType: .string) == "Первый\nтекст")
        // The second paste validates once on entry, then again after the snapshot.
        host.switchAt = host.checks + 2
        _ = service.paste(text: "Второй", smooth: false, target: host.target) { statuses.append($0) }
        try #require(host.window.firstResponder === host.second)
        try await Task.sleep(for: .milliseconds(520))
        #expect(statuses == [.changed, .changed])
        #expect(board.string(forType: .string) == "Оригинал")
        #expect(host.first.string.isEmpty && host.second.string.isEmpty)
    }

    @Test(arguments: [false, true])
    func quitRestoresOnlyOurTemporaryClipboardContent(userCopied: Bool) throws {
        let receiver = PasteService.LocalReceiver(validate: { _ in .unavailable }, insert: { _ in })
        let service = PasteService(local: receiver)
        let board = receiver.pasteboard
        defer { board.releaseGlobally() }
        board.clearContents()
        try #require(board.setString("Оригинал", forType: .string))
        _ = service.paste(text: "Диктовка", smooth: false, destination: .currentCursor) { _ in }
        try #require(board.string(forType: .string) == "Диктовка")
        if userCopied {
            board.clearContents()
            try #require(board.setString("Новое копирование", forType: .string))
        }
        service.restorePendingClipboard()
        #expect(board.string(forType: .string) == (userCopied ? "Новое копирование" : "Оригинал"))
    }

    @Test func copyDuringValidationWinsOverTemporaryPaste() throws {
        let host = LocalWindow()
        let receiver = host.receiver()
        let service = PasteService(local: receiver)
        let board = receiver.pasteboard
        defer { board.releaseGlobally() }
        host.onCheck = { check in
            if check == 2 {
                board.clearContents()
                board.setString("Новое копирование", forType: .string)
            }
        }
        var status = Delivery.pending
        _ = service.paste(text: "Не отправлять", smooth: false, target: host.target) { status = $0 }
        #expect(status == .interrupted)
        #expect(board.string(forType: .string) == "Новое копирование")
        #expect(host.first.string.isEmpty && host.second.string.isEmpty)
    }

    @Test func smoothDeliveryStopsAtSecondField() async throws {
        let host = LocalWindow()
        host.switchAfterInsert = true
        let receiver = host.receiver()
        defer { receiver.pasteboard.releaseGlobally() }
        let service = PasteService(local: receiver)
        var status = Delivery.pending
        _ = service.paste(text: "Первый второй третий", target: host.target) { status = $0 }
        await service.waitUntilFinished()
        #expect(status == .interrupted)
        #expect(host.first.string == "Первый ")
        #expect(host.second.string.isEmpty)
        #expect(!host.window.isVisible)
    }

    @Test func successfulMultilineDeliveryPreservesSubsequentCopy() async throws {
        let host = LocalWindow()
        let receiver = host.receiver()
        let service = PasteService(local: receiver)
        let board = receiver.pasteboard
        defer { board.releaseGlobally() }
        var status = Delivery.pending
        let text = "Синтетика\nстрока 🧪"
        _ = service.paste(text: text, target: host.target) { status = $0 }
        for _ in 0..<50 where status == .pending {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(status == .sent && host.first.string == text)
        board.clearContents()
        try #require(board.setString("Новое копирование", forType: .string))
        try await Task.sleep(for: .milliseconds(450))
        #expect(board.string(forType: .string) == "Новое копирование")
        #expect(host.second.string.isEmpty && !host.window.isVisible)
    }

    /// Synthetic post-formatting benchmark only. No AX, CGEvent, microphone,
    /// active window or general pasteboard. "Field" means NSTextStorage, not a display frame.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_UI_TIMING"] == "1"))
    func isolatedFeedbackTimings() async throws {
        let host = LocalWindow()
        let meter = OverlayMeterModel()
        let notices = meter.notifications
        var start: UInt64 = 0, first: UInt64 = 0, field: UInt64 = 0
        let receiver = PasteService.LocalReceiver(validate: { _ in
            host.window.firstResponder === host.first ? .pending : .changed
        }, insert: { chunk in
            if first == 0 { first = DispatchTime.now().uptimeNanoseconds }
            host.first.textStorage?.append(NSAttributedString(string: chunk))
            if field == 0 { field = DispatchTime.now().uptimeNanoseconds }
        })
        defer { receiver.pasteboard.releaseGlobally() }
        let service = PasteService(local: receiver)
        try #require(!host.window.isVisible)
        func surface(_ phase: DictationPhase) -> PillSurface {
            PillSurface(meter: meter, notifications: notices, phase: phase, position: .bottom,
                        winter: false, live: false, animateText: false, preferences: notices.settings)
        }
        let view = NSHostingView(rootView: surface(.idle))
        view.frame = NSRect(x: 0, y: 120, width: 444, height: 136)
        host.window.contentView?.addSubview(view)
        func idleSample(_ label: String) async throws {
            view.rootView = surface(.idle)
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            var before = rusage(), after = rusage()
            let wall = DispatchTime.now().uptimeNanoseconds
            guard getrusage(RUSAGE_SELF, &before) == 0 else { return }
            try await Task.sleep(for: .seconds(2))
            guard getrusage(RUSAGE_SELF, &after) == 0 else { return }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - wall) / 1e9
            func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
            let cpu = seconds(after.ru_utime) + seconds(after.ru_stime) - seconds(before.ru_utime) - seconds(before.ru_stime)
            print("VP_IDLE \(label) wall=\(elapsed) cpuPercent=\(cpu/elapsed*100) peakBytes=\(after.ru_maxrss)")
        }
        try await idleSample("before")
        for (scenario, text, smooth) in [("plain", "Тест", false), ("smooth", "Один два", true),
                                         ("multiline", "Тест\nВторая строка", true)] {
            for block in -1..<4 {
                let enabled = block == 1 || block == 2
                notices.settings.mode = enabled ? .all : .off
                for trial in 0..<(block < 0 ? 1 : 15) {
                    host.first.string = ""
                    let id = notices.begin()
                    view.rootView = surface(.inserting)
                    view.layoutSubtreeIfNeeded()
                    var statuses = [Delivery]()
                    first = 0
                    field = 0
                    start = DispatchTime.now().uptimeNanoseconds
                    let delay = service.paste(text: text, smooth: smooth, target: host.target) { status in
                        statuses.append(status)
                        if let event = OverlayEvent.delivery(status, repeating: false, partial: false) {
                            notices.submit(event, for: id)
                        }
                    }
                    try await Task.sleep(nanoseconds: delay)
                    await service.waitUntilFinished()
                    let idle = DispatchTime.now().uptimeNanoseconds
                    let showing = notices.end(id)
                    view.rootView = surface(.idle)
                    view.layoutSubtreeIfNeeded()
                    let rendered = DispatchTime.now().uptimeNanoseconds
                    let restart = notices.begin()
                    let ready = DispatchTime.now().uptimeNanoseconds
                    try #require(first >= start && field >= first)
                    try #require(statuses == [.sent] && host.first.string == text && !host.window.isVisible)
                    try #require(showing == enabled && restart != id && notices.visible == nil)
                    if block >= 0 {
                        print("VP_UI \(scenario) \(block) \(trial) \(first-start) \(field-start) \(idle-start) \(rendered-idle) \(ready-rendered)")
                    }
                }
            }
        }
        try await idleSample("after")
        #expect(notices.visible == nil)
    }
}
