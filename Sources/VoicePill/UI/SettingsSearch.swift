import AppKit
import SwiftUI

enum SettingsTarget: String, Identifiable, CaseIterable {
    case check, hotkey, repeatKey, privacy, microphone, launch, backup, permissions
    case recognition, profiles, suggestions, formatting, commands, corrections, smooth
    case appearance, accent, notices, position, live, history, rules, fillers
    var id: String { rawValue }
    var section: SettingsSection {
        switch self {
        case .check, .hotkey, .repeatKey, .privacy, .microphone, .launch, .backup, .permissions: .general
        case .history: .history
        case .rules, .fillers: .dictionary
        default: .modelsAndDictation
        }
    }
    var description: (title: String, aliases: String) {
        switch self {
        case .check: ("Проверка записи", "тест готовность сегодня")
        case .hotkey: ("Клавиша диктовки", "хоткей сочетание горячие клавиши удержание переключение")
        case .repeatKey: ("Повтор диктовки", "вставить заново последняя")
        case .privacy: ("Приватная диктовка", "приватность конфиденциальность секрет режим")
        case .microphone: ("Микрофон и звук", "устройство вход громкость аудио приглушать")
        case .launch: ("Запуск при входе", "автозагрузка автозапуск dock")
        case .backup: ("Резервная копия", "бэкап импорт экспорт настройки")
        case .permissions: ("Разрешения macOS", "доступ универсальный права")
        case .recognition: ("Модель распознавания", "whisper parakeet движок загрузить кэш")
        case .profiles: ("Профили приложений", "автопрофиль программы замены")
        case .suggestions: ("Исправления словаря", "обучение предложения правила")
        case .formatting: ("Стиль текста", "формат пунктуация запятые")
        case .commands: ("Голосовые команды", "список абзац")
        case .corrections: ("Оговорки", "самоисправление")
        case .smooth: ("Плавная вставка", "ввод по словам")
        case .appearance: ("Тема оформления", "светлая тёмная темная зима зимняя сезонная")
        case .accent: ("Цвет акцента", "оформление палитра")
        case .notices: ("Уведомления пилюли", "подсказки сообщения итог продолжительность предпросмотр")
        case .position: ("Положение пилюли", "экран сверху снизу оверлей")
        case .live: ("Живой текст", "речь анимация буквы")
        case .history: ("История", "диктовки избранное поиск хранение статистика очистить")
        case .rules: ("Редактор словаря", "шаблоны сниппеты замены json")
        case .fillers: ("Слова-паразиты", "убирать паузы повторы")
        }
    }
    static func matches(_ text: String) -> [Self] {
        let terms = text.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return [] }
        return allCases.filter { target in
            let catalog = target.description.title + " " + target.description.aliases
            return terms.allSatisfy { catalog.localizedCaseInsensitiveContains(String($0)) }
        }
    }
}

struct SettingsSearch: View {
    @ObservedObject var navigation: SettingsNavigationModel

    var body: some View {
        let results = SettingsTarget.matches(navigation.query)
        SettingsFindField(
            placeholder: "Поиск настроек",
            text: $navigation.query,
            handlesFind: navigation.selectedSection != .history
        ) {
            if let first = SettingsTarget.matches(navigation.query).first { navigation.open(first) }
        }
        .padding(10)
        if !navigation.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if results.isEmpty {
                Text("Ничего не найдено").font(.callout).foregroundStyle(.secondary).padding(.bottom)
            } else {
                List(results) { result in
                    Button { navigation.open(result) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.description.title)
                            Text(result.section.title).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.listStyle(.sidebar).frame(maxHeight: 220)
            }
        }
    }
}

/// Use the native field editor for selection, clear, Escape and marked text.
/// The key equivalent is local to the active window, never a global event monitor.
struct SettingsFindField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var handlesFind = true
    var onSubmit: (() -> Void)? = nil

    final class Field: NSSearchField {
        var handlesFind = false

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard handlesFind, let window, window.isKeyWindow, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor, isEnabled,
                  event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "f" ||
                      event.characters?.lowercased() == "f" else {
                return super.performKeyEquivalent(with: event)
            }
            scrollToVisible(bounds)
            selectText(nil)
            return true
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SettingsFindField

        init(_ parent: SettingsFindField) { self.parent = parent }

        @objc func changed(_ sender: NSSearchField) {
            if parent.text != sender.stringValue { parent.text = sender.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)), let submitted = parent.onSubmit,
                  !textView.hasMarkedText() else { return false }
            if parent.text != control.stringValue { parent.text = control.stringValue }
            submitted()
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.sendsSearchStringImmediately = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.handlesFind = handlesFind
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }
}
