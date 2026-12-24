import SwiftUI

struct PillOverlayView: View {
    @ObservedObject var dictation: DictationCoordinator
    @ObservedObject var settings: SettingsStore
    @ObservedObject var meter: OverlayMeterModel

    var body: some View {
        PillSurface(meter: meter, notifications: meter.notifications, phase: dictation.phase,
                    position: settings.overlayPosition, winter: settings.winterThemeEnabled,
                    live: settings.showLiveTranscript, animateText: settings.animateLiveText,
                    preferences: settings.overlayPreferences, appearance: settings.pillAppearance, overDesktop: true)
    }
}

enum PillPresentation {
    static let meterInterval: TimeInterval = 1.0 / 30.0
    static let expandedWidth: CGFloat = 376
    static let height: CGFloat = 30
    static let recordingWidth: CGFloat = 68
    static let progressWidth: CGFloat = 54
    static let horizontalInset: CGFloat = 18
    static let liveInset: CGFloat = 14
    static let liveVerticalInset: CGFloat = 10

    static func shouldRender(phase: DictationPhase, hasMessage: Bool, isHiding: Bool) -> Bool {
        phase != .idle || hasMessage || isHiding
    }

    static func previewWidth(available: CGFloat) -> CGFloat {
        min(expandedWidth, max(recordingWidth, available - 2 * horizontalInset))
    }

    static func label(phase: DictationPhase, silent: Bool, event: OverlayEvent?) -> String {
        if let event { return event.presentation.label }
        switch phase {
        case .recording: return silent ? "Запись: нет сигнала микрофона" : "Идёт запись"
        case .transcribing: return "Распознавание речи"
        case .inserting: return "Ввод текста"
        case .idle: return ""
        }
    }

    static func showsSilentMic(silent: Bool, message: OverlayEvent?) -> Bool {
        // The no-signal notification already includes a crossed-out microphone.
        silent && message != .noSignal
    }

    static func historyLevel(_ levels: [Float], bar: Int, barCount: Int) -> CGFloat {
        // The five-bar mini meter uses the newest five values of the nine-sample history.
        let index = max(0, levels.count - barCount) + bar
        return CGFloat(levels.indices.contains(index) ? levels[index] : levels.last ?? 0)
    }

    static func amplitude(energy: CGFloat, harmonic: CGFloat, idle: CGFloat, reduceMotion: Bool) -> CGFloat {
        reduceMotion ? energy : max(energy * harmonic, idle)
    }
}

struct PillSurface: View {
    @ObservedObject var meter: OverlayMeterModel
    @ObservedObject var notifications: OverlayNotifications
    let phase: DictationPhase
    let position: OverlayPosition
    let winter: Bool
    let live: Bool
    let animateText: Bool
    let preferences: OverlayPreferences
    var appearance: PillAppearance = .black
    var overDesktop: Bool = false
    var demonstration: OverlayEvent? = nil
    var expandedWidth: CGFloat = PillPresentation.expandedWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    private var message: OverlayEvent? {
        if let demonstration { return demonstration }
        if phase == .idle { return notifications.visible }
        guard phase == .recording, let warning = meter.inputAlert, preferences.allows(warning) else { return nil }
        return warning
    }

    private let fullEnvelope: [CGFloat] = [
        0.42, 0.62, 0.80, 0.94, 1.0, 0.94, 0.80, 0.62, 0.42
    ]

    private let miniEnvelope: [CGFloat] = [
        0.55, 0.85, 1.0, 0.85, 0.55
    ]

    private var effectivePhase: DictationPhase {
        if phase == .idle && meter.isHiding && message == nil {
            return meter.lastActivePhase
        }
        return phase
    }

    private var shouldShowLiveTail: Bool {
        live
            && !meter.liveText.isEmpty
            && (effectivePhase == .recording || effectivePhase == .transcribing)
    }

    private var verticalAlignment: Alignment {
        position == .bottom ? .bottom : .top
    }

    private var showsSilentMic: Bool {
        PillPresentation.showsSilentMic(silent: meter.isMicSilentWarning, message: message)
    }

    private var compactWidth: CGFloat {
        effectivePhase == .recording ? PillPresentation.recordingWidth : PillPresentation.progressWidth
    }

    private var morph: Animation? {
        reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12)
    }

    var body: some View {
        Group {
            if PillPresentation.shouldRender(phase: phase, hasMessage: message != nil, isHiding: meter.isHiding) {
                islandCapsule
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PillPresentation.label(phase: effectivePhase,
                                                               silent: meter.isMicSilentWarning, event: message))
                    .overlay(alignment: position == .bottom ? .top : .bottom) {
                        if preferences.mode == .off, let notice = meter.inputNotice, effectivePhase == .recording {
                            Label(notice, systemImage: "mic.fill")
                                .font(.caption).lineLimit(1)
                                .padding(.horizontal, 10).frame(height: 26)
                                .modifier(PillChrome(appearance: appearance, radius: 13, winter: winter, overDesktop: overDesktop))
                                .fixedSize().offset(y: position == .bottom ? -32 : 32)
                        }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 22)
                    .padding(.horizontal, PillPresentation.horizontalInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: verticalAlignment)
                    .animation(morph, value: effectivePhase)
                    .animation(morph, value: message)
                    .animation(morph, value: shouldShowLiveTail)
            }
        }
    }

    private var islandCapsule: some View {
        let isExpanded = shouldShowLiveTail
        let radius = isExpanded ? 20 : PillPresentation.height / 2

        return VStack(alignment: .leading, spacing: isExpanded ? 7 : 0) {
            if isExpanded {
                expandedTopRow
            } else if let message {
                HStack(spacing: 0) {
                    if effectivePhase == .recording { compactContent }
                    OverlayNotificationView(event: message)
                        .padding(.leading, effectivePhase == .recording ? 0 : 12)
                        .padding(.trailing, 12)
                }
                .fixedSize(horizontal: true, vertical: false)
            } else {
                compactContent
            }

            if isExpanded {
                LiveTranscriptIslandView(
                    meter: meter,
                    animateText: animateText && !reduceMotion,
                    contentWidth: expandedWidth - 2 * PillPresentation.liveInset
                )
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, isExpanded ? PillPresentation.liveInset : 0)
        .padding(.vertical, isExpanded ? PillPresentation.liveVerticalInset : 0)
        .frame(width: isExpanded ? expandedWidth : message == nil ? compactWidth : nil)
        .frame(minHeight: isExpanded ? nil : PillPresentation.height)
        .modifier(PillChrome(appearance: appearance, radius: radius, winter: winter, overDesktop: overDesktop))
    }

    private var expandedTopRow: some View {
        HStack(spacing: 8) {
            if effectivePhase == .recording && showsSilentMic {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(contrast == .increased ? Color.primary : .orange)
            }

            if let message { OverlayNotificationView(event: message) }
            Spacer(minLength: 8)

            if effectivePhase == .recording {
                CompactIslandWaveformView(
                    levelsModel: meter.levelsModel,
                    envelope: miniEnvelope,
                    barWidth: 2.0,
                    barSpacing: 2.2,
                    maxBarHeight: 14.0
                )
                .frame(width: 24, height: 14)
            } else {
                CompactIslandDotsView(dotSize: 3.6, spacing: 4.0)
                    .frame(width: 24, height: 14)
            }
        }
        .frame(height: 16)
    }

    @ViewBuilder
    private var compactContent: some View {
        switch effectivePhase {
        case .recording:
            if showsSilentMic {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(contrast == .increased ? Color.primary : .orange)
                    .frame(width: PillPresentation.recordingWidth, height: PillPresentation.height)
            } else {
                CompactIslandWaveformView(
                    levelsModel: meter.levelsModel,
                    envelope: fullEnvelope,
                    barWidth: 2.3,
                    barSpacing: 2.4,
                    maxBarHeight: 18.0
                )
                .frame(width: PillPresentation.recordingWidth, height: PillPresentation.height)
            }

        case .transcribing, .inserting:
            CompactIslandDotsView(dotSize: 4.0, spacing: 4.8)
                .frame(width: PillPresentation.progressWidth, height: PillPresentation.height)

        case .idle:
            EmptyView()
        }
    }
}

private struct LiveTranscriptIslandView: View {
    @ObservedObject var meter: OverlayMeterModel
    let animateText: Bool
    let contentWidth: CGFloat

    private let maxTextHeight: CGFloat = 38
    private let trailingAnchorID = "live-text-bottom-anchor"
    private let glyphAnimDuration: TimeInterval = 0.22

    private let textColor = Color.white

    private var singleLineText: String {
        meter.liveText.replacingOccurrences(of: "\n", with: " ")
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    transcriptTextView
                        .frame(width: contentWidth, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.size.height
                        } action: { height in
                            let clamped = max(18, height)
                            if abs(meter.liveContentHeight - clamped) > 0.5 {
                                meter.liveContentHeight = clamped
                            }
                        }

                    Color.clear
                        .frame(width: 1, height: 1)
                        .id(trailingAnchorID)
                }
            }
            .scrollDisabled(true)
            .frame(width: contentWidth, height: min(maxTextHeight, max(18, meter.liveContentHeight)))
            .mask {
                if meter.liveContentHeight > maxTextHeight + 1 {
                    topEdgeFadeMask
                } else {
                    Color.black
                }
            }
            .onAppear {
                proxy.scrollTo(trailingAnchorID, anchor: .bottom)
            }
            .onChange(of: singleLineText) { _, _ in
                Task { @MainActor in
                    if animateText {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(trailingAnchorID, anchor: .bottom)
                        }
                    } else {
                        proxy.scrollTo(trailingAnchorID, anchor: .bottom)
                    }
                }
            }
        }
        .frame(width: contentWidth, alignment: .bottomLeading)
        .animation(animateText ? .easeOut(duration: 0.16) : nil, value: singleLineText)
    }

    @ViewBuilder
    private var transcriptTextView: some View {
        if animateText && !meter.liveAnimatedTail.isEmpty {
            TimelineView(
                .animation(
                    minimumInterval: 1.0 / 30.0,
                    paused: Date.timeIntervalSinceReferenceDate > meter.liveAnimationEndTime
                )
            ) { context in
                let now = context.date.timeIntervalSinceReferenceDate
                animatedText(at: now)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
            }
        } else {
            Text(singleLineText)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(textColor)
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
        }
    }

    private func animatedText(at now: TimeInterval) -> Text {
        var result = Text(meter.liveStablePrefix)
            .foregroundColor(textColor)

        for entry in meter.liveAnimatedTail {
            let progress = max(0.0, min(1.0, (now - entry.startTime) / glyphAnimDuration))
            let eased = 1.0 - pow(1.0 - progress, 2.2)
            result = result + Text(String(entry.character))
                .foregroundColor(textColor.opacity(eased))
        }
        return result
    }

    private var topEdgeFadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(0.15), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 10)

            Color.black
        }
    }
}

private struct CompactIslandWaveformView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let levelsModel: OverlayLevelsModel
    let envelope: [CGFloat]
    let barWidth: CGFloat
    let barSpacing: CGFloat
    let maxBarHeight: CGFloat

    private let barFreqs: [Double] = [7.4, 10.6, 8.9, 12.2, 9.6, 11.7, 8.4, 10.9, 7.8]
    private let barPhases: [Double] = [0.2, 1.5, 2.9, 0.8, 2.1, 3.6, 1.1, 2.5, 4.0]

    var body: some View {
        let count = envelope.count
        let totalWidth = CGFloat(count) * barWidth + CGFloat(max(0, count - 1)) * barSpacing
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : PillPresentation.meterInterval, paused: false)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let levels = levelsModel.audioLevels
            let latest = CGFloat(levels.last ?? 0)
            Canvas { graphics, size in
                let centerY = size.height / 2
                let corner = barWidth / 2
                for index in 0..<count {
                    let history = PillPresentation.historyLevel(levels, bar: index, barCount: count)
                    let energy = max(latest * 0.65 + history * 0.35, history * 0.85)

                    let freq = barFreqs[index % barFreqs.count]
                    let phase = barPhases[index % barPhases.count]
                    let w1 = 0.5 + 0.5 * sin(t * freq + phase)
                    let w2 = 0.5 + 0.5 * sin(t * (freq * 1.47) - phase * 1.3)
                    let harmonic = CGFloat(0.45 + 0.72 * (w1 * 0.68 + w2 * 0.32))

                    let idleBreath = CGFloat(0.08 * (0.5 + 0.5 * sin(t * 4.2 + Double(index) * 0.75)))
                    let active = PillPresentation.amplitude(energy: energy, harmonic: harmonic,
                                                            idle: idleBreath, reduceMotion: reduceMotion)
                    let height = max(2.6, min(maxBarHeight, 2.6 + active * (maxBarHeight - 2.6) * envelope[index]))
                    let x = CGFloat(index) * (barWidth + barSpacing)
                    let rect = CGRect(x: x, y: centerY - height / 2, width: barWidth, height: height)
                    graphics.fill(Path(roundedRect: rect, cornerRadius: corner), with: .color(.white))
                }
            }
            .frame(width: totalWidth, height: maxBarHeight)
        }
    }
}

private struct CompactIslandDotsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    let dotSize: CGFloat
    let spacing: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: spacing) {
                ForEach(0..<3, id: \.self) { index in
                    let wave = reduceMotion ? 0.8 : 0.5 + 0.5 * sin(t * 5.2 - Double(index) * 0.9)
                    Circle()
                        .fill(Color.white.opacity(contrast == .increased ? 1 : 0.55 + wave * 0.45))
                        .frame(width: dotSize, height: dotSize)
                        .scaleEffect(0.84 + wave * 0.24)
                }
            }
        }
    }
}
