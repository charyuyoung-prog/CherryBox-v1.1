import Foundation

/// 人物／首页所需的只读投影；跳过音轨标签、逐轨编辑及网页图文，兼容旧档案格式。
nonisolated struct WorkSummaryArchive: Decodable, Equatable, Sendable {
    let fields: [String: String]
    let userFields: [String: String]?
    let synopsis: String
    let characters: String
    let roleAliases: [String: String]?
    let sourceNameAliases: [String: String]?
    let imagePaths: [String: String]?
    let defaultCoverPath: String?
    let coverImage: ArchivedWorkImage?
    let roleImages: [String: ArchivedWorkImage]?
    let legacyImageDirectory: String?
    let coverFollowingRoleIDs: [String]?
    let coverSelectionFrozen: Bool?
    let imageFiles: [String]?

    private enum CodingKeys: String, CodingKey {
        case fields, userFields, synopsis, characters, roleAliases, sourceNameAliases, imagePaths, mediaFiles, defaultCoverPath, coverImage, roleImages, coverFollowingRoleIDs, coverSelectionFrozen, legacyImageDirectory
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fields = try values.decode([String: String].self, forKey: .fields)
        userFields = try values.decodeIfPresent([String: String].self, forKey: .userFields)
        synopsis = try values.decode(String.self, forKey: .synopsis)
        characters = try values.decode(String.self, forKey: .characters)
        roleAliases = try values.decodeIfPresent([String: String].self, forKey: .roleAliases)
        sourceNameAliases = try values.decodeIfPresent([String: String].self, forKey: .sourceNameAliases)
        coverImage = try values.decodeIfPresent(ArchivedWorkImage.self, forKey: .coverImage)
        roleImages = try values.decodeIfPresent([String: ArchivedWorkImage].self, forKey: .roleImages)
        legacyImageDirectory = try values.decodeIfPresent(String.self, forKey: .legacyImageDirectory)
        coverFollowingRoleIDs = try values.decodeIfPresent([String].self, forKey: .coverFollowingRoleIDs)
        coverSelectionFrozen = try values.decodeIfPresent(Bool.self, forKey: .coverSelectionFrozen)
        defaultCoverPath = try values.decodeIfPresent(String.self, forKey: .defaultCoverPath)
        imagePaths = try values.decodeIfPresent([String: String].self, forKey: .imagePaths)
        // 旧格式仍需读取路径数组，但只保留图片；音频路径变化不使人物结果失效。
        imageFiles = try values.decodeIfPresent([String].self, forKey: .mediaFiles)?.filter {
            ["png", "jpg", "jpeg", "heic", "webp"].contains(($0 as NSString).pathExtension.lowercased())
        }
    }
    static func read(_ data: Data?) -> Self? {
        data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    var overview: WorkOverview {
        var result = WorkOverview()
        result.fields = fields; result.userFields = userFields
        result.synopsis = synopsis; result.characters = characters
        result.roleAliases = roleAliases ?? [:]; result.sourceNameAliases = sourceNameAliases ?? [:]
        result.imagePaths = imagePaths ?? [:]; result.mediaFiles = imageFiles; result.defaultCoverPath = defaultCoverPath
        result.legacyImageDirectory = legacyImageDirectory
        result.coverImage = coverImage; result.cover = coverImage.flatMap { try? $0.url() }
        result.coverSelectionFrozen = coverSelectionFrozen == true
        result.coverFollowingRoleIDs = Set(coverFollowingRoleIDs ?? [])
        result.roleImages = roleImages ?? [:]
        for (key, reference) in result.roleImages { result.roleArtwork[key] = try? reference.url() }
        return result
    }
}
