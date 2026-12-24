import Foundation

struct DownloadChunk: Sendable {
    let index: Int
    let start: Int64
    let end: Int64
    var attempts: Int

    var expectedLength: Int {
        Int(end - start + 1)
    }
    func accepts(_ response: HTTPURLResponse, totalBytes: Int64) -> Bool {
        guard response.expectedContentLength < 0 || response.expectedContentLength == Int64(expectedLength) else {
            return false
        }
        switch response.statusCode {
        case 200:
            return start == 0 && end == totalBytes - 1
        case 206:
            let range = response.value(forHTTPHeaderField: "Content-Range")?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return range == "bytes \(start)-\(end)/\(totalBytes)"
        default:
            return false
        }
    }

    func canAppend(_ count: Int, after received: Int) -> Bool {
        received >= 0 && received <= expectedLength && count >= 0 && count <= expectedLength - received
    }
}

actor ChunkCoordinator {
    let chunkCount: Int
    private var pending: [DownloadChunk]
    private var activeCount = 0
    private var consecutiveFailures = 0
    private var abortedError: Error?
    private var isCancelled = false
    private var waiters: [(id: Int, continuation: CheckedContinuation<DownloadChunk?, Error>)] = []
    private var nextWaiterID = 0

    init(totalBytes: Int64, chunkSize: Int64) {
        var chunks: [DownloadChunk] = []
        var offset: Int64 = 0
        var index = 0
        while offset < totalBytes {
            let end = min(totalBytes - 1, offset + chunkSize - 1)
            chunks.append(DownloadChunk(index: index, start: offset, end: end, attempts: 0))
            offset = end + 1
            index += 1
        }
        self.pending = chunks
        self.chunkCount = chunks.count
    }

    func nextChunk() async throws -> DownloadChunk? {
        if isCancelled {
            throw CancellationError()
        }
        if let abortedError {
            throw abortedError
        }
        if !pending.isEmpty {
            var chunk = pending.removeFirst()
            chunk.attempts += 1
            activeCount += 1
            return chunk
        }
        if activeCount == 0 {
            return nil
        }
        let waiterID = nextWaiterID
        nextWaiterID += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if let abortedError {
                    continuation.resume(throwing: abortedError)
                } else {
                    waiters.append((id: waiterID, continuation: continuation))
                }
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterID)
            }
        }
    }

    private func cancelWaiter(id: Int) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            let entry = waiters.remove(at: index)
            entry.continuation.resume(throwing: CancellationError())
        }
    }

    func markSucceeded() {
        activeCount = max(0, activeCount - 1)
        consecutiveFailures = 0
        if pending.isEmpty && activeCount == 0 {
            let toResume = waiters
            waiters.removeAll()
            for entry in toResume {
                entry.continuation.resume(returning: nil)
            }
        }
    }

    func markFailed(
        chunk: DownloadChunk,
        error: Error,
        maxAttempts: Int,
        maxConsecutiveFailures: Int
    ) throws {
        activeCount = max(0, activeCount - 1)
        consecutiveFailures += 1

        if consecutiveFailures >= maxConsecutiveFailures || chunk.attempts >= maxAttempts {
            let failure = abortedError ?? error
            abortedError = failure
            let toResume = waiters
            waiters.removeAll()
            for entry in toResume {
                entry.continuation.resume(throwing: failure)
            }
            throw failure
        }

        pending.append(chunk)
        if !waiters.isEmpty, !pending.isEmpty {
            var next = pending.removeFirst()
            next.attempts += 1
            activeCount += 1
            let entry = waiters.removeFirst()
            entry.continuation.resume(returning: next)
        }
    }

    func cancelAll() {
        isCancelled = true
        pending.removeAll()
        let toResume = waiters
        waiters.removeAll()
        for entry in toResume {
            entry.continuation.resume(throwing: CancellationError())
        }
    }
}

final class ChunkFileWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private var isClosed = false

    init(url: URL, totalBytes: Int64) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw NSError(
                domain: "VoicePill.ChunkedDownloader",
                code: -13,
                userInfo: [NSLocalizedDescriptionKey: "Не удалось создать временный файл модели"]
            )
        }
        let fileHandle = try FileHandle(forWritingTo: url)
        do {
            try fileHandle.truncate(atOffset: UInt64(totalBytes))
        } catch {
            try? fileHandle.close()
            throw error
        }
        self.handle = fileHandle
    }

    func write(data: Data, atOffset offset: UInt64) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else {
            throw CancellationError()
        }
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: data)
    }

    func close() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        try handle.close()
    }
}


final class ChunkedDownloadSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Transfer {
        let chunk: DownloadChunk
        let totalBytes: Int64
        let onBytes: @Sendable (Int64) -> Void
        let continuation: CheckedContinuation<Data, Error>
        let task: URLSessionDataTask
        var buffer = Data()

        init(
            chunk: DownloadChunk,
            totalBytes: Int64,
            onBytes: @escaping @Sendable (Int64) -> Void,
            continuation: CheckedContinuation<Data, Error>,
            task: URLSessionDataTask
        ) {
            self.chunk = chunk
            self.totalBytes = totalBytes
            self.onBytes = onBytes
            self.continuation = continuation
            self.task = task
        }
    }

    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]
    private var session: URLSession!
    private var isInvalidated = false

    override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 35
        config.httpMaximumConnectionsPerHost = 6
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func downloadChunk(
        url: URL,
        chunk: DownloadChunk,
        expectedTotalBytes: Int64,
        onBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("bytes=\(chunk.start)-\(chunk.end)", forHTTPHeaderField: "Range")

        let dataTask = session.dataTask(with: request)
        let taskID = dataTask.taskIdentifier

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if isInvalidated || Task.isCancelled {
                    lock.unlock()
                    dataTask.cancel()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                transfers[taskID] = Transfer(
                    chunk: chunk,
                    totalBytes: expectedTotalBytes,
                    onBytes: onBytes,
                    continuation: continuation,
                    task: dataTask
                )
                lock.unlock()
                dataTask.resume()
            }
        } onCancel: {
            self.cancelTransfer(taskID: taskID)
        }
    }

    func invalidate() {
        lock.lock()
        isInvalidated = true
        let pendingTransfers = Array(transfers.values)
        transfers.removeAll()
        let activeSession = session
        lock.unlock()

        for transfer in pendingTransfers {
            transfer.task.cancel()
            transfer.continuation.resume(throwing: CancellationError())
        }
        activeSession?.invalidateAndCancel()
    }

    private func cancelTransfer(taskID: Int) {
        lock.lock()
        let transfer = transfers.removeValue(forKey: taskID)
        lock.unlock()
        if let transfer {
            transfer.task.cancel()
            transfer.continuation.resume(throwing: CancellationError())
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let taskID = dataTask.taskIdentifier
        lock.lock()
        guard let transfer = transfers[taskID] else {
            lock.unlock()
            completionHandler(.cancel)
            return
        }

        guard let http = response as? HTTPURLResponse,
              transfer.chunk.accepts(http, totalBytes: transfer.totalBytes) else {
            transfers.removeValue(forKey: taskID)
            lock.unlock()
            completionHandler(.cancel)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let err = NSError(
                domain: "VoicePill.ChunkedDownloader",
                code: status,
                userInfo: [NSLocalizedDescriptionKey: "Некорректный диапазон ответа HTTP \(status) при загрузке чанка"]
            )
            transfer.continuation.resume(throwing: err)
            return
        }

        transfer.buffer.reserveCapacity(transfer.chunk.expectedLength)
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let taskID = dataTask.taskIdentifier
        lock.lock()
        guard let transfer = transfers[taskID] else {
            lock.unlock()
            return
        }
        guard transfer.chunk.canAppend(data.count, after: transfer.buffer.count) else {
            transfers.removeValue(forKey: taskID)
            lock.unlock()
            dataTask.cancel()
            transfer.continuation.resume(throwing: URLError(.dataLengthExceedsMaximum))
            return
        }
        transfer.buffer.append(data)
        let onBytes = transfer.onBytes
        lock.unlock()

        onBytes(Int64(data.count))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        lock.lock()
        guard let transfer = transfers.removeValue(forKey: taskID) else {
            lock.unlock()
            return
        }
        let receivedData = transfer.buffer
        let expectedLength = transfer.chunk.expectedLength
        lock.unlock()

        if let error {
            transfer.continuation.resume(throwing: error)
            return
        }
        if receivedData.count != expectedLength {
            let err = NSError(
                domain: "VoicePill.ChunkedDownloader",
                code: -14,
                userInfo: [NSLocalizedDescriptionKey: "Неполный чанк: \(receivedData.count) из \(expectedLength) байт"]
            )
            transfer.continuation.resume(throwing: err)
            return
        }
        transfer.continuation.resume(returning: receivedData)
    }
}


final class MirrorSpeedProbe: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let maxBytes: Int64
    private var startTime: TimeInterval = 0
    private var bytesReceived: Int64 = 0
    private var continuation: CheckedContinuation<Double?, Never>?
    private weak var session: URLSession?
    private weak var task: URLSessionDataTask?
    private var deadlineWorkItem: DispatchWorkItem?
    private var isCancelled = false

    init(maxBytes: Int64) {
        self.maxBytes = maxBytes
    }

    func measure(url: URL, timeout: TimeInterval) async -> Double? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("bytes=0-\(maxBytes - 1)", forHTTPHeaderField: "Range")

        let dataTask = session.dataTask(with: request)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Double?, Never>) in
                let timerItem = DispatchWorkItem { [weak self] in
                    self?.completeFromTimeout()
                }

                lock.lock()
                if isCancelled {
                    lock.unlock()
                    session.invalidateAndCancel()
                    continuation.resume(returning: nil)
                    return
                }
                self.startTime = ProcessInfo.processInfo.systemUptime
                self.continuation = continuation
                self.session = session
                self.task = dataTask
                self.deadlineWorkItem = timerItem
                lock.unlock()

                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timerItem)
                dataTask.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            completionHandler(.cancel)
            finish(speed: nil)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        bytesReceived += Int64(data.count)
        let received = bytesReceived
        let started = startTime
        lock.unlock()

        if received >= maxBytes {
            let elapsed = max(ProcessInfo.processInfo.systemUptime - started, 0.001)
            finish(speed: Double(received) / elapsed)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let received = bytesReceived
        let started = startTime
        lock.unlock()

        if received > 0 {
            let elapsed = max(ProcessInfo.processInfo.systemUptime - started, 0.001)
            finish(speed: Double(received) / elapsed)
        } else {
            finish(speed: nil)
        }
    }

    private func completeFromTimeout() {
        lock.lock()
        let received = bytesReceived
        let started = startTime
        lock.unlock()

        if received > 0 {
            let elapsed = max(ProcessInfo.processInfo.systemUptime - started, 0.001)
            finish(speed: Double(received) / elapsed)
        } else {
            finish(speed: nil)
        }
    }

    private func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
        finish(speed: nil)
    }

    private func finish(speed: Double?) {
        lock.lock()
        guard let cont = continuation else {
            lock.unlock()
            return
        }
        continuation = nil
        let timerItem = deadlineWorkItem
        deadlineWorkItem = nil
        let activeTask = task
        task = nil
        let activeSession = session
        session = nil
        lock.unlock()

        timerItem?.cancel()
        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
        cont.resume(returning: speed)
    }
}
