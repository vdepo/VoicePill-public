import AppKit
import Foundation

/// Settings persistence layer. Owns coalesced (debounced) UserDefaults writes
/// for high-frequency settings (sliders, smart dictionary) and flushes them
/// on app termination. AppState forwards its settings writes here.
@MainActor
final class SettingsModel: ObservableObject {
    static let debounceInterval: TimeInterval = 0.4

    private let defaults: UserDefaults
    private var pending: [String: Any] = [:]
    private var workItem: DispatchWorkItem?
    private var terminateObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    /// Immediate write (toggles, pickers). Drops any pending value for the key.
    func set(_ value: Any?, forKey key: String) {
        pending.removeValue(forKey: key)
        defaults.set(value, forKey: key)
    }

    /// Debounced write (~400 ms) for values that change continuously.
    func setDebounced(_ value: Any, forKey key: String) {
        pending[key] = value
        workItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flush() }
        }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounceInterval, execute: item)
    }

    func flush() {
        workItem?.cancel()
        workItem = nil
        guard !pending.isEmpty else { return }
        for (key, value) in pending {
            defaults.set(value, forKey: key)
        }
        pending.removeAll()
    }
}
