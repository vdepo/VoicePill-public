import Foundation

/// One atomic snapshot for entries and counters. The serial queue also orders deletions.
final class HistoryRepository: @unchecked Sendable {
    struct Snapshot: Codable, Equatable {
        let items: [DictationHistoryItem]
        let stats: DictationStats
    }
    private let file: URL
    private let queue = DispatchQueue(label: "VoicePill.history", qos: .utility)
    private var failed = false
    init(file: URL) { self.file = file }

    func open(legacy: Snapshot) throws -> Snapshot {
        try queue.sync {
            try self.openLocked(legacy: legacy)
        }
    }

    func openAsync(legacy: Snapshot, completion: @escaping @Sendable (Result<Snapshot, Error>) -> Void) {
        queue.async {
            let result = Result { try self.openLocked(legacy: legacy) }
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func openLocked(legacy: Snapshot) throws -> Snapshot {
        let manager = FileManager.default
        if manager.fileExists(atPath: file.path) { return try read() }
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(legacy)
        guard try read() == legacy else { throw CocoaError(.fileReadCorruptFile) }
        return legacy
    }

    private func read() throws -> Snapshot {
        try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: file))
    }
    private func write(_ value: Snapshot) throws {
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
    func save(_ value: Snapshot, onError: @escaping @Sendable () -> Void) {
        queue.async {
            do { try self.write(value); self.failed = false }
            catch { self.failed = true; DispatchQueue.main.async(execute: onError) }
        }
    }
    @discardableResult func flush() -> Bool { queue.sync { !failed } }
}
