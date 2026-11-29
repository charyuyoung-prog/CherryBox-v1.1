import Foundation

/// 内置头像只保存素材名称及构图；复用customPhoto可选数据，不复制素材或改变模型身份。
nonisolated struct PickBuiltinPhoto: Codable, Equatable, Sendable {
    let builtinPortrait: String
    let adjustment: ArtworkAdjustment
    var valid: Bool { PickSilhouette(rawValue: builtinPortrait) != nil && adjustment.valid }
    static func read(_ data: Data?) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return nil }
        return value
    }
}
