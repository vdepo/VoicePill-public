import Foundation
import Synchronization

/// Lock-free Single-Producer Single-Consumer (SPSC) ring buffer for 16 kHz mono Float32 PCM.
///
/// Safety contract:
/// - At most one producer thread may call `write(_:)` concurrently.
/// - At most one consumer thread (or callers serialized under an external lock) may call `drain*`.
/// - `reset()` must only be called when no producer or consumer is executing concurrently.
final class AudioRingBuffer: @unchecked Sendable {
    /// Default capacity: 2^20 samples ≈ 65.5 s at 16 kHz (4 MB).
    static let defaultCapacity = 1_048_576

    let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    private let writeIndex = Atomic<UInt64>(0)
    private let readIndex = Atomic<UInt64>(0)
    private let droppedFrames = Atomic<UInt64>(0)

    init(capacity: Int = AudioRingBuffer.defaultCapacity) {
        let resolved = Self.nextPowerOfTwo(max(2, capacity))
        self.capacity = resolved
        self.mask = resolved - 1
        self.storage = UnsafeMutablePointer<Float>.allocate(capacity: resolved)
        self.storage.initialize(repeating: 0, count: resolved)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    private static func nextPowerOfTwo(_ value: Int) -> Int {
        var result = 1
        while result < value {
            result <<= 1
        }
        return result
    }

    /// Number of samples currently queued for the consumer.
    var writeCursor: UInt64 { writeIndex.load(ordering: .acquiring) }

    /// Consumer only. A silent block advances the cursor too, and draining
    /// snapshots on another queue cannot mask a newly published block.
    func waitForFinalWrite(whileActive: () -> Bool) {
        let cursor = writeCursor
        let deadline = DispatchTime.now() + .milliseconds(130)
        while whileActive(), writeCursor == cursor, DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.003)
        }
    }

    var availableToRead: Int {
        let write = writeIndex.load(ordering: .acquiring)
        let read = readIndex.load(ordering: .relaxed)
        return Int(write &- read)
    }

    /// Total frames dropped because the consumer fell behind the buffer capacity.
    var droppedFrameCount: UInt64 {
        droppedFrames.load(ordering: .relaxed)
    }

    /// Wait-free RT-producer write. Never allocates or locks.
    /// Returns the number of samples written (less than `source.count` if full).
    @discardableResult
    func write(_ source: UnsafeBufferPointer<Float>) -> Int {
        let count = source.count
        guard count > 0, let srcBase = source.baseAddress else { return 0 }

        let write = writeIndex.load(ordering: .relaxed)
        let read = readIndex.load(ordering: .acquiring)
        let used = write &- read
        let freeSpace = UInt64(capacity) > used ? Int(UInt64(capacity) - used) : 0
        let toWrite = min(count, freeSpace)

        if toWrite < count {
            droppedFrames.wrappingAdd(UInt64(count - toWrite), ordering: .relaxed)
        }
        guard toWrite > 0 else { return 0 }

        let startOffset = Int(write) & mask
        let firstPart = min(toWrite, capacity - startOffset)
        storage.advanced(by: startOffset).update(from: srcBase, count: firstPart)

        let secondPart = toWrite - firstPart
        if secondPart > 0 {
            storage.update(from: srcBase.advanced(by: firstPart), count: secondPart)
        }

        writeIndex.store(write &+ UInt64(toWrite), ordering: .releasing)
        return toWrite
    }

    /// Consumer drain appending all currently available samples to `destination`.
    /// Returns the number of samples drained.
    @discardableResult
    func drain(into destination: inout [Float]) -> Int {
        let read = readIndex.load(ordering: .relaxed)
        let write = writeIndex.load(ordering: .acquiring)
        let available = Int(write &- read)
        guard available > 0 else { return 0 }

        let oldCount = destination.count
        destination.reserveCapacity(oldCount + available)

        let startOffset = Int(read) & mask
        let firstPart = min(available, capacity - startOffset)
        let secondPart = available - firstPart

        destination.append(contentsOf: UnsafeBufferPointer(start: storage.advanced(by: startOffset), count: firstPart))
        if secondPart > 0 {
            destination.append(contentsOf: UnsafeBufferPointer(start: storage, count: secondPart))
        }

        readIndex.store(read &+ UInt64(available), ordering: .releasing)
        return available
    }

    /// Resets indices and drop counter. Caller must ensure producer and consumer are quiesced.
    func reset() {
        writeIndex.store(0, ordering: .relaxed)
        readIndex.store(0, ordering: .relaxed)
        droppedFrames.store(0, ordering: .relaxed)
    }
}
