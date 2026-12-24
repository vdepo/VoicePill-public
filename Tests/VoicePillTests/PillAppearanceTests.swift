import AppKit
import SwiftUI
import Testing
@testable import VoicePill

@MainActor
struct PillAppearanceTests {
    @Test func blackByDefaultAndIndependentOfLegacyGlassSettings() throws {
        let suite = "voicepill.pill.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(PillAppearance.load(defaults) == .black)
        defaults.set("clear", forKey: "glassStyle")
        defaults.set(1.0, forKey: "glassIntensity")
        #expect(PillAppearance.load(defaults) == .black)
        defaults.set("unknown-future-style", forKey: PillAppearance.key)
        #expect(PillAppearance.load(defaults) == .black)
        for appearance in [PillAppearance.clearGlass, .black] {
            appearance.save(defaults)
            #expect(PillAppearance.load(defaults) == appearance)
            #expect(defaults.string(forKey: "glassStyle") == "clear")
            #expect(defaults.double(forKey: "glassIntensity") == 1.0)
        }
    }

    @Test func preservesBothFinishesInBackupsAndIgnoresUnknownSelections() throws {
        #expect(PillAppearance.allCases.map(\.title) == ["Чёрная", "Стеклянная"])
        for appearance in PillAppearance.allCases {
            let backup = VoicePillSettingsBackup(schemaVersion: 3, appTheme: "light", pillAppearance: appearance)
            #expect(try VoicePillSettingsBackup.decodeJSON(backup.encodeJSON()) == backup)
        }
        for source in [#"{"schemaVersion":1,"appTheme":"light"}"#,
                       #"{"schemaVersion":3,"appTheme":"light","glassStyle":"clear"}"#,
                       #"{"schemaVersion":3,"appTheme":"light","pillAppearance":"future"}"#] {
            let decoded = try VoicePillSettingsBackup.decodeJSON(Data(source.utf8))
            #expect(decoded.pillAppearance == nil)
            #expect(decoded.appTheme == "light")
        }
    }

    @Test func dimensionsRemainUnchanged() {
        #expect(PillPresentation.height == 30)
        #expect(PillPresentation.recordingWidth == 68)
        #expect(PillPresentation.progressWidth == 54)
        #expect(PillPresentation.expandedWidth == 376)
    }

    /// Draw only an isolated hosting view, never the display or other apps' windows.
    /// AppKit cacheDisplay is not proof of WindowServer's cross-window refraction.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEPILL_UI_FIXTURES"] != nil))
    func renderIsolatedAppKitPanels() throws {
        let path = try #require(ProcessInfo.processInfo.environment["VOICEPILL_UI_FIXTURES"])
        let folder = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("finishes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for finish in PillAppearance.allCases {
            for dark in [false, true] {
                let frame = NSRect(x: 0, y: 0, width: 444, height: 136)
                let panel = NonActivatingPanel(contentRect: frame,
                                               styleMask: [.borderless, .nonactivatingPanel],
                                               backing: .buffered, defer: false)
                defer { panel.contentView = nil }
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let meter = OverlayMeterModel()
                for level: Float in [0.2,0.4,0.8,0.7,0.5,0.9,0.3,0.6,0.5] { meter.push(level) }
                let foreground = PillSurface(meter: meter, notifications: meter.notifications, phase: .recording,
                                             position: .bottom, winter: false, live: false, animateText: false,
                                             preferences: .init(), appearance: finish, overDesktop: true)
                let view = foreground
                    .frame(width: frame.width, height: frame.height)
                    .background {
                        LinearGradient(colors: dark ? [Color(white: 0.1), .indigo, Color(white: 0.1)]
                                                    : [Color.white, .cyan.opacity(0.36), .white],
                                       startPoint: .leading, endPoint: .trailing)
                            .background(dark ? Color(white: 0.1) : .white)
                    }
                    .environment(\.colorScheme, dark ? .dark : .light)
                let host = NSHostingView(rootView: view)
                host.frame = frame
                panel.contentView = host
                host.layoutSubtreeIfNeeded()
                #expect(!panel.isVisible)
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let png = try #require(rep.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent("\(finish.rawValue)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
