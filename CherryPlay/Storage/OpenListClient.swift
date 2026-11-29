import Foundation
import CryptoKit

nonisolated struct OpenListEntry: Identifiable, Sendable, Equatable, Codable {
    let name: String
    let path: [String]
    let isDirectory: Bool
    let size: Int64
    let modified: String
    var id: String { path.joined(separator: "/") }
}

/// OpenList 专用只读 API；令牌只在此连接会话内存中使用，目录读取按页完整核对。
actor OpenListClient {
    let connection: OpenListConnection
    private var token: String?
    private(set) var serverRefreshUnavailable = false
    init(connection: OpenListConnection) { self.connection = connection }

    func test() async throws { _ = try await list() }

    func list(path: [String] = [], refresh: Bool = false) async throws -> [OpenListEntry] {
        let serverPath = try connection.serverPath(path)
        var result: [OpenListEntry] = []
        var names = Set<String>()
        var expectedTotal: Int?
        for page in 1...100 {
            try Task.checkCancellation()
            let forcing = refresh && page == 1 && !serverRefreshUnavailable
            var body: [String: Any] = ["path": serverPath, "password": "", "page": page, "per_page": 1000, "refresh": forcing]
            let response: Listing
            do { response = try await call("api/fs/list", body: body) }
            catch OpenListError.forbidden where forcing {
                // 只读账号可能禁止强制刷新；仍重新获取服务端可读清单，不扩大账号权限。
                serverRefreshUnavailable = true; body["refresh"] = false
                response = try await call("api/fs/list", body: body)
            }
            guard response.total >= 0, response.total <= 20_000,
                  expectedTotal == nil || expectedTotal == response.total else { throw OpenListError.incompleteListing }
            expectedTotal = response.total
            for item in response.content ?? [] {
                guard OpenListConnection.validName(item.name), item.size >= 0,
                      names.insert(item.name).inserted else { throw OpenListError.incompleteListing }
                result.append(OpenListEntry(name: item.name, path: path + [item.name],
                    isDirectory: item.is_dir, size: item.size, modified: item.modified ?? ""))
            }
            guard result.count <= response.total else { throw OpenListError.incompleteListing }
            if result.count == response.total {
                return result.sorted {
                    if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
            }
            guard !(response.content ?? []).isEmpty else { throw OpenListError.incompleteListing }
        }
        throw OpenListError.responseTooLarge
    }

    /// 第一批只接 Mac 本地挂载的同站点代理，绝不把账号令牌转交给上游直链。
    func fileURL(_ entry: OpenListEntry) async throws -> URL {
        let file: FileInfo = try await call("api/fs/get", body: ["path": try connection.serverPath(entry.path), "password": ""])
        guard !file.is_dir, file.name == entry.name, file.size == entry.size,
              entry.modified.isEmpty || file.modified == entry.modified else { throw OpenListError.changedFile }
        let base = try connection.endpoint()
        guard let url = URL(string: file.raw_url), url.scheme == base.scheme,
              url.host?.lowercased() == base.host?.lowercased(), url.port == base.port,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.path.hasPrefix(base.path) else { throw OpenListError.unsafeFile }
        return url
    }

    /// 只在播放时取对应字幕，内容只驻内存；旧关联按当前音轨所在目录补查一次。
    func subtitles(for file: OpenListFile) async throws -> SRTDocument? {
        try await subtitleContent(for: file)?.document
    }
    func subtitleContent(for file: OpenListFile) async throws -> (document: SRTDocument, entry: OpenListEntry)? {
        guard file.valid else { throw OpenListError.invalidResponse }
        let entry: OpenListEntry?
        if let saved = file.subtitle { entry = saved }
        else { entry = OpenListSubtitleIndex(files: try await list(path: Array(file.entry.path.dropLast()))).match(file.entry) }
        guard let entry else { return nil }
        guard OpenListSubtitleIndex.valid(entry, for: file.entry), entry.size <= 10 * 1024 * 1024 else { throw OpenListError.responseTooLarge }
        let url = try await fileURL(entry)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (data, response) = try await OpenListMetadataTransfer.read(request, configuration: sessionConfiguration(), maxBytes: 10 * 1024 * 1024)
        try Self.checkHTTP(response)
        try Task.checkCancellation()
        guard Int64(data.count) == entry.size else { throw OpenListError.changedFile }
        _ = try await fileURL(entry)
        try Task.checkCancellation()
        return (try SRTDocument(data: data), entry)
    }

    /// 元资料采用有界接收，避免大图片或错误响应先占满内存。
    func readSmallFile(_ entry: OpenListEntry, to target: URL, limit: Int) async throws {
        guard !entry.isDirectory, entry.size >= 0, entry.size <= Int64(limit) else { throw OpenListError.responseTooLarge }
        let url = try await fileURL(entry)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (data, response) = try await OpenListMetadataTransfer.read(request, configuration: sessionConfiguration(), maxBytes: limit)
        try Self.checkHTTP(response); try Task.checkCancellation()
        guard Int64(data.count) == entry.size else { throw OpenListError.changedFile }
        _ = try await fileURL(entry)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    func download(_ entry: OpenListEntry, to target: URL) async throws {
        let url = try await fileURL(entry)
        let config = sessionConfiguration()
        let session = URLSession(configuration: config, delegate: OpenListNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        // 签名代理 URL 自身承载有限访问权，不发送用户的 JWT 或登录密码。
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Self.checkHTTP(response)
        try Task.checkCancellation()
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size.map(Int64.init) == entry.size else { throw OpenListError.changedFile }
        // 再核对服务端版本，变更或失联均不发布不确定的完整文件。
        _ = try await fileURL(entry)
        try Task.checkCancellation()
        guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    private func login() async throws {
        guard !connection.username.isEmpty else { return }
        struct Login: Decodable { let token: String }
        let password = SHA256.hash(data: Data((connection.password + "-https://github.com/alist-org/alist").utf8))
            .map { String(format: "%02x", $0) }.joined()
        let result: Login = try await request("api/auth/login/hash", body: ["username": connection.username, "password": password], token: nil)
        guard !result.token.isEmpty, !result.token.contains(where: \.isNewline) else { throw OpenListError.invalidResponse }
        token = result.token
    }

    private func call<T: Decodable>(_ route: String, body: [String: Any]) async throws -> T {
        if token == nil { try await login() }
        do { return try await request(route, body: body, token: token) }
        catch OpenListError.credentials {
            // 过期令牌只重登一次，避免错误密码触发无限请求／账户锁定。
            guard token != nil else { throw OpenListError.credentials }
            token = nil
            try await login()
            return try await request(route, body: body, token: token)
        }
    }

    private func request<T: Decodable>(_ route: String, body: [String: Any], token: String?) async throws -> T {
        let config = sessionConfiguration()
        var request = URLRequest(url: try connection.endpoint().appendingPathComponent(route))
        request.httpMethod = "POST"; request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue(token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await OpenListMetadataTransfer.read(request, configuration: config)
        try Self.checkHTTP(response)
        try Task.checkCancellation()
        let decoded: Envelope<T>
        do { decoded = try JSONDecoder().decode(Envelope<T>.self, from: data) }
        catch { throw OpenListError.invalidResponse }
        switch decoded.code {
        case 200: guard let result = decoded.data else { throw OpenListError.invalidResponse }; return result
        case 401: throw OpenListError.credentials
        case 402: throw OpenListError.otp
        case 403: throw OpenListError.forbidden
        case 404: throw OpenListError.missing
        default: throw OpenListError.server(decoded.code)
        }
    }

    nonisolated func sessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        // 私人组网／局域网直连，避免系统 HTTP 代理将私人请求转向外部代理。
        // 只作用于此 OpenList 会话，不修改手机或 Mac 的全局代理和 VPN。
        if connection.usesPrivateNetwork { config.connectionProxyDictionary = [:] }
        return config
    }

    private static func checkHTTP(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw OpenListError.invalidResponse }
        switch response.statusCode {
        case 200: return
        case 300..<400: throw OpenListError.redirect
        case 401: throw OpenListError.credentials
        case 403: throw OpenListError.forbidden
        case 404: throw OpenListError.missing
        default: throw OpenListError.server(response.statusCode)
        }
    }
    private struct Envelope<T: Decodable>: Decodable { let code: Int; let data: T? }
    private struct Item: Decodable { let name: String; let is_dir: Bool; let size: Int64; let modified: String? }
    private struct Listing: Decodable { let content: [Item]?; let total: Int }
    private struct FileInfo: Decodable { let name: String; let is_dir: Bool; let size: Int64; let modified: String?; let raw_url: String }
}

final class OpenListNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

/// 按网络数据块接收；目录JSON限制4MB，字幕沿用本地10MB上限，支持主动取消。
nonisolated private final class OpenListMetadataTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    init(maxBytes: Int) { self.maxBytes = maxBytes; super.init() }
    private var data = Data()
    private var response: URLResponse?
    private var failure: Error?
    private var completion: CheckedContinuation<(Data, URLResponse), Error>?
    static func read(_ request: URLRequest, configuration: URLSessionConfiguration, maxBytes: Int = 4 * 1024 * 1024) async throws -> (Data, URLResponse) {
        let transfer = OpenListMetadataTransfer(maxBytes: maxBytes)
        let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                transfer.completion = continuation
                session.dataTask(with: request).resume()
            }
        } onCancel: { session.invalidateAndCancel() }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if response.expectedContentLength > Int64(maxBytes) {
            failure = OpenListError.responseTooLarge; completionHandler(.cancel)
        } else { self.response = response; completionHandler(.allow) }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        guard self.data.count + data.count <= maxBytes else {
            failure = OpenListError.responseTooLarge; dataTask.cancel(); return
        }
        self.data.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = failure ?? error { completion?.resume(throwing: error) }
        else if let response { completion?.resume(returning: (data, response)) }
        else { completion?.resume(throwing: OpenListError.invalidResponse) }
        completion = nil
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
