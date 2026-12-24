import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class QueueWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var queue: TranscriptionQueue?

    func windowWillClose(_ notification: Notification) {
        queue?.allowsBackgroundDecoding = false
        if let hosting = window?.contentViewController as? NSHostingController<AnyView> {
            hosting.rootView = AnyView(EmptyView())
        }
    }

    func show(queue: TranscriptionQueue, app: AppState) {
        self.queue = queue
        let view = AnyView(TranscriptionQueueView(queue: queue, app: app))
        if window == nil {
            let hosting = NSHostingController(rootView: view)
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.delegate = self
            newWindow.title = "Очередь расшифровки"
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.contentMinSize = TranscriptionQueueContent.minimumSize
            newWindow.setContentSize(NSSize(width: 640, height: 460))
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            window = newWindow
        } else if let hosting = window?.contentViewController as? NSHostingController<AnyView> {
            hosting.rootView = view
        }

        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

@MainActor
struct TranscriptionQueueView: View {
    @ObservedObject var queue: TranscriptionQueue
    @ObservedObject var app: AppState

    var body: some View {
        TranscriptionQueueContent(queue: queue)
            .preferredColorScheme(app.appTheme.colorScheme)
            .tint(app.controlTint)
    }
}

@MainActor
struct TranscriptionQueueContent: View {
    static let minimumSize = NSSize(width: 520, height: 390)
    @ObservedObject var queue: TranscriptionQueue

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Файлы") {
                    if queue.jobs.isEmpty {
                        ContentUnavailableView(
                            "Очередь пуста",
                            systemImage: "waveform",
                            description: Text("Перетащите сюда аудио или видео либо нажмите ⌘O.")
                        )
                    } else {
                        ForEach(queue.jobs) { job in
                            jobRow(job)
                        }
                    }
                }
                Section("Экспорт") {
                    exportControls
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Добавить файлы…", systemImage: "plus", action: chooseFiles)
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(queue.running)
                Spacer()
                if queue.running && queue.exportOnly {
                    ProgressView().controlSize(.small)
                } else if queue.running {
                    Button(
                        queue.paused ? "Продолжить" : "Приостановить",
                        systemImage: queue.paused ? "play.fill" : "pause.fill"
                    ) {
                        queue.paused.toggle()
                    }
                } else {
                    Button("Начать расшифровку", action: queue.start)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!queue.canStart)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        // The hosting controller measures the wrapped consent text at zero width
        // otherwise and overrides the window minimum with a screen-tall result.
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !queue.running, !files.isEmpty else { return false }
            queue.add(files)
            return true
        }
    }

    @ViewBuilder
    private var exportControls: some View {
        LabeledContent("Папка") {
            HStack {
                if let directory = queue.directory {
                    Text((directory.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(directory.path)
                } else {
                    Text("Не выбрана").foregroundStyle(.secondary)
                }
                Button("Выбрать…", systemImage: "folder", action: chooseDirectory)
                    .disabled(queue.running)
                    .accessibilityLabel("Выбрать папку экспорта")
            }
        }

        LabeledContent("Форматы") {
            HStack(spacing: 14) {
                ForEach(TranscriptFormat.allCases, id: \.self) { format in
                    Toggle(format.rawValue.uppercased(), isOn: formatSelection(format))
                }
            }
            .toggleStyle(.checkbox)
            .disabled(queue.running)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Форматы экспорта")
        }

        if queue.formats.contains(.srt) || queue.formats.contains(.vtt) {
            Text("Субтитры привязаны к границам звуковых фрагментов. Время приблизительное.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if queue.running {
            Text(queue.exportOnly ? "Сохраняем готовую расшифровку…" : "Пауза остановит обработку после текущего фрагмента.")
                .font(.caption).foregroundStyle(.secondary)
        } else if queue.jobs.contains(where: { ($0.pending || $0.canRetry) && $0.result == nil }) {
            Toggle(isOn: $queue.allowsBackgroundDecoding) {
                Text("Разрешить фоновую расшифровку для этого запуска")
                Text("При диктовке может потребоваться дождаться конца текущего фрагмента.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func jobRow(_ job: FileJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(job.url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(job.url.path)
                    .layoutPriority(1)

                Spacer(minLength: 0)

                if job.duration.isFinite, job.duration > 0,
                   let duration = Self.durationFormatter.string(from: job.duration) {
                    Text(duration)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if job.tracks.count > 1 {
                Picker("Аудиодорожка", selection: Binding(
                    get: { job.selectedTrack },
                    set: { queue.select(job.id, track: $0) }
                )) {
                    ForEach(job.tracks.indices, id: \.self) { index in
                        Text(job.tracks[index]).tag(index)
                    }
                }
                .lineLimit(1)
                .disabled(queue.running || !job.canCancel)
            }

            ProgressView(value: job.progress) {
                Text(job.status)
                    .font(.subheadline)
            } currentValueLabel: {
                Text(job.progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
            }

            if job.canCancel || job.canRetry || !job.outputs.isEmpty {
                HStack {
                    if job.canCancel {
                        Button("Отменить") { queue.cancel(job.id) }
                    }
                    if job.canRetry {
                        Button(job.result == nil ? "Повторить" : "Повторить экспорт") { queue.retry(job.id) }
                            .disabled(!queue.canRetry(job))
                    }
                    if !job.outputs.isEmpty {
                        Button("Показать в Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting(job.outputs)
                        }
                    }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 6)
    }

    private func formatSelection(_ format: TranscriptFormat) -> Binding<Bool> {
        Binding(
            get: { queue.formats.contains(format) },
            set: { enabled in
                if enabled {
                    queue.formats.insert(format)
                } else {
                    queue.formats.remove(format)
                }
            }
        )
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Добавить аудио и видео"
        panel.prompt = "Добавить"
        panel.allowedContentTypes = [.audio, .movie, .video]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        queue.add(panel.urls)
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Папка экспорта"
        panel.prompt = "Выбрать"
        panel.directoryURL = queue.directory
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        queue.directory = directory
    }

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .positional
        formatter.zeroFormattingBehavior = .pad
        return formatter
    }()
}
