import AppKit
import ApplicationServices
import AudioToolbox
import Foundation
import Testing
@testable import VoicePill

@Suite("System & Backup")
struct SystemAndBackupTests {

    // MARK: - SettingsBackup

    @Suite("SettingsBackup")
    struct SettingsBackupTests {
        @Test("Full JSON encode/decode round-trip preserves all fields including smartDictionaryEntries")
        func fullRoundTrip() throws {
            let entry = SmartDictionaryEntry(
                id: UUID(),
                triggers: ["докер", "docker"],
                replacement: "Docker",
                mode: .replacement,
                scope: .ide,
                isEnabled: false,
                boostAcoustically: true
            )
            let backup = VoicePillSettingsBackup(
                schemaVersion: VoicePillSettingsBackup.currentSchemaVersion,
                exportedAt: "2026-12-06T18:00:00Z",
                textStyle: "informal",
                autoTelegramStyle: true,
                autoIDEMode: true,
                englishWordsEnabled: true,
                customEnglishDictionary: "тест = Test",
                smartDictionaryEntries: [entry],
                vocabularyBoostingEnabled: true,
                removeFillerWords: true,
                customFillerWords: "типа",
                smoothPasteEnabled: false,
                fixRussianPunctuation: true,
                soundEffectsEnabled: false,
                startSoundVolume: 0.79,
                stopSoundVolume: 0.34,
                inputHealthEnabled: true,
                autoDuckMedia: true,
                overlayPosition: "top",
                hotkeyPreset: "rightOption",
                hotkeyMode: "hybrid",
                selectedDeviceUID: "BuiltInMic",
                showLiveTranscript: false,
                animateLiveText: false,
                showInDock: true,
                selectedASRModel: ASRModelOption.whisperLargeV3Turbo.rawValue,
                appAwareEnabled: false,
                appRules: ["org.example": AppProfileRule(period: false, privateMode: true)],
                autoStopOnSilenceEnabled: true,
                appTheme: AppTheme.dark.rawValue,
                accentTheme: AccentTheme.green.rawValue,
                glassIntensity: 0.25
            )

            let data = try backup.encodeJSON()
            let decoded = try VoicePillSettingsBackup.decodeJSON(data)
            #expect(decoded.schemaVersion == 3)
            #expect(decoded == backup)
        }

        @Test("Backward compatibility: v1 JSON decodes cleanly with nil v2 fields")
        func legacyV1DecodesCleanly() throws {
            let json = Data(
                """
                {
                  "schemaVersion": 1,
                  "textStyle": "formal",
                  "removeFillerWords": true,
                  "overlayPosition": "top"
                }
                """.utf8
            )
            let decoded = try VoicePillSettingsBackup.decodeJSON(json)
            #expect(decoded.schemaVersion == 1)
            #expect(decoded.textStyle == "formal")
            #expect(decoded.removeFillerWords == true)
            #expect(decoded.overlayPosition == "top")
            #expect(decoded.selectedASRModel == nil)
            #expect(decoded.appAwareEnabled == nil)
            #expect(decoded.autoStopOnSilenceEnabled == nil)
            #expect(decoded.appTheme == nil)
            #expect(decoded.accentTheme == nil)
            #expect(decoded.glassStyle == nil)
            #expect(decoded.glassIntensity == nil)
            #expect(decoded.startSoundVolume == nil)
            #expect(decoded.stopSoundVolume == nil)
            #expect(decoded.inputHealthEnabled == nil)
        }

        @Test("Backward compatibility: legacy v2 JSON with removed smartCleanup keys decodes cleanly")
        func legacyRemovedLLMKeysDecodeCleanly() throws {
            let json = Data(
                """
                {
                  "schemaVersion": 2,
                  "textStyle": "informal",
                  "smartCleanupEnabled": true,
                  "smartCleanupModel": "qwen3B"
                }
                """.utf8
            )
            let decoded = try VoicePillSettingsBackup.decodeJSON(json)
            #expect(decoded.schemaVersion == 2)
            #expect(decoded.textStyle == "informal")
        }

        @Test("Backward compatibility: minimal schemaVersion 1 decodes with nil optionals")
        func minimalSchemaDecodesWithNils() throws {
            let json = Data(#"{"schemaVersion": 1}"#.utf8)
            let decoded = try VoicePillSettingsBackup.decodeJSON(json)
            #expect(decoded.schemaVersion == 1)
            #expect(decoded.textStyle == nil)
            #expect(decoded.smartDictionaryEntries == nil)
            #expect(decoded.autoDuckMedia == nil)
        }

        @Test("Lossy smartDictionaryEntries skips malformed elements and keeps valid entries")
        func lossySmartDictionaryDecoding() throws {
            let json = Data(
                """
                {
                  "schemaVersion": 1,
                  "smartDictionaryEntries": [
                    {"triggers": ["гит"], "replacement": "git"},
                    {"unexpected": 123},
                    {"triggers": ["докер"], "replacement": "Docker", "scope": "ide"}
                  ]
                }
                """.utf8
            )
            let decoded = try VoicePillSettingsBackup.decodeJSON(json)
            let entries = try #require(decoded.smartDictionaryEntries)
            #expect(entries.count == 2)
            #expect(entries[0].replacement == "git")
            #expect(entries[1].replacement == "Docker")
            #expect(entries[1].scope == .ide)
            #expect(decoded.discardedSmartDictionaryEntriesCount == 1)
        }

        @Test("All-malformed smartDictionaryEntries preserves nil instead of wiping user dictionary")
        func allMalformedSmartDictionaryEntriesPreservesNil() throws {
            let json = Data(
                """
                {
                  "schemaVersion": 2,
                  "smartDictionaryEntries": [
                    {"unexpected": 123},
                    {"bad": true}
                  ]
                }
                """.utf8
            )
            let decoded = try VoicePillSettingsBackup.decodeJSON(json)
            #expect(decoded.smartDictionaryEntries == nil)
            #expect(decoded.discardedSmartDictionaryEntriesCount == 2)
        }

        @Test("Only an explicitly empty backup clears the smart dictionary")
        func invalidDictionaryDoesNotReplaceCurrentEntries() throws {
            let blankEntries = Data("""
              {
                "schemaVersion": 3,
                "smartDictionaryEntries": [
                  {"triggers": ["  "], "replacement": "git"},
                  {"triggers": ["докер"], "replacement": " "}
                ]
              }
              """.utf8)
            let blank = try VoicePillSettingsBackup.decodeJSON(blankEntries).dictionaryReplacement()
            #expect(blank.entries == nil)
            #expect(blank.emptyCount == 2)

            let malformedEntries = Data(#"{"schemaVersion":3,"smartDictionaryEntries":[false],"customEnglishDictionary":"гит = git"}"#.utf8)
            let malformed = try VoicePillSettingsBackup.decodeJSON(malformedEntries)
            #expect(malformed.discardedSmartDictionaryEntriesCount == 1)
            #expect(malformed.dictionaryReplacement().entries == nil)

            let malformedContainer = Data(#"{"schemaVersion":3,"smartDictionaryEntries":false,"customEnglishDictionary":"гит = git"}"#.utf8)
            let malformedList = try VoicePillSettingsBackup.decodeJSON(malformedContainer)
            #expect(malformedList.discardedSmartDictionaryEntriesCount == 1)
            #expect(malformedList.dictionaryReplacement().entries == nil)

            let explicitEmpty = Data(#"{"schemaVersion":3,"smartDictionaryEntries":[]}"#.utf8)
            #expect(try VoicePillSettingsBackup.decodeJSON(explicitEmpty).dictionaryReplacement().entries == [])
        }

        @Test("Unsupported schemaVersion throws unsupportedSchemaVersion")
        func unsupportedSchemaVersionsThrow() {
            #expect(throws: SettingsBackupError.unsupportedSchemaVersion(0)) {
                try VoicePillSettingsBackup.decodeJSON(Data(#"{"schemaVersion": 0}"#.utf8))
            }
            #expect(throws: SettingsBackupError.unsupportedSchemaVersion(4)) {
                try VoicePillSettingsBackup.decodeJSON(Data(#"{"schemaVersion": 4}"#.utf8))
            }
        }

        @Test("Corrupted JSON throws")
        func corruptedJSONThrows() {
            #expect(throws: (any Error).self) {
                try VoicePillSettingsBackup.decodeJSON(Data("{not-valid-json".utf8))
            }
        }
    }

    // MARK: - PasteService

    @Suite("PasteService")
    struct PasteServiceTests {
        @Test("asAXUIElement and asAXValue validate CFGetTypeID safely")
        func cfTypeGuards() throws {
            let cfString: CFTypeRef = "hello" as CFString
            let cfNumber: CFTypeRef = 42 as CFNumber
            let cfArray: CFTypeRef = ["a"] as NSArray

            #expect(PasteService.asAXUIElement(nil) == nil)
            #expect(PasteService.asAXUIElement(cfString) == nil)
            #expect(PasteService.asAXUIElement(cfNumber) == nil)
            #expect(PasteService.asAXUIElement(cfArray) == nil)

            #expect(PasteService.asAXValue(nil) == nil)
            #expect(PasteService.asAXValue(cfString) == nil)
            #expect(PasteService.asAXValue(cfNumber) == nil)
            #expect(PasteService.asAXValue(cfArray) == nil)

            let systemWide = AXUIElementCreateSystemWide()
            #expect(PasteService.asAXUIElement(systemWide) != nil)
            #expect(PasteService.asAXValue(systemWide) == nil)

            var range = CFRange(location: 1, length: 3)
            let axValue = try #require(AXValueCreate(.cfRange, &range))
            #expect(PasteService.asAXValue(axValue) != nil)
            #expect(PasteService.asAXUIElement(axValue) == nil)
        }

        @Test("slicePrecedingCharacters handles ASCII, Cyrillic, location 0, and emoji surrogate pairs")
        func slicePrecedingCharactersBasicsAndEmojiRegression() throws {
            #expect(PasteService.slicePrecedingCharacters(in: "Привет мир", utf16Location: 6, maxCount: 3) == "вет")
            #expect(PasteService.slicePrecedingCharacters(in: "Hello", utf16Location: 0, maxCount: 2) == nil)
            #expect(PasteService.slicePrecedingCharacters(in: "", utf16Location: 1, maxCount: 2) == nil)

            let emojiText = "Привет 😀"
            let utf16Len = (emojiText as NSString).length
            let slice2 = try #require(
                PasteService.slicePrecedingCharacters(in: emojiText, utf16Location: utf16Len, maxCount: 2)
            )
            let slice1 = try #require(
                PasteService.slicePrecedingCharacters(in: emojiText, utf16Location: utf16Len, maxCount: 1)
            )
            #expect(slice2 == "😀")
            #expect(slice1 == "😀")
            #expect(!slice2.contains("\u{FFFD}"))
            #expect(!slice1.contains("\u{FFFD}"))
        }

        @Test("makeStreamPlan and splitUTF16Chunks never split surrogate pairs")
        func streamPlanAndUTF16Chunks() {
            let shortPlan = PasteService.makeStreamPlan(for: "одно")
            #expect(shortPlan.chunks == ["одно"])
            #expect(shortPlan.intervalNanoseconds == 0)

            let multiPlan = PasteService.makeStreamPlan(for: "раз два три")
            #expect(multiPlan.chunks == ["раз ", "два ", "три"])
            #expect(multiPlan.intervalNanoseconds > 0)

            // 15 ASCII chars + 1 emoji (2 UTF-16 code units): boundary at 16 falls mid-surrogate
            let input = String(repeating: "a", count: 15) + "😀"
            let chunks = PasteService.splitUTF16Chunks(input, maxUnitsPerEvent: 16)
            #expect(chunks.count == 2)
            #expect(chunks[0].count == 15)
            #expect(chunks[1].count == 2)
            let reconstructed = chunks.map { String(utf16CodeUnits: $0, count: $0.count) }.joined()
            #expect(reconstructed == input)
            #expect(!reconstructed.contains("\u{FFFD}"))

            // Even with maxUnitsPerEvent == 1, a surrogate pair stays together
            let singleLimitChunks = PasteService.splitUTF16Chunks("😀", maxUnitsPerEvent: 1)
            #expect(singleLimitChunks.count == 1)
            #expect(singleLimitChunks[0].count == 2)
        }

        @Test("Long dictations preserve every word within the animation budget")
        func longStreamBudget() {
            for length in [22, 23, 55, 56, 205, 1_000] {
                let text = String(repeating: "слово  ", count: length)
                let plan = PasteService.makeStreamPlan(for: text)
                #expect(plan.chunks.joined() == text)
                #expect(plan.intervalNanoseconds >= 14_000_000)
                #expect(plan.intervalNanoseconds * UInt64(plan.chunks.count - 1) <= 950_000_000)
            }
        }

        @Test("Unicode packets preserve composed boundaries when possible")
        func composedPackets() {
            for cluster in ["е\u{301}", "👩🏽‍💻", "🇷🇺"] {
                let prefix = String(repeating: "a", count: 15)
                let packets = PasteService.splitUTF16Chunks(prefix + cluster + "б")
                #expect(packets.map { String(decoding: $0, as: UTF16.self) } == [prefix, cluster + "б"])
                #expect(packets.allSatisfy { $0.count <= 16 })
            }
        }

        @MainActor
        @Test("Recheck before every 16-unit packet, even within a single word")
        func focusChangesInsideWord() async {
            let target = InsertionTarget(pid: getpid(), window: nil, field: nil, role: "AXTextArea", secure: false)
            var packets = [String]()
            let receiver = PasteService.LocalReceiver(validate: { _ in
                packets.isEmpty ? .pending : .changed
            }, insert: { packets.append($0) })
            defer { receiver.pasteboard.releaseGlobally() }
            let service = PasteService(local: receiver)
            let prefix = String(repeating: "я", count: 16)
            var results = [Delivery]()
            _ = service.paste(text: prefix + "хвост", target: target) { results.append($0) }
            await service.waitUntilFinished()
            #expect(packets == [prefix])
            #expect(results == [.interrupted])
        }

        @MainActor
        @Test("Failed event creation never reports successful delivery or replays text")
        func eventCreationFailure() async {
            let target = InsertionTarget(pid: getpid(), window: nil, field: nil, role: "AXTextArea", secure: false)
            for allowed in [0, 1] {
                var packets = [String]()
                var receiver = PasteService.LocalReceiver(validate: { _ in .pending }, insert: { packets.append($0) })
                receiver.canPostUnicode = { packets.count < allowed }
                let board = receiver.pasteboard
                defer { board.releaseGlobally() }
                let before = board.changeCount
                let service = PasteService(local: receiver)
                var results = [Delivery]()
                _ = service.paste(text: "Раз два три", target: target) { results.append($0) }
                await service.waitUntilFinished()
                #expect(results == [allowed == 0 ? Delivery.unavailable : .interrupted])
                #expect(packets.count == allowed)
                #expect(board.changeCount == before)
            }
        }

        @MainActor
        @Test("CRLF, Unicode separators and Tab must not be posted as keystrokes")
        func smoothControlCharacters() async throws {
            let target = InsertionTarget(pid: getpid(), window: nil, field: nil, role: "AXTextArea", secure: false)
            var packets = [String]()
            let receiver = PasteService.LocalReceiver(validate: { _ in .pending }, insert: { packets.append($0) })
            let board = receiver.pasteboard
            defer { board.releaseGlobally() }
            board.clearContents()
            try #require(board.setString("Оригинал", forType: .string))
            let service = PasteService(local: receiver)
            let texts = ["а\r\nб", "в\u{2028}г", "д\tе"]
            var results = [Delivery]()
            for (index, text) in texts.enumerated() {
                _ = service.paste(text: text, target: target) { results.append($0) }
                try #require(board.string(forType: .string) == text)
                for _ in 0..<100 where results.count == index { try await Task.sleep(for: .milliseconds(5)) }
                try #require(results.last == .sent && results.count == index + 1)
            }
            #expect(packets == texts)
            try await Task.sleep(for: .milliseconds(450))
            #expect(board.string(forType: .string) == "Оригинал")
        }

        @MainActor
        @Test("snapshot and restore round-trip isolated NSPasteboard safely")
        func pasteboardSnapshotAndRestore() {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }

            let service = PasteService()
            let customType = NSPasteboard.PasteboardType("com.voicepill.tests.binary")
            let binaryPayload = Data([0x01, 0x02, 0xFE, 0xFF])

            let item = NSPasteboardItem()
            item.setString("saved text", forType: .string)
            item.setData(binaryPayload, forType: customType)
            pasteboard.clearContents()
            #expect(pasteboard.writeObjects([item]))

            let saved = service.snapshot(pasteboard: pasteboard)
            #expect(saved.count == 1)

            // Overwrite pasteboard, then restore
            pasteboard.clearContents()
            pasteboard.setString("temporary", forType: .string)
            service.restore(items: saved, to: pasteboard)

            #expect(pasteboard.string(forType: .string) == "saved text")
            #expect(pasteboard.data(forType: customType) == binaryPayload)

            // Empty snapshot clears pasteboard
            service.restore(items: [], to: pasteboard)
            #expect((pasteboard.pasteboardItems ?? []).isEmpty)

            // Snapshot with empty entries does NOT wipe current pasteboard contents
            pasteboard.clearContents()
            pasteboard.setString("keep me", forType: .string)
            service.restore(items: [PasteService.SavedPasteboardItem(entries: [])], to: pasteboard)
            #expect(pasteboard.string(forType: .string) == "keep me")
        }

        @MainActor
        @Test("Snapshot of oversized binary-only pasteboard preserves current contents on restore")
        func oversizedBinaryOnlySnapshotDoesNotClearPasteboard() {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }

            let service = PasteService()
            let largeBinaryType = NSPasteboard.PasteboardType("com.voicepill.tests.largeBinary")
            let oversizedPayload = Data(repeating: 0xAB, count: 2 * 1024 * 1024 + 64)

            let item = NSPasteboardItem()
            item.setData(oversizedPayload, forType: largeBinaryType)
            pasteboard.clearContents()
            #expect(pasteboard.writeObjects([item]))

            let saved = service.snapshot(pasteboard: pasteboard)
            #expect(saved.count == 1)
            #expect(saved[0].entries.isEmpty)

            pasteboard.clearContents()
            pasteboard.setString("dictated", forType: .string)
            service.restore(items: saved, to: pasteboard)
            #expect(pasteboard.string(forType: .string) == "dictated")
        }
    }

    // MARK: - AppContextResolver

    @Suite("AppContextResolver")
    struct AppContextResolverTests {
        @Test("Resolves IDE, messenger, formal, unknown, and disabled states")
        func resolveBundles() {
            let xcode = AppContextResolver.resolve(bundleID: "com.apple.dt.Xcode", enabled: true, fallbackStyle: .formal)
            #expect(xcode == AppContextResolution(style: .informal, profile: .ide, matchedCategory: "IDE / Dev"))

            let pycharm = AppContextResolver.resolve(bundleID: "com.jetbrains.pycharm", enabled: true, fallbackStyle: .formal)
            #expect(pycharm == AppContextResolution(style: .informal, profile: .ide, matchedCategory: "IDE / Dev"))

            let telegram = AppContextResolver.resolve(bundleID: "ru.keepcoder.Telegram", enabled: true, fallbackStyle: .formal)
            #expect(telegram == AppContextResolution(style: .informal, profile: .messenger, matchedCategory: "Мессенджер"))

            let mail = AppContextResolver.resolve(bundleID: "com.apple.mail", enabled: true, fallbackStyle: .informal)
            #expect(mail == AppContextResolution(style: .formal, profile: .general, matchedCategory: "Почта / Документы"))

            let unknown = AppContextResolver.resolve(bundleID: "com.example.unknown", enabled: true, fallbackStyle: .formal)
            #expect(unknown == AppContextResolution(style: .formal, profile: .general, matchedCategory: nil))

            let disabled = AppContextResolver.resolve(bundleID: "com.apple.dt.Xcode", enabled: false, fallbackStyle: .formal)
            #expect(disabled == AppContextResolution(style: .formal, profile: .general, matchedCategory: nil))
        }

        @Test("adjustTextForCursor handles mid-sentence casing, acronyms, and leading spaces")
        func adjustTextForCursorCases() {
            #expect(AppContextResolver.adjustTextForCursor("Привет", preceding: "да, ") == "привет")
            #expect(AppContextResolver.adjustTextForCursor("API работает", preceding: "вот ") == "API работает")
            #expect(AppContextResolver.adjustTextForCursor("HTTP", preceding: "через") == " HTTP")
            #expect(AppContextResolver.adjustTextForCursor("мир", preceding: "привет") == " мир")
            #expect(AppContextResolver.adjustTextForCursor("мир", preceding: "привет ") == "мир")
            #expect(AppContextResolver.adjustTextForCursor("мир", preceding: "(") == "мир")
            #expect(AppContextResolver.adjustTextForCursor(", да", preceding: "привет") == ", да")
        }
    }

    // MARK: - HotkeyManager

    @Suite("HotkeyManager")
    struct HotkeyManagerTests {
        @Test("isRightOptionPressed uses rawCGFlags mask when provided and falls back to modifiers")
        func rightOptionDetection() {
            #expect(
                HotkeyManager.isRightOptionPressed(
                    modifiers: [],
                    rawCGFlags: HotkeyManager.rightOptionDeviceMask
                ) == true
            )
            #expect(
                HotkeyManager.isRightOptionPressed(
                    modifiers: [.option],
                    rawCGFlags: 0
                ) == false
            )
            #expect(
                HotkeyManager.isRightOptionPressed(
                    modifiers: [.option],
                    rawCGFlags: nil
                ) == true
            )
            #expect(
                HotkeyManager.isRightOptionPressed(
                    modifiers: [],
                    rawCGFlags: nil
                ) == false
            )
        }

        @Test("shouldStopRecordingOnTapDisabled handles hold, hybrid threshold regression, toggle, and user-input disable")
        func shouldStopRecordingOnTapDisabledAllModes() {
            let manager = HotkeyManager()
            let now = Date()

            // Unheld defaults
            manager.mode = .hold
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByUserInput, isRecording: true, now: now) == false)
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByTimeout, isRecording: true, now: now) == false)

            // Hold mode while held -> must stop on timeout, not on user-input disable
            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-0.1), startedByThisPress: true)
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByTimeout, isRecording: true, now: now) == true)
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByUserInput, isRecording: true, now: now) == false)

            // Hybrid mode regression: held >= holdThreshold stops on timeout; short tap (< holdThreshold) stays recording
            manager.mode = .hybrid
            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-0.5), startedByThisPress: true)
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByTimeout, isRecording: true, now: now) == true)

            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-0.1), startedByThisPress: true)
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByTimeout, isRecording: true, now: now) == false)

            // Toggle mode never stops on tap timeout
            manager.mode = .toggle
            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-1.0), startedByThisPress: true)
            #expect(manager.shouldStopRecordingOnTapDisabled(type: .tapDisabledByTimeout, isRecording: true, now: now) == false)
        }

        @Test("handleSystemInterruption stops hold/hybrid recording and resets held state without stopping toggle")
        @MainActor
        func handleSystemInterruptionModes() {
            let manager = HotkeyManager()
            let now = Date()
            var stopCount = 0
            manager.isRecordingProvider = { true }
            manager.onStopRecording = { stopCount += 1 }

            // Hold mode while held -> stops recording
            manager.mode = .hold
            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-0.1), startedByThisPress: true)
            manager.handleSystemInterruption(now: now)
            #expect(stopCount == 1)

            // Second interruption after state reset -> no duplicate stop
            manager.handleSystemInterruption(now: now)
            #expect(stopCount == 1)

            // Hybrid mode held >= holdThreshold -> stops recording
            manager.mode = .hybrid
            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-0.5), startedByThisPress: true)
            manager.handleSystemInterruption(now: now)
            #expect(stopCount == 2)

            // Toggle mode -> never stops recording on system interruption
            manager.mode = .toggle
            manager.setHeldStateForTesting(isHotkeyHeld: true, pressStartTime: now.addingTimeInterval(-1.0), startedByThisPress: true)
            manager.handleSystemInterruption(now: now)
            #expect(stopCount == 2)
        }
    }

    // MARK: - MediaControlService

    @Suite("MediaControlService")
    @MainActor
    struct MediaControlServiceTests {
        private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
            let suiteName = "com.voicepill.tests.media.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            return (defaults, suiteName)
        }

        @Test("Ducks active unmuted audio > 0.08 and restores original volume")
        func ducksAndRestoresVolume() {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.80
            var isRunning = true
            var isMuted = false
            var setVolumeCalls: [Float32] = []

            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in isRunning },
                isDeviceMuted: { _ in isMuted },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    setVolumeCalls.append(vol)
                    currentVolume = vol
                    return true
                }
            )

            let service = MediaControlService(defaults: defaults, hooks: hooks)

            // Skips when not running
            isRunning = false
            service.beginDuckingIfNeeded()
            #expect(!service.isDucked)
            #expect(setVolumeCalls.isEmpty)

            // Skips when muted
            isRunning = true
            isMuted = true
            service.beginDuckingIfNeeded()
            #expect(!service.isDucked)
            #expect(setVolumeCalls.isEmpty)

            // Skips when volume <= 0.08
            isMuted = false
            currentVolume = 0.08
            service.beginDuckingIfNeeded()
            #expect(!service.isDucked)
            #expect(setVolumeCalls.isEmpty)

            // Ducks when running, unmuted, and volume > 0.08
            currentVolume = 0.80
            service.beginDuckingIfNeeded()
            #expect(service.isDucked)
            #expect(setVolumeCalls.count == 1)
            #expect(currentVolume < 0.25)
            #expect(defaults.data(forKey: "voicepill.pendingDuckSnapshot") != nil)

            // Restores original volume and clears snapshot
            service.restoreIfNeeded()
            #expect(!service.isDucked)
            #expect(abs(currentVolume - 0.80) < 0.001)
            #expect(defaults.data(forKey: "voicepill.pendingDuckSnapshot") == nil)
        }

        @Test("Respects manual user volume change > 0.06 delta during dictation")
        func respectsManualVolumeChange() {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.80
            var setCalls = 0

            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in true },
                isDeviceMuted: { _ in false },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    setCalls += 1
                    currentVolume = vol
                    return true
                }
            )

            let service = MediaControlService(defaults: defaults, hooks: hooks)
            service.beginDuckingIfNeeded()
            #expect(service.isDucked)
            #expect(setCalls == 1)

            // Simulate user manually raising volume significantly (> 0.06 delta from ducked level)
            currentVolume = 0.65
            service.restoreIfNeeded()
            #expect(!service.isDucked)
            #expect(setCalls == 1)
            #expect(abs(currentVolume - 0.65) < 0.001)
            #expect(defaults.data(forKey: "voicepill.pendingDuckSnapshot") == nil)
        }

        @Test("Regression: failed setVirtualMainVolume on restore still clears snapshot so future ducking works")
        func failedRestoreStillClearsSnapshot() {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.80
            var allowSet = true

            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in true },
                isDeviceMuted: { _ in false },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    guard allowSet else { return false }
                    currentVolume = vol
                    return true
                }
            )

            let service = MediaControlService(defaults: defaults, hooks: hooks)
            service.beginDuckingIfNeeded()
            #expect(service.isDucked)

            // Simulate device refusing volume set on restore
            allowSet = false
            service.restoreIfNeeded()
            #expect(!service.isDucked)
            #expect(defaults.data(forKey: "voicepill.pendingDuckSnapshot") == nil)

            // Subsequent ducking still works once device accepts volume writes again
            allowSet = true
            currentVolume = 0.75
            service.beginDuckingIfNeeded()
            #expect(service.isDucked)
        }

        @Test("Deferred retry restores original volume when device recovers after transient write failure")
        func deferredRetryRestoresVolumeAfterTransientFailure() async {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.80
            var allowSet = true

            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in true },
                isDeviceMuted: { _ in false },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    guard allowSet else { return false }
                    currentVolume = vol
                    return true
                }
            )

            let service = MediaControlService(
                defaults: defaults,
                hooks: hooks,
                retryDelayNanoseconds: 20_000_000
            )
            service.beginDuckingIfNeeded()
            #expect(currentVolume < 0.30)

            // Transient failure on stop (e.g. AirPods HFP -> A2DP switch)
            allowSet = false
            service.restoreIfNeeded()
            #expect(!service.isDucked)
            #expect(currentVolume < 0.30)

            // Wait for the observable retry, not a fixed extra slice of
            // main-actor time while other suites render and run concurrently.
            allowSet = true
            let deadline = ContinuousClock.now + .seconds(2)
            while abs(currentVolume - 0.80) >= 0.001, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            #expect(abs(currentVolume - 0.80) < 0.001)
        }

        @Test("Crash-recovery in init restores persisted snapshot and clears key")
        func crashRecoveryInInit() {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.70

            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in true },
                isDeviceMuted: { _ in false },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    currentVolume = vol
                    return true
                }
            )

            // First instance ducks and leaves snapshot persisted (simulating crash before restoreIfNeeded)
            do {
                let crashedService = MediaControlService(defaults: defaults, hooks: hooks)
                crashedService.beginDuckingIfNeeded()
                #expect(crashedService.isDucked)
                #expect(currentVolume < 0.25)
                #expect(defaults.data(forKey: "voicepill.pendingDuckSnapshot") != nil)
            }

            // Second instance recovers persisted snapshot on init
            let recoveredService = MediaControlService(defaults: defaults, hooks: hooks)
            #expect(!recoveredService.isDucked)
            #expect(abs(currentVolume - 0.70) < 0.001)
            #expect(defaults.data(forKey: "voicepill.pendingDuckSnapshot") == nil)
        }

        @Test("Synchronous restore consumes pending in-flight HAL snapshot even before main-actor commit")
        func synchronousRestoreConsumesPendingHalSnapshot() {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.20
            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in true },
                isDeviceMuted: { _ in false },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    currentVolume = vol
                    return true
                }
            )

            let service = MediaControlService(defaults: defaults, hooks: hooks)
            #expect(!service.isDucked)
            service.setPendingHalSnapshotForTesting(deviceID: 42, originalVolume: 0.80, duckedVolume: 0.20)
            service.restoreIfNeeded(synchronous: true)
            #expect(abs(currentVolume - 0.80) < 0.001)
        }

        @Test("Deferred retry respects manual volume change made before retry fires")
        func deferredRetryRespectsManualVolumeChange() async {
            let (defaults, suiteName) = makeIsolatedDefaults()
            defer { defaults.removePersistentDomain(forName: suiteName) }

            var currentVolume: Float32 = 0.80
            var allowSet = true
            var setCount = 0

            let hooks = MediaControlService.HardwareHooks(
                defaultOutputDeviceID: { 42 },
                isDeviceRunningSomewhere: { _ in true },
                isDeviceMuted: { _ in false },
                getVirtualMainVolume: { _ in currentVolume },
                setVirtualMainVolume: { vol, _ in
                    guard allowSet else { return false }
                    setCount += 1
                    currentVolume = vol
                    return true
                }
            )

            let service = MediaControlService(
                defaults: defaults,
                hooks: hooks,
                retryDelayNanoseconds: 20_000_000
            )
            service.beginDuckingIfNeeded()
            #expect(currentVolume < 0.30)

            allowSet = false
            service.restoreIfNeeded()
            #expect(!service.isDucked)

            // User manually sets volume before deferred retry executes
            currentVolume = 0.55
            allowSet = true
            let countBeforeRetry = setCount
            try? await Task.sleep(for: .milliseconds(80))
            #expect(abs(currentVolume - 0.55) < 0.001)
            #expect(setCount == countBeforeRetry)
        }
    }

    // MARK: - Static AGENTS.md Invariants

    @Suite("Static AGENTS.md Invariants")
    struct StaticAgentsInvariantsTests {
        @Test("Sources/ contains zero @State wrappers and zero .task(...) / .task { ... } modifiers")
        func noStateOrTaskModifiersInSources() throws {
            let repoRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            let sourcesURL = repoRoot.appendingPathComponent("Sources")
            #expect(FileManager.default.fileExists(atPath: sourcesURL.path))

            let enumerator = try #require(
                FileManager.default.enumerator(
                    at: sourcesURL,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )
            )

            let stateRegex = try NSRegularExpression(pattern: #"@State\b"#, options: [])
            let taskModifierRegex = try NSRegularExpression(pattern: #"\.task\s*[(\{]"#, options: [])

            var violations: [String] = []
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "swift" else { continue }
                let content = try String(contentsOf: fileURL, encoding: .utf8)
                let lines = content.components(separatedBy: .newlines)

                for (index, rawLine) in lines.enumerated() {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("//") { continue }
                    let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)

                    if stateRegex.firstMatch(in: rawLine, options: [], range: range) != nil {
                        violations.append("\(fileURL.lastPathComponent):\(index + 1) contains @State")
                    }
                    if taskModifierRegex.firstMatch(in: rawLine, options: [], range: range) != nil {
                        violations.append("\(fileURL.lastPathComponent):\(index + 1) contains .task modifier")
                    }
                }
            }

            #expect(violations.isEmpty, "AGENTS.md invariant violations: \(violations.joined(separator: "; "))")
        }
    }
}
