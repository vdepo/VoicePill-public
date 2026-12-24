import AppKit
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Система"
        case .dark: return "Тёмная"
        case .light: return "Светлая"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

enum AccentTheme: String, CaseIterable, Identifiable {
    case monochrome
    case blue
    case garnet
    case green
    case purple
    case amber

    var title: String {
        switch self {
        case .monochrome: "Графит"
        case .blue: "Синий"
        case .garnet: "Гранат"
        case .green: "Зелёный"
        case .purple: "Фиолетовый"
        case .amber: "Янтарный"
        }
    }

    var tint: Color {
        switch self {
        case .monochrome: .gray
        case .blue: .blue
        case .garnet: Color(red: 0.81, green: 0.16, blue: 0.34)
        case .green: .green
        case .purple: .purple
        case .amber: .orange
        }
    }

    var id: String { rawValue }
}

/// Legacy enum kept for AppState / SettingsBackup backward compatibility.
enum GlassStyle: String, CaseIterable, Identifiable {
    case clear
    case balanced
    case frosted

    var id: String { rawValue }

    var intensityValue: Double {
        switch self {
        case .clear: return 0.0
        case .balanced: return 0.5
        case .frosted: return 1.0
        }
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case modelsAndDictation
    case history
    case dictionary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Основные"
        case .modelsAndDictation: return "Модели и диктовка"
        case .history: return "История"
        case .dictionary: return "Словарь"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .modelsAndDictation: return "waveform.and.mic"
        case .history: return "clock.arrow.circlepath"
        case .dictionary: return "text.book.closed"
        }
    }
}

@MainActor
final class SettingsNavigationModel: ObservableObject {
    let shortcutWarning = ShortcutWarning()
    let profileIcons = ProfileIcons()
    let dashboard = DashboardModel()
    let pillPreview = PillPreviewModel()
    private let defaults: UserDefaults
    private static let key = "voicepill.lastSettingsSection"
    @Published var query = ""
    @Published var destination: SettingsTarget?
    @Published var selectedSection: SettingsSection {
        didSet { defaults.set(selectedSection.rawValue, forKey: Self.key) }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selectedSection = SettingsSection(rawValue: defaults.string(forKey: Self.key) ?? "") ?? .general
    }
    func open(_ target: SettingsTarget) {
        query = ""
        if target == .history { historyFilter.selectedID = nil }
        selectedSection = target.section
        destination = target
    }
    @Published var isWindowVisible: Bool = false
    let historyCopyFeedback = HistoryCopyFeedbackModel()
    let historyFilter = HistoryFilterModel()
}

/// One system surface per panel. Content, not the window, supplies its silhouette.
struct OverlayChrome<S: InsettableShape>: ViewModifier {
    let shape: S
    var winter = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if contrast == .increased || reduceTransparency {
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(.primary, lineWidth: 1).allowsHitTesting(false)
                    }
                }
        } else if #available(macOS 26.0, *) {
            content.glassEffect(winter ? .regular.tint(.cyan.opacity(0.16)) : .regular, in: shape)
        } else {
            content
                .background {
                    shape.fill(.ultraThinMaterial)
                        .overlay { if winter { shape.fill(.cyan.opacity(0.08)) } }
                        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
                }
        }
    }
}

struct WinterSnowOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var paused: Bool = false
    @Environment(\.controlActiveState) private var active
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    static let accentColor = Color.cyan

    private struct Flake {
        let xFraction: Double
        let speed: Double
        let radius: Double
        let swayAmplitude: Double
        let swayFrequency: Double
        let phase: Double
        let opacity: Double
    }

    private static let flakes: [Flake] = (0..<34).map { index in
        let i = Double(index)
        let x = ((i * 0.61803398875).truncatingRemainder(dividingBy: 1.0))
        let speed = 16.0 + (i * 7.3).truncatingRemainder(dividingBy: 22.0)
        let radius = 1.2 + (i * 0.53).truncatingRemainder(dividingBy: 2.2)
        let swayAmp = 6.0 + (i * 3.1).truncatingRemainder(dividingBy: 12.0)
        let swayFreq = 0.5 + (i * 0.17).truncatingRemainder(dividingBy: 0.9)
        let phase = i * 1.37
        let opacity = 0.22 + (i * 0.09).truncatingRemainder(dividingBy: 0.35)
        return Flake(
            xFraction: x,
            speed: speed,
            radius: radius,
            swayAmplitude: swayAmp,
            swayFrequency: swayFreq,
            phase: phase,
            opacity: opacity
        )
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Self.accentColor.opacity(colorScheme == .dark ? 0.11 : 0.08),
                    .clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused || reduceMotion || active == .inactive || contrast == .increased)) { context in
                Canvas { canvasContext, size in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let height = max(size.height, 1)
                    let width = max(size.width, 1)
                    let baseColor = colorScheme == .dark
                        ? Color.white
                        : Self.accentColor

                    for flake in Self.flakes {
                        let yTravel = (t * flake.speed + flake.phase * 35.0)
                            .truncatingRemainder(dividingBy: height + 20.0)
                        let y = yTravel - 10.0
                        let sway = sin(t * flake.swayFrequency + flake.phase) * flake.swayAmplitude
                        let x = flake.xFraction * width + sway
                        let rect = CGRect(
                            x: x - flake.radius,
                            y: y - flake.radius,
                            width: flake.radius * 2,
                            height: flake.radius * 2
                        )
                        canvasContext.fill(
                            Path(ellipseIn: rect),
                            with: .color(baseColor.opacity(flake.opacity))
                        )
                    }
                }
            }
        }
        .ignoresSafeArea()
        .opacity(contrast == .increased ? 0 : 1)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

extension AppState {
    var controlTint: Color { settings.controlTint }
}
