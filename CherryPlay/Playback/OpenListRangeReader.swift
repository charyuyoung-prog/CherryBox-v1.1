import Foundation

/// 每个请求最多 256 KB；在接收响应头时先核对 Range，再接收数据块。
/// 避免逐字节异步迭代限制无损音频的传输速度，也不接受服务器退回整文件响应。
nonisolated final class OpenListRangeReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Read {
        let start: Int64
        let last: Int64
        let size: Int64
        let continuation: CheckedContinuation<Data, Error>
        var data = Data()
        var expected: Int { Int(last - start + 1) }
    }
    private let lock = NSLock()
    private var reads: [Int: Read] = [:]
    private var session: URLSession!
    init(configuration: URLSessionConfiguration) {
        super.init()
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .userInitiated
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }
    func invalidate() { session.invalidateAndCancel() }
    func read(_ request: URLRequest, start: Int64, last: Int64, size: Int64) async throws -> Data {
        guard start >= 0, last >= start, last < size, last - start < 256 * 1024 else { throw OpenListError.invalidResponse }
        let cancellation = RangeCancellation()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                lock.lock()
                guard reads.count < 8 else {
                    lock.unlock(); task.cancel(); continuation.resume(throwing: OpenListError.responseTooLarge); return
                }
                reads[task.taskIdentifier] = Read(start: start, last: last, size: size, continuation: continuation)
                lock.unlock()
                cancellation.attach(task); task.resume()
            }
        }, onCancel: { cancellation.cancel() })
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        lock.lock(); let read = reads[dataTask.taskIdentifier]; lock.unlock()
        guard let read, let http = response as? HTTPURLResponse, http.statusCode == 206,
              http.value(forHTTPHeaderField: "Content-Range") == "bytes \(read.start)-\(read.last)/\(read.size)",
              response.expectedContentLength < 0 || response.expectedContentLength == Int64(read.expected) else {
            completionHandler(.cancel); finish(dataTask, error: OpenListError.invalidResponse); return
        }
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard var read = reads[dataTask.taskIdentifier] else { lock.unlock(); return }
        guard read.data.count <= read.expected - data.count else {
            lock.unlock(); dataTask.cancel(); finish(dataTask, error: OpenListError.changedFile); return
        }
        read.data.append(data); reads[dataTask.taskIdentifier] = read; lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { finish(task, error: error) }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
    private func finish(_ task: URLSessionTask, error: Error?) {
        lock.lock(); let read = reads.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let read else { return }
        if let error { read.continuation.resume(throwing: error) }
        else if read.data.count != read.expected { read.continuation.resume(throwing: OpenListError.changedFile) }
        else { read.continuation.resume(returning: read.data) }
    }
}

private nonisolated final class RangeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false
    func attach(_ task: URLSessionTask) {
        lock.lock(); self.task = task; let cancel = cancelled; lock.unlock()
        if cancel { task.cancel() }
    }
    func cancel() {
        lock.lock(); cancelled = true; let task = task; lock.unlock(); task?.cancel()
    }
}
