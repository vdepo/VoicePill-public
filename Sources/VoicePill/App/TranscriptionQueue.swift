import AppKit

struct FileDecodeDeferred: Error {}

@MainActor protocol FileTranscriptionContext: AnyObject {
    var phase: DictationPhase { get }
    var selectedASRModel: ASRModelOption { get }
    var privateMode: Bool { get }
    func ensureModelReady(for target: ASRModelOption) async throws
    func decodeFileChunk(_ samples: [Float], model: ASRModelOption) async throws -> String
    func formatFileText(_ raw: String) async -> String
    func recordFileHistory(_ text: String, model: ASRModelOption, duration: Double)
}

extension AppState: FileTranscriptionContext {
    func decodeFileChunk(_ samples: [Float], model: ASRModelOption) async throws -> String {
        try await engine.transcribeRaw(samples: samples, for: model, priority: .backgroundFile, beforeDecode: { [weak self] in
            guard await self?.phase == .idle else { throw FileDecodeDeferred() }
        })
    }

    func formatFileText(_ raw: String) async -> String {
        let entries = smartDictionaryEntries.filter { !$0.isTemplate }
        let style = textStyle, legacy = entries.isEmpty ? customEnglishDictionary : ""
        let strip = removeFillerWords, fillers = customFillerWords, punctuation = fixRussianPunctuation
        return await Task.detached(priority: .utility) {
            ParakeetEngine.postProcess(raw, style: style, customEnglishDictionary: legacy,
                smartDictionaryEntries: entries, removeFillerWords: strip, customFillerWords: fillers,
                fixRussianPunctuation: punctuation)
        }.value
    }

    func recordFileHistory(_ text: String, model: ASRModelOption, duration: Double) {
        historyStore.add(text: text, modelName: model.shortName, source: .file, duration: duration, status: "Готово")
    }
}

struct FileJob: Identifiable {
    let id = UUID()
    let url: URL
    var tracks = [String]()
    var selectedTrack = 0
    var duration = 0.0
    var progress = 0.0
    var status = "Проверка файла"
    var outputs = [URL]()
    var canRetry = false
    var canCancel = true
    var result: (text: String, cues: [TranscriptCue], model: ASRModelOption, isPrivate: Bool)?
    var pending = true
}

@MainActor final class TranscriptionQueue: ObservableObject {
    @Published private(set) var jobs = [FileJob]()
    @Published var directory: URL?
    @Published var formats: Set<TranscriptFormat> = [.md]
    @Published private(set) var running = false
    @Published var paused = false {
        didSet {
            if oldValue != paused { notifyStateChanged() }
        }
    }
    private(set) var exportOnly = false
    // Ephemeral: one explicit grant per batch, never stored in defaults or backups.
    @Published var allowsBackgroundDecoding = false {
        didSet { if oldValue != allowsBackgroundDecoding { consentGeneration &+= 1 } }
    }
    private var consentGeneration: UInt64 = 0
    private weak var app: (any FileTranscriptionContext)?
    private var activeID: UUID?
    private var active: Task<Void, Error>?
    private var probes = [UUID: Task<Void, Never>]()
    private var stateWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private static let maxRetainedCompletedJobs = 50
    init(app: any FileTranscriptionContext) { self.app = app }

    func notifyStateChanged() {
        let waiters = stateWaiters
        stateWaiters.removeAll()
        for continuation in waiters.values {
            continuation.resume()
        }
    }

    func clearCompleted() {
        jobs.removeAll { !$0.pending && $0.id != activeID && !$0.canCancel }
    }

    var hasDestination: Bool { directory != nil && !formats.isEmpty }

    var canStart: Bool {
        guard !running, hasDestination else { return false }
        let pending = jobs.filter(\.pending)
        return !pending.isEmpty && pending.allSatisfy {
            !$0.tracks.isEmpty && ($0.result != nil || allowsBackgroundDecoding)
        }
    }

    func canRetry(_ job: FileJob) -> Bool {
        !running && hasDestination && job.canRetry && (job.result != nil || allowsBackgroundDecoding)
    }

    func add(_ urls: [URL]) {
        if urls.contains(where: \.isFileURL) {
            allowsBackgroundDecoding = false
            trimCompletedJobsIfNeeded()
        }
        for url in urls where url.isFileURL {
            let item = FileJob(url: url)
            jobs.append(item)
            probe(jobs.count - 1)
        }
    }

    private func trimCompletedJobsIfNeeded() {
        guard !running else { return }
        let completedIndices = jobs.indices.filter { !jobs[$0].pending && jobs[$0].id != activeID && !jobs[$0].canCancel }
        let excess = completedIndices.count - Self.maxRetainedCompletedJobs
        guard excess > 0 else { return }
        let dropIDs = Set(completedIndices.prefix(excess).map { jobs[$0].id })
        jobs.removeAll { dropIDs.contains($0.id) }
    }

    private func probe(_ index: Int, retry: Bool = false) {
        let item = jobs[index]
        let wasPrivate = app?.privateMode ?? true
        let destination = directory, selectedFormats = formats
        let grant = consentGeneration
        probes[item.id] = Task { [weak self] in
            do {
                let info = try await StreamingMedia.info(item.url)
                guard !Task.isCancelled, let self else { return }
                self.jobs[index].tracks = info.tracks
                self.jobs[index].duration = info.duration
                self.jobs[index].status = "В очереди"
                if retry, grant == self.consentGeneration, info.tracks.count == 1,
                   destination == self.directory, selectedFormats == self.formats {
                    self.startBatch([index], wasPrivate: wasPrivate)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if retry, self?.consentGeneration == grant { self?.allowsBackgroundDecoding = false }
                self?.fail(index, error)
            }
            self?.probes[item.id] = nil
        }
    }

    func select(_ id: UUID, track: Int) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].pending,
              jobs[i].tracks.indices.contains(track), jobs[i].result == nil else { return }
        jobs[i].selectedTrack = track
    }

    func cancel(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].canCancel else { return }
        if !running { allowsBackgroundDecoding = false }
        probes.removeValue(forKey: id)?.cancel()
        if activeID == id {
            jobs[i].canCancel = false
            jobs[i].status = "Отмена…"
            active?.cancel()
            return
        }
        jobs[i].pending = false
        jobs[i].canCancel = false
        jobs[i].canRetry = true
        jobs[i].status = "Отменено"
    }

    func retry(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }),
              canRetry(jobs[i]), activeID != id else { return }
        jobs[i].pending = true
        jobs[i].canCancel = true
        jobs[i].canRetry = false
        jobs[i].status = "В очереди"
        if jobs[i].result == nil {
            jobs[i].progress = 0
            jobs[i].tracks = []
            jobs[i].selectedTrack = 0
            jobs[i].status = "Проверка файла"
            probe(i, retry: true)
        } else {
            startBatch([i])
        }
    }

    private func fail(_ i: Int, _ error: Error) {
        if error is CancellationError { jobs[i].result = nil }
        jobs[i].pending = false
        jobs[i].canRetry = true
        jobs[i].canCancel = false
        jobs[i].status = error is CancellationError ? "Отменено" : error.localizedDescription
    }

    func start() {
        guard canStart else { return }
        startBatch(jobs.indices.filter { jobs[$0].pending })
    }

    // Only process the items approved at Start. Finder may add new URLs while this batch runs.
    private func startBatch(_ indices: [Int], wasPrivate: Bool = false) {
        guard !running, let directory, !formats.isEmpty,
              allowsBackgroundDecoding || indices.allSatisfy({ jobs[$0].result != nil }) else { return }
        exportOnly = indices.allSatisfy { jobs[$0].result != nil }
        allowsBackgroundDecoding = false
        let formats = formats
        let privateBatch = wasPrivate || app?.privateMode != false
        running = true
        Task {
            defer {
                paused = false
                exportOnly = false
                running = false
            }
            for i in indices {
                let id = jobs[i].id
                guard jobs[i].pending else { continue }
                jobs[i].pending = false
                activeID = id
                let worker = Task { try await self.run(i, directory: directory, formats: formats, privateBatch: privateBatch) }
                active = worker
                do { try await worker.value } catch { fail(i, error) }
                activeID = nil
                active = nil
            }
        }
    }

    private func waitForDictation(_ i: Int, app: any FileTranscriptionContext) async throws {
        while paused || app.phase != .idle {
            try Task.checkCancellation()
            let status = paused ? "Пауза" : "Ожидание диктовки"
            if jobs[i].status != status { jobs[i].status = status }
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if !self.paused && app.phase == .idle || Task.isCancelled {
                        continuation.resume()
                    } else {
                        self.stateWaiters[waiterID] = continuation
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.stateWaiters.removeValue(forKey: waiterID)?.resume()
                }
            }
        }
        try Task.checkCancellation()
        jobs[i].status = "Распознавание"
    }

    private func run(_ i: Int, directory: URL, formats: Set<TranscriptFormat>, privateBatch: Bool) async throws {
        guard let app else { throw CancellationError() }
        let job = jobs[i]
        let model = app.selectedASRModel
        let isPrivate = privateBatch || app.privateMode
        if job.result == nil {
            try await waitForDictation(i, app: app)
            try await app.ensureModelReady(for: model)
            try Task.checkCancellation()
            let stream = try await StreamingMedia(job.url, track: job.selectedTrack, subtitles: formats.contains(.srt) || formats.contains(.vtt))
            var cues = [TranscriptCue]()
            while true {
                try await waitForDictation(i, app: app)
                guard let segment = try await stream.next() else { break }
                try await waitForDictation(i, app: app)
                if segment.samples.count >= 1600 && segment.start < job.duration {
                    let raw: String
                    while true {
                        do {
                            raw = try await app.decodeFileChunk(segment.samples, model: model)
                            break
                        } catch is FileDecodeDeferred {
                            try await waitForDictation(i, app: app)
                        }
                    }
                    try Task.checkCancellation()
                    if !raw.isEmpty {
                        cues.append(.init(start: segment.start, end: min(job.duration, segment.end), text: raw))
                    }
                }
                jobs[i].progress = min(1, segment.end / job.duration)
            }
            try Task.checkCancellation()
            let raw = cues.map(\.text).joined(separator: " ")
            let text = await app.formatFileText(raw)
            try Task.checkCancellation()
            guard !text.isEmpty else { throw AudioFileTranscriber.TranscribeError.emptyAudio }
            jobs[i].result = (text, cues, model, isPrivate || app.privateMode)
        }
        try Task.checkCancellation()
        // A retry can reuse a previous non-private decode. Keep the stricter
        // privacy choice even if this export fails and is retried again.
        if isPrivate { jobs[i].result?.isPrivate = true }
        guard let result = jobs[i].result else { return }
        jobs[i].status = "Экспорт"
        let export = Task.detached(priority: .utility) {
            try TranscriptExporter.save(text: result.text, cues: result.cues, duration: job.duration,
                baseName: job.url.deletingPathExtension().lastPathComponent, directory: directory, formats: formats)
        }
        let urls = try await withTaskCancellationHandler(operation: { try await export.value }, onCancel: { export.cancel() })
        // An exclusive publication can finish just before cancellation reaches us.
        // Never hide already committed files or write history for a cancelled/private job.
        if !Task.isCancelled && !isPrivate && !result.isPrivate && !app.privateMode {
            app.recordFileHistory(result.text, model: result.model, duration: job.duration)
        }
        jobs[i].outputs = urls
        jobs[i].status = "Готово"
        jobs[i].result = nil
        jobs[i].progress = 1
        jobs[i].canCancel = false
        jobs[i].canRetry = false
    }
}
