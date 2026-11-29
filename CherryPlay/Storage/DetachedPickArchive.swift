import Foundation

/// 人物整理所用的来源摘录；不是脱离故事档案的独立人物存在依据。
nonisolated struct DetachedPickArchive: Codable, Equatable, Sendable {
    var name: String
    var actor: String
    var circle: String
    var fields: [PickProfileField]
    var introduction: String
    var coverAsset: String?
    /// 仅用于判断是否仍为同一份不可变档案图，不用于读取或关联作品。
    var sourceImagePath: String? = nil
    init(_ entry: PickEntry, coverAsset: String?) {
        name = entry.name; actor = entry.actor; circle = entry.circle
        fields = entry.fields; introduction = entry.introduction; self.coverAsset = coverAsset
    }
    static func read(_ data: Data?) -> Self? {
        guard let data, data.count <= 4 * 1024 * 1024,
              let value = try? JSONDecoder().decode(Self.self, from: data), !value.name.isEmpty,
              value.sourceImagePath.map(BackupManifest.safePath) ?? true,
              value.coverAsset.map({ (try? ArchiveAssets.portrait($0)) != nil }) ?? true else { return nil }
        return value
    }
    func entry(id: String) -> PickEntry {
        var entry = PickEntry(id: id, name: name, actor: actor, circle: circle,
            cover: coverAsset.flatMap { try? ArchiveAssets.portrait($0) }, workIDs: [])
        entry.fields = fields; entry.introduction = introduction
        return entry
    }
}
