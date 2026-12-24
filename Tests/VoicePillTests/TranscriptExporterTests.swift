import Foundation
import Testing
@testable import VoicePill

@Suite struct TranscriptExporterTests {
    @Test func writesAllFormatsWithSourceTimestamps() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = try TranscriptExporter.save(
            text: "Первый абзац.\n\nВторой абзац.",
            cues: [
                TranscriptCue(start: 59.9996, end: 61.25, text: "Первая строка\r\n\r\nВторая строка"),
                TranscriptCue(start: 3_600, end: 3_661.001, text: "А & Б < В --> Г")
            ],
            duration: 3_661.001, baseName: "Интервью", directory: directory,
            formats: Set(TranscriptFormat.allCases)
        )
        #expect(files.map(\.lastPathComponent) == ["Интервью.txt", "Интервью.md", "Интервью.srt", "Интервью.vtt"])
        let contents = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(contents[0] == "Первый абзац.\n\nВторой абзац.\n")
        #expect(contents[1] == contents[0])
        #expect(contents[2] == "1\n00:01:00,000 --> 00:01:01,250\nПервая строка\nВторая строка\n\n2\n01:00:00,000 --> 01:01:01,001\nА & Б < В --> Г\n\n")
        #expect(contents[3] == "WEBVTT\n\n00:01:00.000 --> 00:01:01.250\nПервая строка\nВторая строка\n\n01:00:00.000 --> 01:01:01.001\nА &amp; Б &lt; В --&gt; Г\n\n")
    }

    @Test func collisionInLaterFormatLeavesExistingFileAndUsesNewStem() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let existing = directory.appendingPathComponent("Запись.srt")
        try Data("Существующий файл".utf8).write(to: existing)
        let files = try TranscriptExporter.save(
            text: "Текст", cues: [], duration: 0, baseName: "Запись", directory: directory, formats: [.txt, .srt]
        )
        #expect(files.map(\.lastPathComponent) == ["Запись (2).txt", "Запись (2).srt"])
        #expect(try String(contentsOf: existing, encoding: .utf8) == "Существующий файл")
        let allFiles = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(Set(allFiles) == Set(["Запись.srt", "Запись (2).txt", "Запись (2).srt"]))
    }

    @Test func concurrentExportsNeverOverwriteEachOther() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let exports = try await withThrowingTaskGroup(of: [URL].self) { group in
            for text in ["Первая запись", "Вторая запись"] {
                group.addTask {
                    try TranscriptExporter.save(
                        text: text, cues: [], duration: 0, baseName: "Запись",
                        directory: directory, formats: [.txt, .md]
                    )
                }
            }
            var files: [[URL]] = []
            for try await export in group { files.append(export) }
            return files
        }
        #expect(Set(exports.flatMap { $0.map(\.lastPathComponent) }) == ["Запись.txt", "Запись.md", "Запись (2).txt", "Запись (2).md"])
        let texts = try exports.map { files in
            let contents = try files.map { try String(contentsOf: $0, encoding: .utf8) }
            #expect(contents[0] == contents[1])
            return contents[0]
        }
        #expect(Set(texts) == ["Первая запись\n", "Вторая запись\n"])
    }

    @Test func rejectsInvalidSubtitlesBeforeWritingFiles() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = TranscriptCue(start: 0, end: 0.1, text: "Раз")
        let invalid = [
            TranscriptCue(start: 0.05, end: 0.2, text: "Пересечение"),
            TranscriptCue(start: -1, end: 0.2, text: "Отрицательное начало"),
            TranscriptCue(start: 0.101, end: 0.1011, text: "Одинаковые миллисекунды"),
            TranscriptCue(start: 0.2, end: 1.01, text: "За пределами записи"),
            TranscriptCue(start: .nan, end: 0.3, text: "NaN"),
            TranscriptCue(start: 0.1, end: .infinity, text: "Бесконечность"),
            TranscriptCue(start: 0.1, end: 0.2, text: "\n  \t\r\n")
        ]
        for cue in invalid {
            #expect(throws: (any Error).self) {
                try TranscriptExporter.save(
                    text: "Раз", cues: [first, cue], duration: 1, baseName: "Запись",
                    directory: directory, formats: [.txt, .srt]
                )
            }
        }
        #expect(throws: (any Error).self) {
            try TranscriptExporter.save(
                text: "Раз", cues: [first], duration: .greatestFiniteMagnitude, baseName: "Запись",
                directory: directory, formats: [.vtt]
            )
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func rejectsPathComponentsAndDoesNotRequireTimingsForText() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(throws: (any Error).self) {
            try TranscriptExporter.save(
                text: "Текст", cues: [], duration: 0, baseName: "../Запись", directory: directory, formats: [.txt]
            )
        }
        let files = try TranscriptExporter.save(
            text: "Связный текст", cues: [], duration: .nan, baseName: "Запись", directory: directory, formats: [.md]
        )
        let file = try #require(files.first)
        #expect(try String(contentsOf: file, encoding: .utf8) == "Связный текст\n")
    }

    @Test func cancelledTaskDoesNotWriteFiles() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return Result {
                try TranscriptExporter.save(
                    text: "Текст", cues: [], duration: 0, baseName: "Запись", directory: directory, formats: [.txt]
                )
            }
        }.value
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}
