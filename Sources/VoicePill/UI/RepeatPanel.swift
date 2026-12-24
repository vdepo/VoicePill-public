import AppKit
import SwiftUI

@MainActor
final class RepeatPanel {
    private let panel: NonActivatingPanel
    private var hostingView: NSHostingView<RepeatPanelContent>?
    private let width: CGFloat = 396

    init() {
        panel = NonActivatingPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        panel.animationBehavior = .none
    }

    func show(previews: [String], selectedIndex: Int) {
        let content = RepeatPanelContent(previews: previews, selectedIndex: selectedIndex)
        if let hostingView {
            hostingView.rootView = content
        } else {
            let view = NSHostingView(rootView: content)
            hostingView = view
            panel.contentView = view
        }

        guard !panel.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let panelWidth = min(width, frame.width)
        let panelHeight = CGFloat(74 + previews.count * 38)
        panel.setFrame(
            NSRect(x: frame.midX - panelWidth / 2, y: frame.midY - panelHeight / 2, width: panelWidth, height: panelHeight),
            display: true
        )
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct RepeatPanelContent: View {
    let previews: [String]
    let selectedIndex: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Последние диктовки")
                .font(.headline)

            VStack(spacing: 4) {
                ForEach(previews.indices, id: \.self) { index in
                    Text(previews[index])
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .foregroundStyle(index == selectedIndex ? Color.white : Color.primary)
                        .background(
                            index == selectedIndex ? Color.accentColor : Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                }
            }

            Text("↑ ↓  Выбор    ↩  Вставить    esc  Закрыть")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
