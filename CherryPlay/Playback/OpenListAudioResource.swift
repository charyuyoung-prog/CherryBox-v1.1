import AVFoundation
import UniformTypeIdentifiers

/// AVPlayer 按需读取的分段音频。只在内存缓冲，不建立下载文件或写入资料库媒体目录。
/// 使用和 OpenList API 相同的私人直连设置；不转交登录凭据、不接受跨站跳转。
@MainActor final class OpenListAudioResource: NSObject, AVAssetResourceLoaderDelegate {
    let asset: AVURLAsset
    private let url: URL
    private let size: Int64
    private let contentType: String
    private let reader: OpenListRangeReader
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private(set) var receivedBytes: Int64 = 0
    private var duration: Double?
    private var position: (() -> Double)?
    func bind(duration: Double, position: @escaping () -> Double) {
        self.duration = duration; self.position = position
    }

    init(url: URL, entry: OpenListEntry, connection: OpenListConnection) throws {
        self.url = url; size = entry.size
        guard size > 0 else { throw OpenListError.changedFile }
        contentType = UTType(filenameExtension: (entry.name as NSString).pathExtension)?.identifier ?? UTType.audio.identifier
        // 自定义协议只用于拦截 AVFoundation 的读取；实际网络请求仍为经过校验的 HTTPS URL。
        var components = URLComponents(); components.scheme = "cherry-openlist"; components.host = "audio"
        components.path = "/" + entry.name
        guard let mediaURL = components.url else { throw OpenListError.invalidAddress }
        asset = AVURLAsset(url: mediaURL)
        reader = OpenListRangeReader(configuration: OpenListClient(connection: connection).sessionConfiguration())
        super.init()
        asset.resourceLoader.setDelegate(self, queue: .main)
    }

    func invalidate() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll(); reader.invalidate(); asset.cancelLoading()
    }

    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        MainActor.assumeIsolated {
            let id = ObjectIdentifier(request)
            tasks[id] = Task { [weak self] in
                guard let self else { return }
                defer { tasks[id] = nil }
                do {
                    if let info = request.contentInformationRequest {
                        info.contentType = contentType; info.contentLength = size
                        info.isByteRangeAccessSupported = true
                    }
                    if let data = request.dataRequest {
                        let sum = data.requestedOffset.addingReportingOverflow(Int64(data.requestedLength))
                        guard (data.requestsAllDataToEndOfResource || !sum.overflow), data.requestedOffset >= 0 else { throw OpenListError.invalidResponse }
                        let end = data.requestsAllDataToEndOfResource ? size : min(size, sum.partialValue)
                        let anchor = position?() ?? 0
                        let began = Date()
                        while data.currentOffset < end {
                            try Task.checkCancellation()
                            let start = max(data.requestedOffset, data.currentOffset)
                            let last = min(end, start + 256 * 1024) - 1
                            // AVFoundation 的“读到末尾”请求也按播放进度提供，暂停时停止继续预取。
                            // 首尾索引／定位使用各自请求的起点，不必顺序读过中间的音频。
                            while true {
                                try Task.checkCancellation()
                                let bytesPerSecond = duration.map { Double(self.size) / $0 }
                                let window = min(4 * 1024 * 1024, max(1024 * 1024, (bytesPerSecond ?? 0) * 5))
                                let consumed = max(0, (position?() ?? 0) - anchor) * (bytesPerSecond ?? 0)
                                let allowed = Double(data.requestedOffset) + consumed + window
                                if Double(last) < allowed { break }
                                if duration == nil && Date().timeIntervalSince(began) > 30 { throw OpenListError.unsupported }
                                try await Task.sleep(for: .milliseconds(100))
                            }
                            var read = URLRequest(url: url); read.timeoutInterval = 30
                            read.setValue("bytes=\(start)-\(last)", forHTTPHeaderField: "Range")
                            read.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                            // 先核对响应头并限制数据块，拒绝服务器退回整部文件。
                            let chunk = try await reader.read(read, start: start, last: last, size: size)
                            try Task.checkCancellation()
                            guard !request.isCancelled, chunk.count == Int(last - start + 1) else { throw OpenListError.changedFile }
                            receivedBytes += Int64(chunk.count)
                            data.respond(with: chunk)
                        }
                    }
                    if !request.isCancelled { request.finishLoading() }
                } catch {
                    if !request.isCancelled { request.finishLoading(with: error) }
                }
            }
            return true
        }
    }
    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
        didCancel request: AVAssetResourceLoadingRequest) {
        MainActor.assumeIsolated { tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel() }
    }
}
