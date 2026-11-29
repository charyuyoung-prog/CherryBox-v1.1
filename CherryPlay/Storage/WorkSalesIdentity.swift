import Foundation

/// 销售身份只用于寻找候选档案，不替代 Work UUID，也不证明音轨内容相同。
nonisolated struct WorkSalesIdentity: Hashable, Sendable {
    static let dlsite = "dlsite"
    let platform: String
    let code: String

    /// 支持 RJ 与 BJ 作品编号，保留完整前缀，避免相同数字的不同作品互相匹配。
    static func resolve(fields: [String: String], platform: String?) -> Self? {
        let declared = platform.map(normalize)
        let source = fields["销售平台"] ?? fields["平台"]
        if let declared, declared != "DLSITE" { return nil }
        if let source, normalize(source) != "DLSITE" { return nil }
        let code = normalize(fields["车牌"] ?? "")
        guard code.hasPrefix("RJ") || code.hasPrefix("BJ") else { return nil }
        let digits = code.dropFirst(2)
        guard (6...8).contains(digits.count), digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Self(platform: dlsite, code: code)
    }

    private static func normalize(_ value: String) -> String {
        let scalars = value.unicodeScalars.map { scalar -> UnicodeScalar in
            if (0xFF01...0xFF5E).contains(scalar.value) {
                return UnicodeScalar(scalar.value - 0xFEE0)!
            }
            return scalar
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// 只读取已有文字快照，不为补录扫描媒体目录。
    static func archivedFields(_ data: Data?) -> [String: String]? {
        struct Fields: Decodable { let fields: [String: String]; let userFields: [String: String]? }
        guard let data else { return nil }
        guard let archive = try? JSONDecoder().decode(Fields.self, from: data) else { return nil }
        return archive.fields.merging(archive.userFields ?? [:]) { _, edited in edited }
    }
}
