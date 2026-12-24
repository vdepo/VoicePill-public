import Foundation

/// Готовые наборы терминов для быстрого импорта в `SmartDictionary` в 1 клик.
enum DictionaryPresetKind: String, CaseIterable, Identifiable, Sendable {
    case devIT
    case business
    case study

    var id: String { rawValue }

    var title: String {
        switch self {
        case .devIT: return "Dev / IT"
        case .business: return "Бизнес"
        case .study: return "Учёба"
        }
    }
}

enum DictionaryPresets {
    static func entries(for kind: DictionaryPresetKind) -> [SmartDictionaryEntry] {
        switch kind {
        case .devIT:
            return makeReplacements(scope: .ide, pairs: [
                ("гитхаб", "GitHub"),
                ("гитлаб", "GitLab"),
                ("пул реквест", "PR"),
                ("мердж реквест", "MR"),
                ("докер", "Docker"),
                ("кубернетес", "Kubernetes"),
                ("апи", "API"),
                ("эндпоинт", "endpoint"),
                ("репозиторий", "repo"),
                ("деплой", "deploy"),
                ("сиайсиди", "CI/CD"),
                ("тайпскрипт", "TypeScript"),
                ("джаваскрипт", "JavaScript"),
                ("свифтюай", "SwiftUI"),
                ("экскод", "Xcode"),
                ("постгрес", "PostgreSQL"),
                ("редис", "Redis"),
                ("фронтенд", "frontend"),
                ("бэкенд", "backend"),
                ("рефакторинг", "рефакторинг")
            ])
        case .business:
            return makeReplacements(scope: .all, pairs: [
                ("кпи", "KPI"),
                ("окр", "OKR"),
                ("роадмап", "roadmap"),
                ("стейкхолдер", "stakeholder"),
                ("онбординг", "onboarding"),
                ("синк", "sync"),
                ("би ту би", "B2B"),
                ("би ту си", "B2C"),
                ("саас", "SaaS"),
                ("инвойс", "invoice"),
                ("пи энд эль", "P&L"),
                ("роаи", "ROI"),
                ("сиарэм", "CRM"),
                ("митинг", "meeting"),
                ("фоллоу ап", "follow-up")
            ])
        case .study:
            return makeReplacements(scope: .all, pairs: [
                ("егэ", "ЕГЭ"),
                ("огэ", "ОГЭ"),
                ("вуз", "ВУЗ"),
                ("пдф", "PDF"),
                ("доккс", "DOCX"),
                ("презентация", "презентация"),
                ("лаба", "лабораторная"),
                ("коллоквиум", "коллоквиум"),
                ("семинар", "семинар"),
                ("реферат", "реферат"),
                ("конспект", "конспект"),
                ("дедлайн", "дедлайн")
            ])
        }
    }

    /// Объединяет существующие записи с пресетом без дубликатов (по первому триггеру в нижнем регистре).
    /// Возвращает обновлённый массив и количество реально добавленных записей.
    static func merge(
        existing: [SmartDictionaryEntry],
        preset kind: DictionaryPresetKind
    ) -> (entries: [SmartDictionaryEntry], addedCount: Int) {
        let existingKeys = Set(
            existing.flatMap { $0.triggers }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )

        var merged = existing
        var added = 0

        for entry in entries(for: kind) {
            let key = entry.triggers.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard !key.isEmpty, !existingKeys.contains(key) else { continue }
            merged.append(entry)
            added += 1
        }

        return (merged, added)
    }

    private static func makeReplacements(
        scope: DictionaryProfileScope,
        pairs: [(String, String)]
    ) -> [SmartDictionaryEntry] {
        pairs.map { trigger, replacement in
            SmartDictionaryEntry(
                triggers: [trigger],
                replacement: replacement,
                mode: .replacement,
                scope: scope,
                isEnabled: true
            )
        }
    }
}
