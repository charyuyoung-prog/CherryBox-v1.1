import Foundation
import Security

/// 首轮只保存一份连接；不加入作品数据库，也不参与资料库备份。
nonisolated struct OpenListConnection: Codable, Equatable, Sendable {
    var address = ""
    var username = ""
    var password = ""
    var rootPath = "/"

    func endpoint() throws -> URL {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: input),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              !(parts.percentEncodedPath.removingPercentEncoding ?? "").split(separator: "/").contains("..")
        else { throw OpenListError.invalidAddress }
        guard scheme == "https" || Self.isPrivateHost(host) else { throw OpenListError.requiresHTTPS }
        guard !username.contains(where: \.isNewline),
              !username.isEmpty || password.isEmpty else { throw OpenListError.invalidUsername }
        parts.scheme = scheme
        _ = try Self.pathComponents(rootPath)
        if !parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath += "/" }
        guard let url = parts.url else { throw OpenListError.invalidAddress }
        return url
    }

    static func pathComponents(_ path: String) throws -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.allSatisfy(validName) else { throw OpenListError.invalidAddress }
        return parts
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    func serverPath(_ path: [String]) throws -> String {
        guard path.allSatisfy(Self.validName) else { throw OpenListError.invalidAddress }
        return "/" + (try Self.pathComponents(rootPath) + path).joined(separator: "/")
    }

    var usesPrivateNetwork: Bool {
        guard let host = try? endpoint().host else { return false }
        return Self.isPrivateHost(host) || host.lowercased().hasSuffix(".ts.net")
    }

    private static func isPrivateHost(_ raw: String) -> Bool {
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") { return true }
        if !host.contains("."), !host.contains(":"), host.contains(where: \.isLetter), !host.hasPrefix("0x") { return true }
        let components = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = components.compactMap { UInt8($0) }
        if components.count == 4, octets.count == 4 {
            return octets[0] == 10 || octets[0] == 127 ||
                (octets[0] == 192 && octets[1] == 168) ||
                (octets[0] == 172 && (16...31).contains(octets[1])) ||
                (octets[0] == 169 && octets[1] == 254) ||
                (octets[0] == 100 && (64...127).contains(octets[1]))
        }
        return host == "::1" || (host.contains(":") &&
            (host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80:")))
    }
}

nonisolated enum OpenListError: LocalizedError {
    case invalidAddress, requiresHTTPS, invalidUsername, credentials, forbidden, missing
    case redirect, unsupported, invalidResponse, responseTooLarge, incompleteListing, server(Int), storage, otp, unsafeFile, changedFile

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "请填写完整的 OpenList 站点地址，以 https:// 或私人网络 http:// 开头；账号密码请填在下方。"
        case .requiresHTTPS: "公网地址请使用 HTTPS；HTTP 仅支持局域网或私人组网地址。"
        case .invalidUsername: "请检查用户名：不能含换行；填写密码时也需要填写用户名。"
        case .credentials: "账号或密码不正确，请检查 OpenList 登录信息。"
        case .forbidden: "此账号没有读取权限，请检查服务器的 OpenList 权限。"
        case .missing: "未找到这个文件夹，请检查 OpenList 地址和路径。"
        case .redirect: "服务器要求跳转，请填写最终的 OpenList 文件夹地址后重试。"
        case .unsupported: "该地址未提供可读取的 OpenList 文件夹，请检查是否填成了网页登录地址。"
        case .invalidResponse: "服务器返回的内容不是有效的 OpenList 文件夹信息。"
        case .responseTooLarge: "返回内容过大，已停止读取。请改用范围较小的文件夹。"
        case .incompleteListing: "部分目录信息无法读取，未更新列表。请检查权限后重试。"
        case .server(let code): "服务器暂时未能完成请求（HTTP \(code)）。"
        case .otp: "该账号需要动态验证码，请使用专用的只读账号连接。"
        case .unsafeFile: "文件地址不属于当前 OpenList 站点，请在服务端为本地存储启用代理后重试。"
        case .changedFile: "文件在传输期间发生变化或未完整下载，请重新读取目录后重试。"
        case .storage: "未能读写本机连接配置，请解锁设备后重试。"
        }
    }
}

/// 地址和凭据一起存本机钥匙串，不写 UserDefaults、日志、URL 或备份。
nonisolated enum OpenListConnectionStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "CherryPlay") + ".openlist",
         kSecAttrAccount as String: "primary-connection",
         kSecAttrSynchronizable as String: false]
    }

    static func load() throws -> OpenListConnection? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let connection = try? JSONDecoder().decode(OpenListConnection.self, from: data)
        else { throw OpenListError.storage }
        return connection
    }

    static func save(_ connection: OpenListConnection) throws {
        _ = try connection.endpoint()
        let data = try JSONEncoder().encode(connection)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item.merge(attributes) { _, new in new }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw OpenListError.storage }
        } else if status != errSecSuccess { throw OpenListError.storage }
    }
    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw OpenListError.storage }
    }
}
