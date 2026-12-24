import AppKit
import SwiftUI

/// The overlay finish is independent of the app theme and legacy glass intensity.
enum PillAppearance: String, CaseIterable, Codable, Sendable {
    case black
    case clearGlass = "glass"

    var title: String { self == .black ? "Чёрная" : "Стеклянная" }
    static let key = "pillAppearance"

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .black
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key)
    }
}

/// A borderless panel has no in-window content behind it. Ask AppKit to blend
/// with the actual desktop there; previews instead use their own SwiftUI scene.
private struct PillBackdrop: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.cornerCurve = .continuous
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = radius
    }
}

struct PillChrome: ViewModifier {
    let appearance: PillAppearance
    let radius: CGFloat
    let winter: Bool
    let overDesktop: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private var solid: Bool { contrast == .increased || reduceTransparency }

    func body(content: Content) -> some View {
        let glass = appearance == .clearGlass && !solid
        content
            .clipShape(shape)
            .background {
                if glass {
                    clearSurface
                } else {
                    blackSurface
                }
            }
            // Keep the waveform and text light without changing the enclosing window.
            .environment(\.colorScheme, .dark)
    }

    /// The original black face and bevel from a6d0625, with a tighter contact shadow.
    private var blackSurface: some View {
        let top = winter ? Color(red: 0.045, green: 0.072, blue: 0.108) : Color(red: 0.065, green: 0.075, blue: 0.095)
        let bottom = winter ? Color(red: 0.024, green: 0.039, blue: 0.064) : Color(red: 0.045, green: 0.052, blue: 0.068)
        return shape
            .fill(LinearGradient(colors: [top.opacity(solid ? 1 : 0.95), bottom.opacity(solid ? 1 : 0.97)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(
                    colors: [.white.opacity(contrast == .increased ? 0.94 : winter ? 0.38 : 0.20),
                             (winter ? Color.cyan : Color(red: 0.65, green: 0.78, blue: 1.0))
                                .opacity(contrast == .increased ? 0.90 : winter ? 0.22 : 0.08)],
                    startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.42), radius: 11, y: 5)
    }

    private var clearSurface: some View {
        ZStack {
            // Darken only the light behind the text, not the entire panel.
            shape.fill(LinearGradient(colors: [.black.opacity(0.08), .black.opacity(0.23)],
                                      startPoint: .top, endPoint: .bottom))
            if #available(macOS 26.0, *) {
                shape.fill(.clear)
                    .glassEffect(winter ? .clear.tint(.cyan.opacity(0.12)) : .clear, in: shape)
            } else {
                if overDesktop {
                    PillBackdrop(radius: radius)
                        .opacity(0.20)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }

            // Keep a thin directional highlight even when the desktop has no texture.
            shape.strokeBorder(LinearGradient(
                colors: [.white.opacity(0.85), .white.opacity(0.15), .white.opacity(0.55)],
                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
    }
}
