import AppKit
import Foundation

enum DockPolicy: Equatable, Sendable {
    case regular
    case accessory
}

/// Pure policy resolver for Dock & Cmd+Tab visibility (unit-testable without AppKit).
enum DockPolicyCalculator {
    static func desiredPolicy(showInDockPermanently: Bool, settingsWindowVisible: Bool) -> DockPolicy {
        (showInDockPermanently || settingsWindowVisible) ? .regular : .accessory
    }
}

/// Coordinates NSApp activation policy with the Settings window lifecycle and the user's Dock preference.
@MainActor
final class DockVisibilityController: NSObject, NSWindowDelegate {
    private(set) var showInDockPermanently: Bool = false
    private(set) var isSettingsWindowVisible: Bool = false
    var onSettingsWindowRenderVisibilityChanged: ((Bool) -> Void)?
    private var currentPolicy: DockPolicy?
    private weak var settingsWindow: NSWindow?

    func applyInitialPolicy(showInDock: Bool) {
        showInDockPermanently = showInDock
        applyPolicyIfNeeded()
    }

    func setShowInDockPermanently(_ enabled: Bool) {
        showInDockPermanently = enabled
        applyPolicyIfNeeded()
    }

    func attachSettingsWindow(_ window: NSWindow) {
        settingsWindow = window
        window.delegate = self
    }

    func settingsWindowWillOpen(_ window: NSWindow) {
        settingsWindow = window
        let wasAccessory = currentPolicy != .regular
        isSettingsWindowVisible = true
        applyPolicyIfNeeded()

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if wasAccessory {
            // Ensure focus lands cleanly after transitioning from .accessory to .regular.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, self.isSettingsWindowVisible else { return }
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
            }
        }
        notifyRenderVisibility(isVisible: !window.isMiniaturized)
    }

    func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow,
           let settings = settingsWindow,
           closed !== settings {
            return
        }
        isSettingsWindowVisible = false
        notifyRenderVisibility(isVisible: false)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isSettingsWindowVisible else { return }
            self.applyPolicyIfNeeded()
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard isTargetSettingsWindow(notification) else { return }
        notifyRenderVisibility(isVisible: false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard isTargetSettingsWindow(notification), let window = settingsWindow else { return }
        notifyRenderVisibility(isVisible: isSettingsWindowVisible && window.occlusionState.contains(.visible))
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard isTargetSettingsWindow(notification), let window = settingsWindow else { return }
        let visible = isSettingsWindowVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        notifyRenderVisibility(isVisible: visible)
    }

    private func isTargetSettingsWindow(_ notification: Notification) -> Bool {
        guard let window = notification.object as? NSWindow,
              let settings = settingsWindow else {
            return false
        }
        return window === settings
    }

    private func notifyRenderVisibility(isVisible: Bool) {
        onSettingsWindowRenderVisibilityChanged?(isVisible)
    }

    private func applyPolicyIfNeeded() {
        let desired = DockPolicyCalculator.desiredPolicy(
            showInDockPermanently: showInDockPermanently,
            settingsWindowVisible: isSettingsWindowVisible
        )
        guard desired != currentPolicy else { return }
        currentPolicy = desired

        let nsPolicy: NSApplication.ActivationPolicy = (desired == .regular) ? .regular : .accessory
        NSApp.setActivationPolicy(nsPolicy)
    }
}
