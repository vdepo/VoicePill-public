import Foundation

/// Only explicitly scoped synthetic replays collect events. Never logs text.
final class DictationTiming: @unchecked Sendable {
    @TaskLocal static var current: DictationTiming?
    private let lock = NSLock()
    private var stamps = [String: UInt64]()
    func mark(_ name: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.withLock { stamps[name] = now }
    }
    var events: [String: UInt64] { lock.withLock { stamps } }
}
