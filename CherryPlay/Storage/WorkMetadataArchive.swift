import Foundation

/// 存文字元数据与档案图引用，不存音频、字幕正文、图片二进制或附件，也不覆盖用户整理字段。
nonisolated struct WorkMetadataArchive: Codable, Sendable {
    /// 用户明确跳过缺失通知的在线音轨，仍保留其整理和收听记录。
    var openListSkippedTrackIDs: [String]?
    var localInventorySkippedTrackIDs: [String]?
    /// 已进入文件清单，仍可接回旧记录的音轨。
    var manuallyMatchedTrackIDs: [String]? = nil
    var inventoryCandidateTrackIDs: [String]?
    var importFallbackTitle: String? = nil
    var codeFromFilename: Bool? = nil
    var fields: [String: String]
    var userFields: [String: String]? = nil
    var synopsis: String
    var characters: String
    var appreciation: String? = nil
    var characterIntroductionOrigins: [String: String]? = nil
    /// 独立的网页原文图文与译文；不强塞进结构化角色字段。
    var dlsiteDescription: DLsiteDescription? = nil
    /// 用户确认更新后的文字优先于导入时的媒体副本；旧档案缺字段仍按回退规则读取。
    var isUserUpdate: Bool? = nil
    var roleAliases: [String: String]? = nil
    var sourceNameAliases: [String: String]? = nil
    /// 图片按逻辑相对路径引用私人档案副本；cover 或稳定角色身份作为对应键。
    var imagePaths: [String: String]? = nil
    var defaultCoverPath: String? = nil
    var coverImage: ArchivedWorkImage? = nil
    /// 以稳定角色身份引用独立作品档案图，不依赖源目录。
    var roleImages: [String: ArchivedWorkImage]? = nil
    /// 网页采集后采用的图，键沿用文档清单中的逻辑路径。
    var documentImages: [String: ArchivedWorkImage]? = nil
    var legacyImageDirectory: String? = nil
    /// 已确认跟随作品封面的角色；新增同名源图不能悄悄替换这个选择。
    var coverFollowingRoleIDs: [String]? = nil
    var coverSelectionFrozen: Bool? = nil
    var audioFilePaths: [String: String]? = nil
    /// 记录最近一次对应的文件名，取消对应后仍能按最近来源识别，不回退到最初路径。
    var lastAudioPaths: [String: String]? = nil
    /// 重新建档迁回记录后，继续沿用原音轨名的双扩展名字幕。
    var subtitleOriginalPaths: [String: String]? = nil

    /// 媒体路径索引只保存相对路径，浏览页面无需重新枚举目录。旧档案允许缺少此字段。
    var mediaFiles: [String]? = nil
    /// 最近一次媒体扫描确认的实际可播放文件及其时长，独立于历史曲目记录。
    var mediaAudioDurations: [String: Double]? = nil
    var trackTags: [String: [String]]? = nil
    /// 用户逐轨整理按稳定 UUID 保存，路径变化时仍沿用。
    var trackEdits: [String: TrackMetadataEdit]? = nil

    init(_ overview: WorkOverview) {
        importFallbackTitle = overview.importFallbackTitle
        codeFromFilename = overview.codeFromFilename
        mediaFiles = overview.mediaFiles
        mediaAudioDurations = overview.mediaAudioDurations
        if let root = overview.mediaRoot {
            trackTags = Dictionary(uniqueKeysWithValues: overview.trackTags.compactMap { path, tags in
                guard path.hasPrefix(root.path + "/") else { return nil }
                return (String(path.dropFirst(root.path.count + 1)), tags)
            })
        }
        trackEdits = overview.trackEdits.isEmpty ? nil : overview.trackEdits
        fields = overview.fields
        userFields = overview.userFields
        synopsis = overview.synopsis
        characters = overview.characters
        appreciation = overview.appreciation
        characterIntroductionOrigins = overview.characterIntroductionOrigins.isEmpty ? nil : overview.characterIntroductionOrigins
        dlsiteDescription = overview.dlsiteDescription
        roleAliases = overview.roleAliases.isEmpty ? nil : overview.roleAliases
        sourceNameAliases = overview.sourceNameAliases.isEmpty ? nil : overview.sourceNameAliases
        imagePaths = overview.imagePaths.isEmpty ? nil : overview.imagePaths
        coverImage = overview.coverImage
        roleImages = overview.roleImages.isEmpty ? nil : overview.roleImages
        documentImages = overview.documentImages.isEmpty ? nil : overview.documentImages
        legacyImageDirectory = overview.legacyImageDirectory
        coverFollowingRoleIDs = overview.coverFollowingRoleIDs.isEmpty ? nil : overview.coverFollowingRoleIDs.sorted()
        coverSelectionFrozen = overview.coverSelectionFrozen ? true : nil
        audioFilePaths = overview.audioFilePaths.isEmpty ? nil : overview.audioFilePaths
        openListSkippedTrackIDs = overview.openListSkippedTrackIDs.isEmpty ? nil : overview.openListSkippedTrackIDs
        localInventorySkippedTrackIDs = overview.localInventorySkippedTrackIDs.isEmpty ? nil : overview.localInventorySkippedTrackIDs
        manuallyMatchedTrackIDs = overview.manuallyMatchedTrackIDs.isEmpty ? nil : overview.manuallyMatchedTrackIDs
        inventoryCandidateTrackIDs = overview.inventoryCandidateTrackIDs.isEmpty ? nil : overview.inventoryCandidateTrackIDs
        subtitleOriginalPaths = overview.subtitleOriginalPaths.isEmpty ? nil : overview.subtitleOriginalPaths
        defaultCoverPath = overview.defaultCoverPath
        if defaultCoverPath == nil, let cover = overview.cover, let root = overview.mediaRoot,
           cover.path.hasPrefix(root.path + "/") {
            defaultCoverPath = String(cover.path.dropFirst(root.path.count + 1))
        }
    }

    static func read(_ data: Data?) -> Self? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    var hasContent: Bool {
        !fields.isEmpty || userFields?.isEmpty == false || !synopsis.isEmpty || !characters.isEmpty || appreciation != nil || dlsiteDescription != nil || importFallbackTitle != nil || trackEdits?.isEmpty == false || trackTags?.isEmpty == false || coverImage != nil || roleImages?.isEmpty == false || documentImages?.isEmpty == false
    }

    func applying(to live: WorkOverview, mediaRoot: URL? = nil) -> WorkOverview {
        var result = live
        result.appreciation = appreciation ?? live.appreciation
        result.audioFilePaths = audioFilePaths ?? [:]
        result.openListSkippedTrackIDs = openListSkippedTrackIDs ?? []
        result.localInventorySkippedTrackIDs = localInventorySkippedTrackIDs ?? []
        result.manuallyMatchedTrackIDs = manuallyMatchedTrackIDs ?? []
        result.inventoryCandidateTrackIDs = inventoryCandidateTrackIDs ?? []
        result.subtitleOriginalPaths = subtitleOriginalPaths ?? [:]
        result.importFallbackTitle = importFallbackTitle
        result.userFields = userFields
        result.characterIntroductionOrigins = characterIntroductionOrigins ?? [:]
        result.dlsiteDescription = dlsiteDescription?.valid == true ? dlsiteDescription : nil
        result.trackEdits = trackEdits ?? [:]
        result.codeFromFilename = codeFromFilename
        result.mediaFiles = live.mediaFiles ?? mediaFiles
        result.mediaAudioDurations = mediaAudioDurations ?? live.mediaAudioDurations
        if let root = mediaRoot {
            result.mediaRoot = root
            for (path, tags) in trackTags ?? [:] where BackupManifest.safePath(path) {
                let file = (try? WorkFiles.mediaFileURL(for: path, in: root)) ?? root.appendingPathComponent(path)
                let key = file.path.precomposedStringWithCanonicalMapping
                if result.trackTags[key] == nil { result.trackTags[key] = tags }
            }
        }
        result.roleAliases = roleAliases ?? [:]
        result.sourceNameAliases = sourceNameAliases ?? [:]
        result.imagePaths = imagePaths ?? [:]
        result.legacyImageDirectory = legacyImageDirectory
        result.defaultCoverPath = defaultCoverPath ?? live.defaultCoverPath
        if let path = defaultCoverPath, BackupManifest.safePath(path) {
            if let saved = ArchiveAssets.legacyImage(directory: legacyImageDirectory, path: path) {
                result.cover = saved
            } else if let mediaRoot {
                result.cover = try? WorkFiles.mediaFileURL(for: path, in: mediaRoot)
            }
        }
        let root = mediaRoot.map { (try? WorkFiles.canonicalDirectory($0)) ?? $0.standardizedFileURL }
        for (key, path) in imagePaths ?? [:] where BackupManifest.safePath(path) {
            let url: URL
            if let saved = ArchiveAssets.legacyImage(directory: legacyImageDirectory, path: path) {
                url = saved
            } else if let root {
                let candidate = (try? WorkFiles.mediaFileURL(for: path, in: root)) ?? root.appendingPathComponent(path)
                let canonical = try? candidate.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
                url = canonical.map { URL(fileURLWithPath: $0) } ?? candidate.standardizedFileURL
                guard url.path.hasPrefix(root.path + "/") || ArchiveAssets.isPrivateImage(url) else { continue }
            } else { continue }
            if key == "cover" {
                // 自定义封面切换后，来源封面仍可从本地图片重新选择。
                if let original = result.cover, original != url, !result.artwork.contains(original) { result.artwork.append(original) }
                result.cover = url
            }
            else { result.roleArtwork[key] = url }
            if !result.artwork.contains(url) { result.artwork.append(url) }
        }
        result.coverSelectionFrozen = coverSelectionFrozen == true
        result.coverImage = coverImage ?? live.coverImage
        if let reference = result.coverImage {
            if let root, let source = result.cover,
               source.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/"),
               !result.artwork.contains(source) {
                result.artwork.append(source)
            }
            // 即使关联目录为空或已移动，也只显示档案选定的图；缺副本时不换成别的源图。
            result.cover = try? reference.url()
        }
        if result.coverImage == nil && result.coverSelectionFrozen {
            if let source = result.cover, !result.artwork.contains(source) { result.artwork.append(source) }
            result.cover = nil
        }
        result.coverFollowingRoleIDs = Set(coverFollowingRoleIDs ?? [])
        result.roleImages = roleImages ?? live.roleImages
        result.documentImages = documentImages ?? live.documentImages
        for (key, reference) in result.roleImages {
            result.roleArtwork[key] = try? reference.url()
        }
        if isUserUpdate == true {
            result.fields = fields; result.synopsis = synopsis; result.characters = characters
            return result
        }
        result.fields = fields.merging(live.fields) { _, current in current }
        if result.synopsis.isEmpty { result.synopsis = synopsis }
        if result.characters.isEmpty { result.characters = characters }
        return result
    }

    mutating func freezeArtworkChoices(owner: UUID) {
        if coverFollowingRoleIDs == nil {
            let old = applying(to: WorkOverview())
            coverFollowingRoleIDs = PickCatalog.build([PickSource(id: owner, overview: old)]).filter {
                roleImages?[$0.id] == nil && imagePaths?[$0.id] == nil && $0.cover == old.cover
            }.map(\.id).sorted()
        }
        coverSelectionFrozen = true
    }

    /// 明确文件操作后只维护当前媒体索引；历史音轨和统计不参与文件数量／时长。
    mutating func updateMediaIndex(files: [String], durations: [String: Double] = [:]) {
        mediaFiles = files.filter(BackupManifest.safePath).sorted()
        if let previous = mediaAudioDurations {
            let paths = Set(mediaFiles ?? [])
            mediaAudioDurations = previous.filter { paths.contains($0.key) }
                .merging(durations.filter { paths.contains($0.key) && $0.value.isFinite && $0.value > 0 }) { _, current in current }
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}
