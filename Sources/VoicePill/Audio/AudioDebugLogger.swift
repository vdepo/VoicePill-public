import Foundation

enum AudioDebugLogger {
    private static let maxLogBytes: Int = 256 * 1024
    private static let trimTailBytes: Int = 64 * 1024
    private static let queue = DispatchQueue(label: "com.voicepill.audio.debuglog", qos: .utility)

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static var logFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/VoicePill/audio.log", isDirectory: false)
    }

    private static var openHandle: FileHandle?
    private static var openHandleURL: URL?
    private static var cachedFileSize: Int = 0

    static func log(_ message: String) {
        #if DEBUG
        NSLog("[VoicePill][AudioRecorder] %@", message)
        #endif
        let now = Date()
        queue.async {
            let timestamp = timestampFormatter.string(from: now)
            let line = "[\(timestamp)] \(message)\n"
            appendLine(line)
        }
    }

    private static func appendLine(_ line: String) {
        guard let lineData = line.data(using: .utf8) else { return }

        let fileManager = FileManager.default
        let url = logFileURL
        let directoryURL = url.deletingLastPathComponent()

        do {
            if openHandle == nil || openHandleURL != url {
                try? openHandle?.close()
                openHandle = nil
                openHandleURL = nil
                cachedFileSize = 0

                if !fileManager.fileExists(atPath: directoryURL.path) {
                    try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                }

                if !fileManager.fileExists(atPath: url.path) {
                    fileManager.createFile(atPath: url.path, contents: lineData)
                    cachedFileSize = lineData.count
                    return
                }

                let attributes = try fileManager.attributesOfItem(atPath: url.path)
                let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
                if fileSize > maxLogBytes {
                    trimFile(at: url, appending: lineData)
                    return
                }

                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                openHandle = handle
                openHandleURL = url
                cachedFileSize = fileSize
            }

            if cachedFileSize + lineData.count > maxLogBytes {
                try? openHandle?.close()
                openHandle = nil
                openHandleURL = nil
                cachedFileSize = 0
                trimFile(at: url, appending: lineData)
                return
            }

            if let handle = openHandle {
                try handle.write(contentsOf: lineData)
                cachedFileSize += lineData.count
            }
        } catch {
            try? openHandle?.close()
            openHandle = nil
            openHandleURL = nil
            cachedFileSize = 0
            #if DEBUG
            NSLog("[VoicePill][AudioDebugLogger] Failed writing audio.log: %@", error.localizedDescription)
            #endif
        }
    }

    private static func trimFile(at url: URL, appending newData: Data) {
        do {
            let existing = try Data(contentsOf: url)
            let tailStart = max(0, existing.count - trimTailBytes)
            var tail = existing.subdata(in: tailStart..<existing.count)
            if tailStart > 0, let newlineIndex = tail.firstIndex(of: 0x0A) {
                let afterNewline = tail.index(after: newlineIndex)
                if afterNewline < tail.endIndex {
                    tail = tail.subdata(in: afterNewline..<tail.endIndex)
                }
            }
            var combined = Data(capacity: tail.count + newData.count + 64)
            if let marker = "--- log trimmed to last 64 KB ---\n".data(using: .utf8) {
                combined.append(marker)
            }
            combined.append(tail)
            combined.append(newData)
            try combined.write(to: url, options: .atomic)
        } catch {
            try? newData.write(to: url, options: .atomic)
        }
    }
}
