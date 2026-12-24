import AppKit

@MainActor final class TemplateCatalog {
    private var allowed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "templateConsent") ?? [])
    private var compiled: [UUID: SnippetTemplate] = [:]
    func rebuild(_ entries: [SmartDictionaryEntry]) {
        compiled.removeAll()
        for entry in entries where entry.isTemplate && entry.isEnabled && entry.mode == .snippet {
            compiled[entry.id] = try? SnippetTemplate(entry.replacement)
        }
    }
    func authorize(_ entry: SmartDictionaryEntry) {
        if entry.isTemplate { allowed.insert(entry.id.uuidString) }
        else { allowed.remove(entry.id.uuidString) }
        UserDefaults.standard.set(Array(allowed), forKey: "templateConsent")
    }
    func revoke() {
        allowed.removeAll()
        UserDefaults.standard.removeObject(forKey: "templateConsent")
    }
    func lookup(_ entry: SmartDictionaryEntry) -> SnippetTemplate? {
        allowed.contains(entry.id.uuidString) ? compiled[entry.id] : nil
    }
}

extension AppState {
    func authorizeTemplate(_ entry: SmartDictionaryEntry) { catalog.authorize(entry) }

    static func confirmTemplateDialog(
        confirm: () -> Bool,
        isStillValid: () -> Bool,
        onAbort: (() -> Void)?
    ) -> Bool {
        guard confirm() else { return false }
        guard isStillValid() else {
            onAbort?()
            return false
        }
        return true
    }

    func expand(
        _ value: PreparedDictation,
        target: InsertionTarget,
        repeating: Bool,
        confirm: (() -> Bool)? = nil,
        onAbort: (() -> Void)? = nil
    ) -> (String, Int?)? {
        guard !value.templates.isEmpty else { return (value.text, nil) }
        let now = Date()
        var text = ""
        var cursor: Int?
        var rest = value.text[...]
        while let (token, range) = value.templates.keys.compactMap({ token in
            rest.range(of: token, options: .caseInsensitive).map { (token, $0) }
        }).min(by: { $0.1.lowerBound < $1.1.lowerBound }) {
            text += rest[..<range.lowerBound]
            rest = rest[range.upperBound...]
            guard let entry = value.templates[token], smartDictionaryEntries.contains(entry),
                  let template = catalog.lookup(entry), target.validate() == .pending else {
                RepeatNotice.show("Проверь поле и сохрани шаблон в редакторе")
                return nil
            }
            var selected: String?
            if template.needsSelection, let selection = target.selectionRange(), selection.length > 0 {
                selected = target.string(in: selection)
            }
            let clipboard = template.needsClipboard ? NSPasteboard.general.string(forType: .string) : nil
            do {
                let part = try template.render(date: now, clipboard: clipboard, selection: selected)
                if let offset = part.cursor {
                    guard cursor == nil else { RepeatNotice.show("Укажи только одну позицию курсора"); return nil }
                    cursor = text.utf16.count + offset
                }
                text += part.text
            } catch { RepeatNotice.show(error.localizedDescription); return nil }
        }
        text += rest
        if repeating || (cursor != nil && !target.canPositionCursor) {
            let prompt: () -> Bool = confirm ?? {
                let alert = NSAlert()
                alert.messageText = cursor != nil && !target.canPositionCursor ? "Вставить с курсором в конце?" : "Повторить шаблон?"
                alert.informativeText = text
                alert.addButton(withTitle: "Вставить")
                alert.addButton(withTitle: "Отмена")
                return alert.runModal() == .alertFirstButtonReturn
            }
            guard Self.confirmTemplateDialog(
                confirm: prompt,
                isStillValid: { target.validate() == .pending && phase == .inserting },
                onAbort: onAbort
            ) else { return nil }
            if !target.canPositionCursor { cursor = nil }
        }
        return (text, cursor)
    }
}

extension InsertionTarget {
    var canPositionCursor: Bool {
        guard let field, selectionRange() != nil else { return false }
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(field, kAXSelectedTextRangeAttribute as CFString, &flag) == .success && flag.boolValue
    }
    @MainActor func positionCursor(start: Int, text: String, offset: Int) {
        guard validate() == .pending, let field,
              selectionRange()?.location == start + text.utf16.count,
              string(in: CFRange(location: start, length: text.utf16.count)) == text else { return }
        var position = CFRange(location: start + offset, length: 0)
        if let value = AXValueCreate(.cfRange, &position) {
            AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value)
        }
    }
}
