import AppKit
import Carbon

@MainActor final class DictationSession {
    let id = UUID()
    let started = Date()
    let bundle: String?
    let context: AppContextResolution
    let entries: [SmartDictionaryEntry]
    let isPrivate: Bool
    var target: InsertionTarget?
    var duration: Double?
    var hadSpeechChunk = false
    var captureInterrupted = false
    var complete = false
    var afterDelivery: (() -> Void)?
    var prepared: PreparedDictation?
    init(app: AppState) {
        let front = NSWorkspace.shared.frontmostApplication
        bundle = front?.bundleIdentifier
        context = AppContextResolver.resolve(bundleID: bundle, enabled: app.appAwareEnabled, fallbackStyle: app.textStyle, rules: app.appRules)
        entries = context.rule.dictionaryEntries(over: app.smartDictionaryEntries)
        isPrivate = app.privateMode || context.rule.privateMode == true
        // Only a template or opt-in correction tracking needs a pinned field.
        // An ordinary dictation is routed by macOS at delivery, not at start.
        guard (app.learnEdits && !isPrivate) || entries.contains(where: { $0.isEnabled && $0.isTemplate }),
              let pid = front?.processIdentifier, AXIsProcessTrusted() else { return }
        let lookup = Task.detached(priority: .userInitiated) { InsertionTarget.capture(pid, starting: true) }
        Task { [weak self, weak app] in
            let snapshot = await lookup.value
            guard let self, let app, app.session === self else { return }
            if snapshot.secure {
                app.notice(.protected)
                app.cancelDictation()
            } else if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                self.target = snapshot
            }
        }
    }
}

extension AppState {
    func notice(_ status: Delivery) {
        guard let message = status.notice else { return }
        lastError = message
        if let event = OverlayEvent.delivery(status, repeating: false, partial: false),
           overlayPreferences.allows(event) {
            meter.notifications.submit(event, for: meter.notifications.operation)
        } else {
            RepeatNotice.show(message)
        }
    }

    func beginRepeat(prepareEditor: Bool = true) {
        repeatTarget = nil
        repeatTargetTask?.cancel()
        repeatTargetTask = nil
        repeatIDs = recent.items.map(\.id)
        guard canRepeat, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let task = Task.detached(priority: .userInitiated) { () -> InsertionTarget? in
            InsertionTarget.capture(pid, starting: prepareEditor)
        }
        repeatTargetTask = task
        Task { @MainActor [weak self] in
            let captured = await task.value
            guard let self, self.repeatTargetTask == task else { return }
            self.repeatTargetTask = nil
            if self.canRepeat, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                self.repeatTarget = captured
            }
        }
    }

    var canRepeat: Bool {
        recent.canOfferRepeat(whilePrivate: privateMode || session?.isPrivate == true,
                              idle: phase == .idle, keyboardLocked: isKeyboardCleanActive)
    }
    func repeatItem(_ index: Int) {
        guard canRepeat, repeatIDs == recent.items.map(\.id), recent.items.indices.contains(index) else { return }
        if let target = repeatTarget {
            repeatTarget = nil
            repeatTargetTask?.cancel()
            repeatTargetTask = nil
            proceedRepeat(item: recent.items[index], target: target)
            return
        }
        guard let task = repeatTargetTask else { return }
        let item = recent.items[index]
        Task { @MainActor [weak self] in
            let captured = await task.value
            guard let self, self.repeatTargetTask == task, let target = captured, self.canRepeat,
                  self.recent.items.contains(where: { $0.id == item.id }) else { return }
            self.repeatTarget = nil
            self.repeatTargetTask = nil
            self.proceedRepeat(item: item, target: target)
        }
    }

    private func proceedRepeat(item: RecentDictations.Entry, target: InsertionTarget) {
        if item.partial || interruptedID == item.id {
            ConfirmNotice.show(
                title: "Часть текста могла уже попасть в поле",
                detail: nil,
                primaryTitle: "Вставить ещё раз",
                secondaryTitle: "Отмена"
            ) { [weak self] accepted in
                guard accepted, let self, self.canRepeat,
                      self.recent.items.contains(where: { $0.id == item.id }) else { return }
                self.startRepeat(item.text, target: target, id: item.id)
            }
            return
        }
        startRepeat(item.text, target: target, id: item.id)
    }

    private func startRepeat(_ text: String, target: InsertionTarget, id: UUID) {
        observer.stop()
        transcribeTask?.cancel()
        transcribeGeneration &+= 1
        meter.notifications.begin()
        let delay = deliver(text, to: target, id: id, smooth: smoothPasteEnabled)
        let generation = transcribeGeneration
        transcribeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self, self.transcribeGeneration == generation else { return }
            await self.pasteService.waitUntilFinished()
            guard !Task.isCancelled, self.transcribeGeneration == generation else { return }
            self.afterPaste?()
            self.phase = .idle
            self.hideOverlayAndResetMeter()
            self.transcribeTask = nil
        }
    }

    func deliver(_ text: String, to target: InsertionTarget?, id: UUID, smooth: Bool) -> UInt64 {
        phase = .inserting
        let ephemeral = session?.isPrivate == true
        let token = meter.notifications.operation
        let repeating = session == nil
        let partial = session?.complete == false || (repeating && recent.items.contains { $0.id == id && $0.partial })
        let failure: (Delivery) -> Void = { [weak self] status in
            guard let self, self.meter.notifications.operation == token else { return }
            if self.meter.notifications.cancelling && status == .changed { return }
            if let event = OverlayEvent.delivery(status, repeating: repeating, partial: partial) {
                self.meter.notifications.submit(event, for: token)
            }
            guard status.notice != nil else { return }
            if status == .interrupted { self.interruptedID = id }
            guard ephemeral, status != .protected, status != .interrupted else { self.notice(status); return }
            RepeatNotice.show("Приватная фраза не вставлена") { [weak self] in
                guard let self, self.phase == .idle, !self.isKeyboardCleanActive,
                      let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
                Task.detached(priority: .userInitiated) {
                    let captured = InsertionTarget.capture(pid, starting: true)
                    await MainActor.run { [weak self] in
                        guard let self, self.phase == .idle, !self.isKeyboardCleanActive else { return }
                        self.startRepeat(text, target: captured, id: id)
                    }
                }
            }
        }
        let prepared = session?.prepared ?? preparedRepeats[id] ?? PreparedDictation(text: text)
        guard let destination = PasteService.Destination.resolve(prepared, repeating: repeating, target: target) else {
            failure(AXIsProcessTrusted() ? .unavailable : .accessRequired)
            return 0
        }
        let expanded: String
        let cursor: Int?
        let preceding: String?
        switch destination {
        case .currentCursor:
            expanded = prepared.text
            cursor = nil
            // A missing spacing hint only disables smart joining, never delivery.
            preceding = prepared.literalStart ? nil : InsertionTarget.cursorPrefix()
        case .pinned(let pinned):
            let check = pinned.validate()
            guard check == .pending else { failure(check); return 0 }
            guard let rendered = expand(prepared, target: pinned, repeating: repeating, onAbort: { failure(.changed) }) else { return 0 }
            (expanded, cursor) = rendered
            preceding = prepared.literalStart ? nil : pinned.preceding()
        }
        let adjusted = AppContextResolver.adjustTextForCursor(expanded, preceding: preceding)
        let observe = learnEdits && !ephemeral && session?.complete == true && !prepared.changed
            && adjusted.utf16.count <= 256 && !adjusted.contains(where: { $0.isNumber })
            && !["пароль", "секрет", "токен", "ключ", "password", "token", "secret", "@", "://"].contains(where: { adjusted.localizedCaseInsensitiveContains($0) })
        // An unavailable or stale correction anchor disables only learning.
        let start = (cursor != nil || (observe && target?.validate() == .pending))
            ? target?.selectionRange()?.location : nil
        guard !adjusted.isEmpty else { failure(.unavailable); return 0 }
        return pasteService.paste(text: adjusted, smooth: smooth, destination: destination) { [weak self] status in
            failure(status)
            guard status == .sent, let self, self.meter.notifications.operation == token, let target else { return }
            if observe, let start, let bundle = self.session?.bundle {
                self.session?.afterDelivery = { [weak self] in
                    guard let self, self.learnEdits else { return }
                    self.observer.observe(target, start: start, original: adjusted) { [weak self] a, b in
                        self?.suggestions.record(session: id, bundle: bundle, source: a, target: b)
                    }
                }
            }
            if let start, let cursor {
                let offset = cursor + adjusted.utf16.count - expanded.utf16.count
                self.afterPaste = { target.positionCursor(start: start, text: adjusted, offset: offset) }
            }
        }
    }

    func finishResult(
        _ text: String,
        raw: String,
        partial: Bool,
        prepared: PreparedDictation? = nil,
        uncorrected: (() -> PreparedDictation)? = nil
    ) -> UInt64 {
        guard let session else { phase = .inserting; return 0 }
        session.complete = !partial
        session.prepared = prepared
        if prepared?.corrected == true {
            let generation = transcribeGeneration
            ConfirmNotice.show(
                title: "Исправлена оговорка",
                detail: text,
                primaryTitle: "Оставить",
                secondaryTitle: "Вернуть исходный вариант"
            ) { [weak self] keepCorrected in
                guard let self, self.session === session, self.phase == .transcribing else { return }
                let chosenText: String
                let chosenPrepared: PreparedDictation?
                if keepCorrected {
                    chosenText = text
                    chosenPrepared = prepared.map { var p = $0; p.corrected = false; return p }
                } else if let fallback = uncorrected?() {
                    chosenText = fallback.preview
                    chosenPrepared = fallback
                } else {
                    chosenText = raw
                    chosenPrepared = nil
                }
                let delay = self.commitFinishedResult(chosenText, raw: raw, partial: partial, prepared: chosenPrepared, session: session)
                self.transcribeTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: delay)
                    guard !Task.isCancelled, let self, self.transcribeGeneration == generation else { return }
                    await self.pasteService.waitUntilFinished()
                    guard !Task.isCancelled, self.transcribeGeneration == generation else { return }
                    self.afterPaste?()
                    self.session?.afterDelivery?()
                    guard self.transcribeGeneration == generation, self.phase == .inserting else { return }
                    self.transcribeTask = nil
                    self.phase = .idle
                    self.hideOverlayAndResetMeter()
                }
            }
            return 0
        }
        return commitFinishedResult(text, raw: raw, partial: partial, prepared: prepared, session: session)
    }

    private func commitFinishedResult(_ text: String, raw: String, partial: Bool, prepared: PreparedDictation?, session: DictationSession) -> UInt64 {
        if !session.isPrivate {
            lastTranscript = text
            historyStore.add(text: text, modelName: selectedASRModel.shortName, id: session.id,
                             source: .microphone, bundle: session.bundle, duration: session.duration,
                             status: partial ? "Частично" : "Готово", raw: raw)
            recent.record(id: session.id, text: text, source: .microphone, isPrivate: false, partial: partial)
            preparedRepeats[session.id] = prepared
            preparedRepeats = preparedRepeats.filter { entry in recent.items.contains { $0.id == entry.key } }
        }
        if showLiveTranscript { meter.liveText = text }
        return deliver(text, to: session.target, id: session.id, smooth: session.context.rule.smooth ?? smoothPasteEnabled)
    }
}

@MainActor enum RepeatNotice {
    static var panel: NSPanel?
    static func dismiss() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
    static func show(_ message: String, retry: (() -> Void)? = nil) {
        dismiss()
        let label = NSTextField(labelWithString: message)
        label.sizeToFit()
        let box = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: label.frame.width + (retry == nil ? 40 : 155), height: 46),
                                    styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        box.level = .floating
        box.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        box.isOpaque = false
        box.backgroundColor = .clear
        let view = NSVisualEffectView(frame: box.contentView!.bounds)
        view.wantsLayer = true
        view.layer?.cornerRadius = 16
        view.state = .active
        label.setFrameOrigin(NSPoint(x: 20, y: 14))
        view.addSubview(label)
        if let retry {
            let button = RetryButton(title: "Вставить", target: nil, action: nil)
            button.frame = NSRect(x: label.frame.maxX + 10, y: 8, width: 110, height: 30)
            button.callback = retry
            button.target = button
            button.action = #selector(RetryButton.invoke)
            view.addSubview(button)
        }
        box.contentView = view
        box.center()
        box.orderFrontRegardless()
        panel = box
        DispatchQueue.main.asyncAfter(deadline: .now() + (retry == nil ? 3 : 8)) {
            box.orderOut(nil)
            if panel === box { dismiss() }
        }
    }
}

@MainActor private final class RetryButton: NSButton {
    var callback: (() -> Void)?
    @objc func invoke() {
        let action = callback
        callback = nil
        RepeatNotice.dismiss()
        action?()
    }
}

@MainActor enum ConfirmNotice {
    private static var panel: NSPanel?
    static var isVisible: Bool { panel != nil }

    static func dismiss() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    static func show(
        title: String,
        detail: String?,
        primaryTitle: String,
        secondaryTitle: String,
        completion: @escaping (Bool) -> Void
    ) {
        dismiss()
        let width: CGFloat = 380
        let hasDetail = (detail?.isEmpty == false)
        let height: CGFloat = hasDetail ? 132 : 96
        let box = NonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        box.level = .floating
        box.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        box.isOpaque = false
        box.backgroundColor = .clear

        let view = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.wantsLayer = true
        view.layer?.cornerRadius = 16
        view.state = .active

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        titleField.frame = NSRect(x: 18, y: height - 34, width: width - 36, height: 20)
        view.addSubview(titleField)

        if let detail, !detail.isEmpty {
            let detailField = NSTextField(wrappingLabelWithString: detail)
            detailField.font = .systemFont(ofSize: 12)
            detailField.textColor = .secondaryLabelColor
            detailField.maximumNumberOfLines = 2
            detailField.frame = NSRect(x: 18, y: 48, width: width - 36, height: 40)
            view.addSubview(detailField)
        }

        let secondaryButton = ConfirmActionButton(title: secondaryTitle, target: nil, action: nil)
        secondaryButton.bezelStyle = .rounded
        secondaryButton.frame = NSRect(x: 18, y: 12, width: 174, height: 28)
        secondaryButton.callback = { completion(false) }
        secondaryButton.target = secondaryButton
        secondaryButton.action = #selector(ConfirmActionButton.invoke)
        view.addSubview(secondaryButton)

        let primaryButton = ConfirmActionButton(title: primaryTitle, target: nil, action: nil)
        primaryButton.bezelStyle = .rounded
        primaryButton.keyEquivalent = "\r"
        primaryButton.frame = NSRect(x: width - 178, y: 12, width: 160, height: 28)
        primaryButton.callback = { completion(true) }
        primaryButton.target = primaryButton
        primaryButton.action = #selector(ConfirmActionButton.invoke)
        view.addSubview(primaryButton)

        box.contentView = view
        box.center()
        box.orderFrontRegardless()
        panel = box
    }
}

@MainActor private final class ConfirmActionButton: NSButton {
    var callback: (() -> Void)?
    @objc func invoke() {
        let action = callback
        callback = nil
        ConfirmNotice.dismiss()
        action?()
    }
}
