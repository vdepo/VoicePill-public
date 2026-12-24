import SwiftUI

struct OverlayPreferences: Codable, Equatable, Sendable {
    enum Mode: String, Codable, CaseIterable { case all, important, off }
    enum Duration: String, Codable, CaseIterable {
        case short, standard, extended
        var multiplier: Double { self == .short ? 0.75 : self == .extended ? 1.6 : 1 }
    }
    var mode: Mode = .all
    var duration: Duration = .standard
    var cancellation = false
    static let key = "overlayNoticePreferences"
    static func load(_ store: UserDefaults = .standard) -> Self {
        guard let data = store.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }
    func save(_ store: UserDefaults = .standard) { store.set(try? JSONEncoder().encode(self), forKey: Self.key) }
    func allows(_ event: OverlayEvent) -> Bool {
        mode != .off && (mode == .all || event.priority >= 2) && (event != .cancelled || cancellation)
    }
}

enum OverlayEvent: CaseIterable, Equatable {
    case sent, repeated, copied, partial, changed, interrupted, protected, unavailable, accessRequired, editorUnavailable
    case noSpeech, cancelled, error, quiet, overload, noSignal, deviceChanged, privacy
    var priority: Int {
        switch self {
        case .protected, .interrupted: return 4
        case .changed, .unavailable, .accessRequired, .editorUnavailable, .error, .noSignal: return 3
        case .partial, .noSpeech, .quiet, .overload, .copied: return 2
        case .sent, .repeated: return 1
        default: return 0
        }
    }
    var seconds: Double {
        switch self {
        case .sent: return 0.8
        case .repeated: return 0.9
        case .copied: return 1.5
        case .privacy: return 1
        case .protected: return 1.8
        case .noSpeech: return 1.5
        case .cancelled: return 0.7
        case .deviceChanged: return 1.3
        default: return 2
        }
    }
    static func delivery(_ status: Delivery, repeating: Bool, partial: Bool) -> Self? {
        switch status {
        case .pending: return nil
        case .sent: return partial ? .partial : repeating ? .repeated : .sent
        case .copied: return .copied
        case .changed: return .changed
        case .interrupted: return .interrupted
        case .protected: return .protected
        case .unavailable: return .unavailable
        case .accessRequired: return .accessRequired
        case .editorUnavailable: return .editorUnavailable
        }
    }
}

/// No transcript, window identity or free-form strings cross this boundary.
@MainActor final class OverlayNotifications: ObservableObject {
    @Published private(set) var visible: OverlayEvent?
    private(set) var operation = UUID()
    private var pending: OverlayEvent?
    private var idle = true
    private var presented = false
    private(set) var cancelling = false
    func cancel() {
        cancelling = true
        submit(.cancelled, for: operation)
    }
    private var timer: Task<Void, Never>?
    private let sleep: (UInt64) async throws -> Void
    var onShow: ((OverlayEvent) -> Void)?
    var onHide: (() -> Void)?
    var settings: OverlayPreferences {
        didSet {
            if let visible, !settings.allows(visible) {
                timer?.cancel()
                timer = nil
                self.visible = nil
                if idle { onHide?() }
            }
        }
    }
    init(settings: OverlayPreferences = .init(),
         sleep: @escaping (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }) {
        self.settings = settings
        self.sleep = sleep
    }
    deinit { timer?.cancel() }

    @discardableResult func begin() -> UUID {
        timer?.cancel()
        timer = nil
        operation = UUID()
        cancelling = false
        pending = nil
        presented = false
        idle = false
        if visible != nil { visible = nil; onHide?() }
        return operation
    }
    func submit(_ event: OverlayEvent, for token: UUID) {
        guard token == operation, !presented, settings.allows(event),
              pending == nil || pending!.priority < event.priority else { return }
        pending = event
        if idle { present() }
    }
    @discardableResult func end(_ token: UUID) -> Bool {
        guard token == operation else { return false }
        idle = true
        present()
        return visible != nil
    }
    func flash(_ event: OverlayEvent) {
        guard settings.allows(event) else { return }
        let token = begin()
        submit(event, for: token)
        end(token)
    }
    private func present() {
        guard !presented, let event = pending, settings.allows(event) else { return }
        let token = operation
        presented = true
        visible = event
        onShow?(event)
        let ns = UInt64((0.2 + event.seconds * settings.duration.multiplier) * 1_000_000_000)
        timer = Task { [weak self, sleep] in
            do { try await sleep(ns) } catch { return }
            guard !Task.isCancelled, let self, self.operation == token, self.idle else { return }
            self.timer = nil
            self.onHide?()
            if self.onHide == nil { self.visible = nil }
        }
    }
    func didHide(_ token: UUID) {
        if token == operation && idle { visible = nil }
    }
}
