import AppKit
import ApplicationServices
import AVFoundation
import Foundation

@MainActor
final class PermissionsManager: ObservableObject {
    @Published private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined
    @Published private(set) var accessibilityGranted: Bool = false

    var onAccessibilityBecameGranted: (() -> Void)?
    var onAccessibilityRevoked: (() -> Void)?

    private var activationObserver: NSObjectProtocol?
    private var accessibilityObserver: NSObjectProtocol?
    private var pollingTask: Task<Void, Never>?
    private var pollingGeneration: UInt64 = 0

    var microphoneGranted: Bool {
        microphoneStatus == .authorized
    }

    init() {
        refresh()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                try? await Task.sleep(nanoseconds: 150_000_000)
                self?.refresh()
            }
        }
    }

    deinit {
        pollingTask?.cancel()
        if let observer = activationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    func startMissingPermissionsPolling() {
        guard !(microphoneGranted && accessibilityGranted) else {
            stopMissingPermissionsPolling()
            return
        }
        guard pollingTask == nil else { return }
        pollingGeneration &+= 1
        let gen = pollingGeneration
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self, !Task.isCancelled else { break }
                self.refresh()
                if self.microphoneGranted && self.accessibilityGranted {
                    break
                }
            }
            if let self, self.pollingGeneration == gen {
                self.pollingTask = nil
            }
        }
    }

    func stopMissingPermissionsPolling() {
        pollingGeneration &+= 1
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refresh() {
        let wasAccessible = accessibilityGranted
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        let nowAccessible = AXIsProcessTrustedWithOptions(options)
        accessibilityGranted = nowAccessible

        if !wasAccessible && nowAccessible {
            onAccessibilityBecameGranted?()
        } else if wasAccessible && !nowAccessible {
            onAccessibilityRevoked?()
        }
    }

    func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        case .denied, .restricted:
            openMicrophoneSettings()
        case .authorized:
            refresh()
        @unknown default:
            refresh()
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh()
        }
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}
