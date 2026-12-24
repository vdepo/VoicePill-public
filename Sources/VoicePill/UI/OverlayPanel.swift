import AppKit
import SwiftUI

enum OverlayPosition: String, CaseIterable, Identifiable {
    case bottom
    case top

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottom: return "Снизу по центру"
        case .top: return "Сверху по центру"
        }
    }
}

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayPanelController {
    private let panel: NonActivatingPanel
    private let hostingView: NSHostingView<PillOverlayView?>
    private let surface: PillOverlayView
    private weak var meter: OverlayMeterModel?
    private let panelSize = NSSize(width: 444, height: 136)
    private var isShown = false
    private var hideGeneration: UInt64 = 0
    private var currentPosition: OverlayPosition = .bottom
    private var screenParametersObserver: NSObjectProtocol?

    private static let overlayLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow))
    )
    private static let overlayBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .canJoinAllApplications,
        .ignoresCycle
    ]

    init(appState: AppState, meter: OverlayMeterModel) {
        self.meter = meter
        self.currentPosition = appState.overlayPosition
        surface = PillOverlayView(dictation: appState.dictation, settings: appState.settings, meter: meter)
        hostingView = NSHostingView<PillOverlayView?>(rootView: nil)
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: panelSize)
        hostingView.autoresizingMask = [.width, .height]

        panel = NonActivatingPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hostingView
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.canHide = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = Self.overlayLevel
        panel.collectionBehavior = Self.overlayBehavior
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isShown else { return }
                self.updateFrame(position: self.currentPosition)
            }
        }
    }

    deinit {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func show(position: OverlayPosition) {
        hideGeneration &+= 1
        currentPosition = position
        meter?.isHiding = false
        panel.level = Self.overlayLevel
        panel.collectionBehavior = Self.overlayBehavior
        updateFrame(position: position)
        guard !isShown else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }
        isShown = true
        hostingView.rootView = surface
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func hide(completion: (() -> Void)? = nil) {
        guard isShown else {
            completion?()
            return
        }
        isShown = false
        hideGeneration &+= 1
        let gen = hideGeneration
        meter?.isHiding = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isShown, self.hideGeneration == gen else { return }
                self.panel.orderOut(nil)
                // orderOut alone leaves TimelineView and object subscriptions mounted.
                self.hostingView.rootView = nil
                self.meter?.isHiding = false
                completion?()
            }
        })
    }

    func updatePosition(_ position: OverlayPosition) {
        currentPosition = position
        guard isShown else { return }
        updateFrame(position: position)
    }

    private func updateFrame(position: OverlayPosition) {
        let screen = activeScreen() ?? NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }

        let centeredX = visibleFrame.midX - panelSize.width / 2
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - panelSize.width)
        let x = min(max(centeredX, visibleFrame.minX), maxX)

        let rawY: CGFloat
        switch position {
        case .bottom:
            rawY = visibleFrame.minY
        case .top:
            rawY = visibleFrame.maxY - panelSize.height - 2
        }
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - panelSize.height)
        let y = min(max(rawY, visibleFrame.minY), maxY)

        panel.setFrame(
            NSRect(x: round(x), y: round(y), width: panelSize.width, height: panelSize.height),
            display: true
        )
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let containing = NSScreen.screens.first(where: { screen in
            let f = screen.frame
            return mouseLocation.x >= f.minX && mouseLocation.x <= f.maxX
                && mouseLocation.y >= f.minY && mouseLocation.y <= f.maxY
        }) {
            return containing
        }
        return NSScreen.screens.min { lhs, rhs in
            Self.distanceSquared(from: mouseLocation, to: lhs.frame)
                < Self.distanceSquared(from: mouseLocation, to: rhs.frame)
        }
    }

    private static func distanceSquared(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
