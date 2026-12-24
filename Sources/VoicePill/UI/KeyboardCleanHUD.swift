import AppKit
import SwiftUI

@MainActor
final class KeyboardCleanHUDController {
    private let panel: NonActivatingPanel
    private let hostingView: NSHostingView<KeyboardCleanHUDView>
    private let panelSize = NSSize(width: 392, height: 84)
    private var isShown = false
    private var screenParametersObserver: NSObjectProtocol?

    private static let hudLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow))
    )
    private static let hudBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .canJoinAllApplications,
        .ignoresCycle
    ]

    init(onUnlock: @escaping () -> Void) {
        let rootView = KeyboardCleanHUDView(onUnlock: onUnlock)
        hostingView = NSHostingView(rootView: rootView)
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
        panel.level = Self.hudLevel
        panel.collectionBehavior = Self.hudBehavior
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.alphaValue = 0

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isShown else { return }
                self.updateFrame()
            }
        }
    }

    deinit {
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
    }

    func show() {
        updateFrame()
        panel.orderFrontRegardless()
        isShown = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    private func updateFrame() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }
        let originX = visibleFrame.midX - panelSize.width / 2
        let originY = visibleFrame.maxY - panelSize.height - 20
        panel.setFrame(NSRect(x: originX, y: originY, width: panelSize.width, height: panelSize.height), display: true)
    }
}

private struct KeyboardCleanHUDView: View {
    let onUnlock: () -> Void

    var body: some View {
        pillContent
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(height: 50)
            .modifier(OverlayChrome(shape: Capsule()))
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pillContent: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.title3)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Чистка клавиатуры")
                    .font(.headline)
                Text("Клавиши заблокированы")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)

            // A solid action inside the single HUD surface avoids glass over glass.
            Button("Разблокировать", action: onUnlock)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .fixedSize()
        }
    }
}
