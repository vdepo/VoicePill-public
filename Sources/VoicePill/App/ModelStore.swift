import AppKit
import Foundation

@MainActor
final class ModelStore: ObservableObject {
    static let selectedASRModelKey = "selectedASRModel"

    let engine: ASREngineRouter
    @Published var modelState: ModelLoadState = .notLoaded
    var onLastErrorChanged: ((String?) -> Void)?

    private let defaults: UserDefaults
    private var modelStatesByOption: [ASRModelOption: ModelLoadState] = [:]
    private var modelLoadTasksByOption: [ASRModelOption: Task<Void, Never>] = [:]
    private var modelLoadTokensByOption: [ASRModelOption: UInt64] = [:]
    private var modelSwitchTask: Task<Void, Never>?

    @Published var selectedASRModel: ASRModelOption {
        didSet {
            guard selectedASRModel != oldValue else { return }
            defaults.set(selectedASRModel.rawValue, forKey: Self.selectedASRModelKey)
            let chosen = selectedASRModel
            modelState = modelStatesByOption[chosen] ?? .notLoaded
            if case .failed(let message) = modelState {
                onLastErrorChanged?(message)
            } else {
                onLastErrorChanged?(nil)
            }
            modelSwitchTask?.cancel()
            modelSwitchTask = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                await self.engine.setActiveModel(chosen)
                guard !Task.isCancelled, self.selectedASRModel == chosen else { return }
                self.loadModelIfNeeded(for: chosen, forceReload: false)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let initialModel: ASRModelOption
        if let savedModel = defaults.string(forKey: Self.selectedASRModelKey),
           let parsedModel = ASRModelOption(rawValue: savedModel) {
            initialModel = parsedModel
        } else {
            initialModel = .defaultModel
            defaults.set(initialModel.rawValue, forKey: Self.selectedASRModelKey)
        }
        self.selectedASRModel = initialModel
        self.engine = ASREngineRouter(initialModel: initialModel)
    }

    var modelCachePath: String {
        engine.cacheDirectory(for: selectedASRModel).path
    }

    func loadModelIfNeeded(forceReload: Bool = false) {
        loadModelIfNeeded(for: selectedASRModel, forceReload: forceReload)
    }

    func loadModelIfNeeded(for target: ASRModelOption, forceReload: Bool = false) {
        let currentState = modelStatesByOption[target] ?? .notLoaded
        if modelLoadTasksByOption[target] != nil {
            if !forceReload || currentState.isBusy {
                if selectedASRModel == target {
                    modelState = currentState
                }
                return
            }
        }
        if currentState.isReady && !forceReload {
            if selectedASRModel == target {
                modelState = .ready
            }
            return
        }

        modelLoadTasksByOption[target]?.cancel()
        let nextToken = (modelLoadTokensByOption[target] ?? 0) &+ 1
        modelLoadTokensByOption[target] = nextToken
        if selectedASRModel == target {
            onLastErrorChanged?(nil)
        }

        modelLoadTasksByOption[target] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.prepareModel(for: target) { [weak self] state in
                    Task { @MainActor in
                        guard let self, self.modelLoadTokensByOption[target] == nextToken else { return }
                        self.modelStatesByOption[target] = state
                        if self.selectedASRModel == target {
                            self.modelState = state
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.modelLoadTokensByOption[target] == nextToken else { return }
                    // Advance token so any already-queued onProgress Task cannot overwrite `.failed`.
                    self.modelLoadTokensByOption[target] = nextToken &+ 1
                    let failed = ModelLoadState.failed(error.localizedDescription)
                    self.modelStatesByOption[target] = failed
                    if self.selectedASRModel == target {
                        self.modelState = failed
                        self.onLastErrorChanged?(error.localizedDescription)
                    }
                    self.modelLoadTasksByOption[target] = nil
                }
                return
            }
            await MainActor.run {
                if self.modelLoadTokensByOption[target] == nextToken {
                    self.modelLoadTasksByOption[target] = nil
                }
            }
        }
    }

    func ensureModelReady(for target: ASRModelOption) async throws {
        if modelStatesByOption[target]?.isReady == true {
            return
        }
        loadModelIfNeeded(for: target)
        try await engine.prepareModel(for: target) { _ in }
    }

    func revealModelCacheInFinder() {
        let url = engine.cacheDirectory(for: selectedASRModel)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
