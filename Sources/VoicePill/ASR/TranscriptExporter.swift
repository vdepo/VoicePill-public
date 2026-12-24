import Darwin
import Foundation

struct TranscriptCue: Equatable, Sendable {
    let start: Double
    let end: Double
    let text: String
}

enum TranscriptFormat: String, CaseIterable, Sendable {
    case txt, md, srt, vtt
}

enum TranscriptExporter {
    static func save(
        text: String,
        cues: [TranscriptCue],
        duration: Double,
        baseName: String,
        directory: URL,
        formats: Set<TranscriptFormat>
    ) throws -> [URL] {
        try Task.checkCancellation()
        let selected = TranscriptFormat.allCases.filter { formats.contains($0) }
        guard !selected.isEmpty else { return [] }
        guard directory.isFileURL else { throw ExportError.invalidDirectory }
        guard !baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              baseName != ".", baseName != "..", !baseName.contains("/"), !baseName.contains("\0") else {
            throw ExportError.invalidName
        }

        var subtitles: [Subtitle] = []
        if formats.contains(.srt) || formats.contains(.vtt) {
            subtitles = try validate(cues, duration: duration)
        }

        // Stage on the destination volume so publication can use an exclusive atomic rename.
        let staging = directory.appendingPathComponent(".voicepill-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        var preserveStaging = false
        defer { if !preserveStaging { try? FileManager.default.removeItem(at: staging) } }

        let temporaryFiles = try selected.map { format in
            try Task.checkCancellation()
            let url = staging.appendingPathComponent(format.rawValue)
            let contents = try render(text: text, subtitles: subtitles, format: format)
            try Data(contents.utf8).write(to: url, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        }

        // Keep the original inodes alive until commit. A concurrently replaced file
        // belongs to somebody else, even if its path still matches our destination.
        let stagedHandles = try temporaryFiles.map { try FileHandle(forReadingFrom: $0) }
        defer { for handle in stagedHandles { try? handle.close() } }
        var suffix = 1
        while true {
            let name = suffix == 1 ? baseName : "\(baseName) (\(suffix))"
            let destinations = selected.map { directory.appendingPathComponent("\(name).\($0.rawValue)") }
            var published = 0
            do {
                for (temporary, destination) in zip(temporaryFiles, destinations) {
                    try Task.checkCancellation()
                    try moveExclusively(from: temporary, to: destination)
                    published += 1
                }
                try Task.checkCancellation()
                return destinations
            } catch {
                // Restore this attempt's files before trying another name or reporting failure.
                var rollbackError: Error?
                for i in 0..<published {
                    do {
                        let destination = destinations[i]
                        let temporary = temporaryFiles[i]
                        guard sameFile(stagedHandles[i], at: destination) else { throw POSIXError(.ESTALE) }
                        try moveExclusively(from: destination, to: temporary)
                        // A replacement may race the first identity check. Never clean
                        // it up as our own file, even if its old name is occupied again.
                        guard sameFile(stagedHandles[i], at: temporary) else {
                            do { try moveExclusively(from: temporary, to: destination) }
                            catch { preserveStaging = true; throw error }
                            throw POSIXError(.ESTALE)
                        }
                    } catch {
                        rollbackError = rollbackError ?? error
                    }
                }
                if let rollbackError { throw rollbackError }
                guard (error as? POSIXError)?.code == .EEXIST else { throw error }
                suffix += 1
            }
        }
    }

    private struct Subtitle {
        let start: Int64
        let end: Int64
        let text: String
    }

    private static func validate(_ cues: [TranscriptCue], duration: Double) throws -> [Subtitle] {
        guard milliseconds(duration) != nil else { throw ExportError.invalidDuration }
        var previousEnd = 0.0
        return try cues.enumerated().map { index, cue in
            try Task.checkCancellation()
            guard cue.start >= previousEnd, cue.end > cue.start, cue.end <= duration,
                  let start = milliseconds(cue.start), let end = milliseconds(cue.end), start < end else {
                throw ExportError.invalidCueTiming(index + 1)
            }
            previousEnd = cue.end
            let lines = cue.text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty, !cue.text.contains("\0") else {
                throw ExportError.invalidCueText(index + 1)
            }
            return Subtitle(start: start, end: end, text: lines.joined(separator: "\n"))
        }
    }

    private static func milliseconds(_ seconds: Double) -> Int64? {
        guard seconds >= 0 else { return nil }
        return Int64(exactly: (seconds * 1_000).rounded())
    }

    private static func render(text: String, subtitles: [Subtitle], format: TranscriptFormat) throws -> String {
        switch format {
        case .txt, .md:
            return text.isEmpty || text.last?.isNewline == true ? text : text + "\n"
        case .srt, .vtt:
            let isVTT = format == .vtt
            let separator = isVTT ? "." : ","
            var contents = isVTT ? "WEBVTT\n\n" : ""
            for (index, subtitle) in subtitles.enumerated() {
                try Task.checkCancellation()
                if !isVTT { contents += "\(index + 1)\n" }
                contents += "\(timestamp(subtitle.start, separator: separator)) --> \(timestamp(subtitle.end, separator: separator))\n"
                let payload = isVTT ? subtitle.text
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;") : subtitle.text
                contents += payload + "\n\n"
            }
            return contents
        }
    }

    private static func timestamp(_ value: Int64, separator: String) -> String {
        String(format: "%02lld:%02lld:%02lld%@%03lld",
               value / 3_600_000, value / 60_000 % 60, value / 1_000 % 60, separator, value % 1_000)
    }

    private static func sameFile(_ handle: FileHandle, at url: URL) -> Bool {
        var original = stat(), current = stat()
        return fstat(handle.fileDescriptor, &original) == 0 && lstat(url.path, &current) == 0
            && original.st_dev == current.st_dev && original.st_ino == current.st_ino
    }

    private static func moveExclusively(from source: URL, to destination: URL) throws {
        let status = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                guard let sourcePath, let destinationPath else { return EINVAL }
                return renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO) }
    }

    private enum ExportError: LocalizedError {
        case invalidDirectory
        case invalidName
        case invalidDuration
        case invalidCueTiming(Int)
        case invalidCueText(Int)

        var errorDescription: String? {
            switch self {
            case .invalidDirectory: return "Папка экспорта должна находиться в файловой системе."
            case .invalidName: return "Недопустимое имя файла экспорта."
            case .invalidDuration: return "Недопустимая длительность записи."
            case .invalidCueTiming(let index): return "Недопустимое время реплики \(index)."
            case .invalidCueText(let index): return "Недопустимый текст реплики \(index)."
            }
        }
    }
}
