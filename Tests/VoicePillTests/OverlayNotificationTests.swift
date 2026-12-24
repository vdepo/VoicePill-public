import AppKit
import SwiftUI
import Testing
@testable import VoicePill

@MainActor struct OverlayNotificationTests {
    @Test func noSignalNotificationReplacesOnlyTheRedundantMicIcon() {
        #expect(!PillPresentation.showsSilentMic(silent: true, message: .noSignal))
        #expect(PillPresentation.showsSilentMic(silent: true, message: nil))
        #expect(PillPresentation.showsSilentMic(silent: true, message: .deviceChanged))
        #expect(!PillPresentation.showsSilentMic(silent: false, message: nil))
    }

    @Test func miniMeterTracksLatestFiveLevelsAndFullMeterKeepsItsHistory() {
        let levels: [Float] = [1, 0, 0, 0, 0, 0, 1, 0, 0]
        let mini = (0..<5).map { PillPresentation.historyLevel(levels, bar: $0, barCount: 5) }
        let full = (0..<9).map { PillPresentation.historyLevel(levels, bar: $0, barCount: 9) }
        #expect(mini == [0, 0, 1, 0, 0])
        #expect(full == levels.map { CGFloat($0) })
        #expect(PillPresentation.historyLevel([], bar: 0, barCount: 5) == 0)
    }

    @Test func previewStaysWithinItsColumnAndDoesNotResizeThePanel() {
        #expect(PillPresentation.previewWidth(available: 320) == 284)
        #expect(PillPresentation.previewWidth(available: 412) == 376)
        #expect(PillPresentation.previewWidth(available: 700) == 376)
        #expect(PillPresentation.previewWidth(available: 0) == 68)
        #expect(PillPresentation.expandedWidth == 376)
    }

    @Test func reduceMotionKeepsInputButDropsSyntheticMovement() {
        #expect(PillPresentation.meterInterval == 1.0 / 30.0)
        #expect(PillPresentation.amplitude(energy: 0, harmonic: 1, idle: 0.08, reduceMotion: true) == 0)
        #expect(PillPresentation.amplitude(energy: 0.7, harmonic: 0.5, idle: 0.08, reduceMotion: true) == 0.7)
        #expect(PillPresentation.amplitude(energy: 0, harmonic: 1, idle: 0.08, reduceMotion: false) == 0.08)
        let preview = PillPreviewModel()
        preview.play(reduceMotion: true)
        #expect(preview.showing && preview.step == .recording)
        preview.display(.warning)
        #expect(preview.step == .warning)
        preview.stop()
        #expect(!preview.showing)
    }

    @Test func spokenPhaseYieldsToNotificationWithoutDictationContent() {
        #expect(PillPresentation.label(phase: .recording, silent: false, event: nil) == "Идёт запись")
        #expect(PillPresentation.label(phase: .recording, silent: true, event: nil).contains("нет сигнала"))
        #expect(PillPresentation.label(phase: .transcribing, silent: false, event: nil) == "Распознавание речи")
        #expect(PillPresentation.label(phase: .inserting, silent: false, event: nil) == "Ввод текста")
        #expect(PillPresentation.label(phase: .idle, silent: false, event: nil).isEmpty)
        #expect(PillPresentation.label(phase: .recording, silent: false, event: .overload) == OverlayEvent.overload.presentation.label)
    }

    @Test func truthfulMapping() {
        #expect(OverlayEvent.delivery(.pending, repeating: false, partial: false) == nil)
        #expect(OverlayEvent.delivery(.sent, repeating: false, partial: false) == .sent)
        #expect(OverlayEvent.delivery(.sent, repeating: true, partial: false) == .repeated)
        #expect(OverlayEvent.delivery(.sent, repeating: false, partial: true) == .partial)
        #expect(OverlayEvent.delivery(.changed, repeating: true, partial: true) == .changed)
        #expect(OverlayEvent.allCases.allSatisfy { !$0.presentation.label.contains("вставлен") })
    }

    @Test func beforeAfterIdlePrioritiesAndNewOperation() {
        let center = OverlayNotifications()
        var shown = [OverlayEvent]()
        center.onShow = { shown.append($0) }
        let first = center.begin()
        center.submit(.partial, for: first)
        center.submit(.protected, for: first)
        #expect(center.visible == nil)
        #expect(center.end(first))
        center.submit(.sent, for: first)
        #expect(shown == [.protected])
        let second = center.begin()
        #expect(first != second)
        #expect(!center.end(second))
        center.submit(.sent, for: first)
        center.submit(.repeated, for: second)
        center.submit(.repeated, for: second)
        center.didHide(first)
        #expect(shown == [.protected, .repeated])
        #expect(center.visible == .repeated)
        center.settings.mode = .off
        #expect(center.visible == nil)
    }

    @Test(arguments: [0,50,150,800]) func oldTimerCannotHideNewOperation(milliseconds: Int) async throws {
        var clock: CheckedContinuation<Void, Never>?
        var hides = 0
        let center = OverlayNotifications(sleep: { _ in await withCheckedContinuation { clock = $0 } })
        center.onHide = { hides += 1 }
        center.flash(.sent)
        while clock == nil { await Task.yield() }
        let prior = center.operation
        if milliseconds > 0 { try await Task.sleep(for: .milliseconds(milliseconds)) }
        center.begin()
        let count = hides
        clock?.resume()
        await Task.yield()
        center.didHide(prior)
        #expect(center.operation != prior && center.visible == nil && hides == count)
    }

    @Test func settingsAndDisabledRoute() throws {
        let key = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: key))
        defer { store.removePersistentDomain(forName: key) }
        var prefs = OverlayPreferences.load(store)
        #expect(prefs.mode == .all && !prefs.cancellation)
        prefs.mode = .important
        prefs.duration = .extended
        prefs.save(store)
        #expect(OverlayPreferences.load(store) == prefs)
        #expect(prefs.allows(.quiet) && !prefs.allows(.sent))
        let legacy = try VoicePillSettingsBackup.decodeJSON(Data(#"{"schemaVersion":1}"#.utf8))
        #expect(legacy.overlayPreferences == nil)
        var backup = legacy
        backup.overlayPreferences = prefs
        #expect(try VoicePillSettingsBackup.decodeJSON(backup.encodeJSON()).overlayPreferences == prefs)
        let model = PillPreviewModel()
        model.play()
        model.stop()
        #expect(!model.showing && model.meter.liveText.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_UI_FIXTURES"] != nil))
    func renderIsolatedPills() throws {
        let path = try #require(ProcessInfo.processInfo.environment["VOICEPILL_UI_FIXTURES"])
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for position in [OverlayPosition.bottom,.top] {
            for mode in ["recording","transcribing","inserting","hiding","winter","live","success","error","warning","warning-live","narrow-live-light","narrow-live-dark"] {
                let narrow = mode.hasPrefix("narrow")
                let meter = OverlayMeterModel()
                let phase: DictationPhase = mode == "transcribing" ? .transcribing : mode == "inserting" ? .inserting : ["hiding","success","error"].contains(mode) ? .idle : .recording
                meter.isHiding = mode == "hiding"
                if mode.contains("live") { meter.liveText = "Проверка синтетического примера" }
                for v:Float in [0.2,0.4,0.8,0.7,0.5,0.9,0.3,0.6,0.5] { meter.push(v) }
                let view = PillSurface(meter: meter, notifications: meter.notifications, phase: phase, position: position,
                                       winter: mode == "winter", live: true, animateText: false, preferences: .init(),
                                       demonstration: mode.contains("warning") ? .overload : mode == "success" ? .sent : mode == "error" ? .error : nil,
                                       expandedWidth: narrow ? PillPresentation.previewWidth(available: 320) : PillPresentation.expandedWidth)
                    .frame(width: narrow ? 320 : 444, height: 136)
                    .environment(\.colorScheme, mode.hasSuffix("dark") ? .dark : .light)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let rep = NSBitmapImageRep(cgImage: image)
                let bytes = try #require(rep.representation(using: .png, properties: [:]))
                try bytes.write(to: output.appendingPathComponent("\(position)-\(mode).png"))
            }
        }
    }
}
