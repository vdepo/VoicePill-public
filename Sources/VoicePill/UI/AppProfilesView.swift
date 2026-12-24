import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class ProfileIcons: ObservableObject {
    @Published private(set) var images: [String: NSImage] = [:]
    func refresh(_ ids: [String]) {
        var next = [String: NSImage]()
        for id in ids {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            next[id] = NSWorkspace.shared.icon(forFile: url.path)
        }
        images = next
    }
}

struct AppProfilesView: View {
    @ObservedObject var icons: ProfileIcons
    let privateMode: Bool
    let visible: Bool
    @Binding var rules: [String: AppProfileRule]
    var automaticProfiles = true
    var fallbackStyle: TextStyle = .formal
    var defaultFillers = false

    private struct App: Identifiable {
        let id: String
        let name: String
    }

    private var runningApps: [App] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier,
                  let name = app.localizedName else { return nil }
            let id = AppContextResolver.normalizeBundleID(bundleID)
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return App(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let runningApps = runningApps
        Section("Профили приложений") {
            Menu("Добавить приложение") {
                ForEach(runningApps) { app in
                    Button(app.name) { add(app.id) }
                        .disabled(rules[app.id] != nil)
                }
                Divider()
                Button("Выбрать файл .app…", action: chooseApplication)
            }

            ForEach(rules.keys.sorted(), id: \.self) { bundleID in
                let context = AppContextResolver.resolve(
                    bundleID: bundleID,
                    enabled: automaticProfiles,
                    fallbackStyle: fallbackStyle,
                    rules: rules
                )
                DisclosureGroup {
                    if let category = context.matchedCategory {
                        LabeledContent("Категория", value: category)
                    }
                    preference("Заглавные в начале предложения", for: bundleID, keyPath: \.capital)
                    preference("Конечная точка", for: bundleID, keyPath: \.period)
                    preference("Плавная вставка", for: bundleID, keyPath: \.smooth)
                    preference("Приватная диктовка", for: bundleID, keyPath: \.privateMode)
                    preference("Убирать слова-паразиты", for: bundleID, keyPath: \.fillers)
                    preference("Словарь диктовки", for: bundleID, keyPath: \.dictionary)

                    TextField("Свои замены", text: replacements(for: bundleID), axis: .vertical)
                        .lineLimit(2...5)
                        .disabled(context.rule.dictionary == false)
                    Text("Одна замена на строку, например «репозиторий = GitHub».")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    preview(context)
                    Button("Сбросить профиль") { rules.removeValue(forKey: bundleID) }
                } label: {
                    HStack {
                        if let icon = icons.images[bundleID] {
                            Image(nsImage: icon).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                        } else {
                            Image(systemName: "app.dashed").help("Приложение не найдено")
                        }
                        if let name = displayName(for: bundleID, among: runningApps) {
                            VStack(alignment: .leading) {
                                Text(name)
                                Text(bundleID).font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Text(bundleID)
                        }
                    }
                }
            }
        }
        .onChange(of: rules.keys.sorted(), initial: true) { _, ids in if visible { icons.refresh(ids) } }
        .onChange(of: visible) { _, shown in if shown { icons.refresh(rules.keys.sorted()) } }
    }

    private func preference(_ label: String, for bundleID: String, keyPath: WritableKeyPath<AppProfileRule, Bool?>) -> some View {
        let context = AppContextResolver.resolve(bundleID: bundleID, enabled: automaticProfiles, fallbackStyle: fallbackStyle, rules: rules)
        let category = keyPath == \.capital || keyPath == \.period ? context.matchedCategory : nil
        let inherited = category ?? "Общие настройки"
        let source = keyPath == \.privateMode && privateMode
            ? "Приватность включена для всех приложений"
            : context.rule[keyPath: keyPath] == nil ? inherited : "Для этого приложения"
        return Picker(selection: Binding(
            get: { rules[bundleID]?[keyPath: keyPath] },
            set: { rules[bundleID]?[keyPath: keyPath] = $0 }
        )) {
            Text("Наследовать").tag(Optional<Bool>.none)
            Text("Вкл.").tag(Optional(true))
            Text("Выкл.").tag(Optional(false))
        } label: {
            VStack(alignment: .leading) {
                Text(label)
                Text(source).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func replacements(for bundleID: String) -> Binding<String> {
        Binding(
            get: { rules[bundleID]?.replacements ?? "" },
            set: { rules[bundleID]?.replacements = $0.isEmpty ? nil : $0 }
        )
    }

    private func preview(_ context: AppContextResolution) -> some View {
        let example = "ээ, репозиторий готов. проверка завтра."
        let formatted = TextFormatter.format(
            example,
            style: context.style,
            removeFillerWords: defaultFillers,
            profile: context.profile,
            rule: context.rule
        )
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Пример до обработки", value: example)
            LabeledContent("После обработки", value: formatted)
        }
    }

    private func displayName(for bundleID: String, among runningApps: [App]) -> String? {
        if let app = runningApps.first(where: { $0.id == AppContextResolver.normalizeBundleID(bundleID) }) {
            return app.name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path)
        }
        return nil
    }

    private func add(_ bundleID: String) {
        let id = AppContextResolver.normalizeBundleID(bundleID)
        guard !id.isEmpty,
              !rules.keys.contains(where: { AppContextResolver.normalizeBundleID($0) == id }) else { return }
        rules[id] = AppProfileRule()
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = "Выбрать приложение"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let id = Bundle(url: url)?.bundleIdentifier {
            add(id)
        } else {
            let alert = NSAlert()
            alert.messageText = "У приложения нет идентификатора"
            alert.informativeText = "Выбери другое приложение."
            alert.runModal()
        }
    }
}
