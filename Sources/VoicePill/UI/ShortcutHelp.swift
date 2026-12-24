import Carbon.HIToolbox
import SwiftUI

extension HotkeyPreset {
    var spoken: String {
        switch self {
        case .optionSpace: "Option и пробел"
        case .controlSpace: "Control и пробел"
        case .fnF5: "Function и F5"
        case .f5: "F5"
        case .rightOption: "Правый Option"
        }
    }
}

extension RepeatKey {
    var spoken: String {
        switch self {
        case .off: "Выключено"
        case .controlCommandShiftF6: "Control, Command, Shift и F6"
        case .controlCommandShiftF7: "Control, Command, Shift и F7"
        }
    }
}

/// Carbon returns virtual key codes and Carbon modifiers, never typed text.
/// Read it on explicit selection only, not from a key hook or during dictation.
struct ShortcutChord: Hashable {
    let code: Int
    let flags: Int
    static let mask = cmdKey | shiftKey | controlKey | optionKey | kEventKeyModifierFnMask
    init(code: Int, flags: Int) {
        self.code = code
        self.flags = flags & Self.mask
    }
    init?(_ preset: HotkeyPreset) {
        let flags: Int
        switch preset {
        case .optionSpace: flags = optionKey
        case .controlSpace: flags = controlKey
        case .fnF5: flags = kEventKeyModifierFnMask
        case .f5: flags = 0
        case .rightOption: return nil
        }
        self.init(code: Int(preset.keyCode), flags: flags)
    }
    init?(_ repeatKey: RepeatKey) {
        switch repeatKey {
        case .off: return nil
        case .controlCommandShiftF6: self.init(code: kVK_F6, flags: cmdKey | shiftKey | controlKey)
        case .controlCommandShiftF7: self.init(code: kVK_F7, flags: cmdKey | shiftKey | controlKey)
        }
    }

    static func systemKeys() -> Set<Self>? {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let rows = list?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return Set(rows.compactMap { row -> Self? in
            guard row[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = row[kHISymbolicHotKeyCode as String] as? Int,
                  let flags = row[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return Self(code: code, flags: flags)
        })
    }
}

@MainActor final class ShortcutWarning: ObservableObject {
    @Published private(set) var refusal: String?
    private let systemKeys: () -> Set<ShortcutChord>?
    init(systemKeys: @escaping () -> Set<ShortcutChord>? = ShortcutChord.systemKeys) {
        self.systemKeys = systemKeys
    }

    func rejects(_ preset: HotkeyPreset, repeatKey: RepeatKey, changingRepeat: Bool = false) -> Bool {
        if repeatKey.matches(keyCode: preset.keyCode, modifiers: preset.requiredModifiers) {
            refusal = "Сочетание занято диктовкой. Выбери другое для повтора."
            return true
        }
        refusal = nil
        guard let chord = changingRepeat ? ShortcutChord(repeatKey) : ShortcutChord(preset) else { return false }
        guard let keys = systemKeys() else {
            refusal = "Не удалось проверить сочетания macOS. Проверь их в настройках клавиатуры."
            return false
        }
        guard keys.contains(chord) else { return false }
        refusal = "Сочетание уже использует macOS. Выбери другое или освободи его в настройках клавиатуры."
        return true
    }
}

struct ShortcutHelp: View {
    @ObservedObject var warning: ShortcutWarning
    let preset: HotkeyPreset
    let repeatKey: RepeatKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let refusal = warning.refusal {
                Label(refusal, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if preset == .controlSpace {
                Label("⌃ Пробел может переключать язык ввода. При конфликте выбери другую клавишу.",
                      systemImage: "exclamationmark.triangle")
            }
            Text("Удержание: говори, пока держишь клавишу. Переключение: нажми для старта и ещё раз для остановки.")
            if repeatKey != .off {
                Text("Повтор: нажми \(repeatKey.title) для последней фразы или удерживай для выбора. Отмена: Esc.")
                    .accessibilityLabel("Повтор: нажми \(repeatKey.spoken) для последней фразы или удерживай для выбора. Отмена: Escape.")
            } else {
                Text("Повтор с клавиатуры выключен. Для отмены нажми Esc.")
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
