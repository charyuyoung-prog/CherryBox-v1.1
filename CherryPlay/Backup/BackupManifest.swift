import Foundation
import SwiftData

nonisolated enum BackupError: LocalizedError {
    case invalid, version, unsafePath, incomplete, conflict, space, singleWorkNeedsEmptyLibrary, reimportedLibraryUseRecords
    var errorDescription: String? {
        switch self {
        case .invalid: "这不是有效的 CherryPlay 备份，或资料引用不完整。"
        case .version: "这个备份版本暂不支持。请使用与备份兼容的 CherryPlay 版本。"
        case .unsafePath: "备份包含异常路径、重复文件或链接，无法安全恢复。"
        case .incomplete: "备份文件不完整或校验失败，原有资料未被替换。"
        case .conflict: "备份中的标识与现有资料不一致，无法安全合并。原有资料保持不变。"
        case .reimportedLibraryUseRecords: "检测到已重新导入的同 RJ／BJ 编号作品。请使用“只导入播放记录和人物标签”，按新文件夹保留新音轨；本次未恢复旧档案。"
        case .space: "设备剩余空间不足。完整备份或恢复需要额外的临时空间。"
        case .singleWorkNeedsEmptyLibrary: "这是单作品导出中的档案包，仅支持恢复到空资料库。请保留现有资料，使用全库备份进行整库恢复。"
        }
    }
}

nonisolated struct BackupTrack: Codable, Sendable {
    var openListFile: Data? = nil
    var openListAvailable: Bool? = nil
    var id: UUID
    var relativePath: String
    var duration: Double?
    var defaultOrder: Int
    var listeningPosition: Double
    var lastListenedAt: Date?
    var playbackSeconds: Double? = nil
    var listeningDays: Data? = nil
    var laterPosition: Int? = nil
}
nonisolated struct BackupPickProfile: Codable, Sendable {
    var mergedIntoCatalogID: String? = nil
    var trashedAt: Date? = nil
    var permanentlyDeleted: Bool? = nil
    var trashName: String? = nil
    var excludedWorkIDs: Data? = nil
    var catalogID: String
    var isFavorite: Bool? = nil
    var automaticIdentityName: String? = nil
    var sourceWorkID: UUID?
    var customName: String?
    var customActor: String?
    var customFields: Data?
    var customIntroduction: String?
    var silhouette: String?
    var linkedWorkIDs: [UUID]
    var customTags: Data? = nil
    var customPhoto: Data? = nil
    var archivedEntryData: Data? = nil
    var detailLayout: Data? = nil
}
nonisolated struct BackupWork: Codable, Sendable {
    var restoredListening: Data? = nil
    var playerArtworkPlacements: Data? = nil
    var salesPlatform: String? = nil
    var id: UUID
    var officialTitle: String
    var customTitle: String
    var customSynopsis: String? = nil
    var customCharacters: String? = nil
    var excludedAudioPaths: Data? = nil
    var documentOrganization: Data? = nil
    var customCV: String? = nil
    var customCVAliases: Data? = nil
    var customRoleCVs: Data? = nil
    var customRoleAppearances: Data? = nil
    var openListSource: Data? = nil
    var usesOpenList: Bool? = nil
    var openListExcludedPaths: Data? = nil
    var openListFolderOverrides: Data? = nil
    var overviewArchive: Data? = nil
    var importedAt: Date
    var favorite: Bool
    var isHidden: Bool
    var trashedAt: Date? = nil
    var isPinnedToHome: Bool
    var audioFolderOverrides: Data?
    var mediaDirectory: String
    var fileCount: Int
    var audioCount: Int
    var trackRecordsVersion: Int
    var tracks: [BackupTrack]
    var directories: [String] = []
}
nonisolated struct BackupMember: Codable, Sendable {
    var id: UUID
    var targetID: UUID?
    var addedAt: Date
    var position: Int
    var review: String? = nil
}
nonisolated struct BackupList: Codable, Sendable {
    var id: UUID
    var name: String
    var detail: String
    var coverWorkID: UUID?
    var usesCustomOrder: Bool
    var createdAt: Date
    var updatedAt: Date
    var lastListenedAt: Date?
    var position: Int
    var items: [BackupMember]
}
nonisolated struct BackupFile: Codable, Sendable {
    var workID: UUID
    var path: String
    var size: Int64
    var sha256: String
    var archivePath: String { "media/\(workID.uuidString)/\(path)" }
}
nonisolated struct BackupGreetingImage: Codable, Sendable {
    var filename: String
    var size: Int64
    var sha256: String
    var archivePath: String { "greeting/" + filename }
}
nonisolated struct BackupPayload: Sendable {
    var archivePath: String
    var size: Int64
    var sha256: String
}
nonisolated struct BackupArchiveImage: Codable, Sendable {
    var path: String
    var size: Int64
    var sha256: String
    var archivePath: String { "archive-images/" + path }
}
nonisolated struct BackupPreferences: Codable, Sendable {
    var booleans: [String: Bool]
    var strings: [String: String]
    var integers: [String: Int]? = nil
    static let booleanDefaults: [String: Bool] = [
        HomeHeaderPreferences.enabledKey: true,
        LibraryAudioFilter.defaultHideWithoutAudioKey: false,
        "detail.groupTracks": true, "detail.showContentElements": true,
        "playback.resumeByDefault": true,
        "playback.muteDeviceSpeaker": true, "privacy.lockScreenArtwork": true, "privacy.blurArtwork": false, "privacy.hideWorkNames": false,
        PlaybackDefaultPreferences.subtitlesKey: true,
        PlaybackDefaultPreferences.faceTimeHeaderFollowsControlsKey: false,
        PlaybackDefaultPreferences.portraitTitleFollowsControlsKey: true,
        PlaybackDefaultPreferences.faceTimeButtonsFollowControlsKey: true,
        "library.descending": true, "collections.descending": true,
        "collections.recentDescending": true, "collections.workMemberDescending": true,
        "collections.trackMemberDescending": true, "collections.showReviewControls": false
    ]
    static let stringOptions: [String: [String]] = [
        "appearance.theme": ["day", "night", "system"],
        PlaybackDefaultPreferences.playerStyleKey: PlayerStyle.allCases.map(\.rawValue),
        PlaybackDefaultPreferences.subtitleModeKey: [""] + PlaybackSubtitlePreference.allCases.map(\.rawValue),
        "library.displayMode": ["compact", "grid", "list"],
        "library.sort": ["imported", "listened", "title", "released", "purchased"],
        "collections.kind": ["works", "pick", "tracks", "recent"],
        "collections.displayMode": ["compact", "grid", "list"],
        "collections.workMemberDisplayMode": ["list", "grid", "compact"],
        "collections.trackMemberDisplayMode": ["list", "grid", "compact"],
        "collections.sort": ["updated", "created", "listened", "name", "custom", "frequent", "random"],
        "collections.listeningPeriod": ["all", "week", "month"],
        "collections.recentSection": ["works", "tracks"],
        "collections.recentPeriod": ["month", "week", "all"],
        "collections.recentProgress": ["all", "unfinished", "finished"],
        "collections.recentSort": ["listened", "frequent"],
        "collections.workMemberSort": ["listOrder", "title", "imported", "listened", "frequent", "random"],
        "collections.trackMemberSort": ["listOrder", "title", "duration", "listened", "frequent", "random"]
    ].merging(Dictionary(uniqueKeysWithValues: PlayerStyle.allCases.map {
        ($0.subtitlePreferenceKey, [""] + $0.subtitleOptions.map(\.rawValue))
    })) { existing, _ in existing }
    @MainActor static func capture(from defaults: UserDefaults = .standard) -> Self {
        var strings = Dictionary(uniqueKeysWithValues: stringOptions.map { key, options in
            let value = defaults.string(forKey: key) ?? options[0]
            return (key, options.contains(value) ? value : options[0])
        })
        for (key, fallback) in HomeHeaderPreferences.defaults {
            strings[key] = HomeHeaderPreferences.normalized(defaults.string(forKey: key) ?? fallback, for: key)
        }
        let greeting = defaults.string(forKey: HomeGreetingPreferences.key) ?? ""
        strings[HomeGreetingPreferences.key] = HomeGreetingPreferences.validEncoded(greeting) ? greeting : ""
        let landscape = defaults.string(forKey: HomeGreetingPreferences.landscapeKey) ?? greeting
        strings[HomeGreetingPreferences.landscapeKey] = HomeGreetingPreferences.validEncoded(landscape) ? landscape : ""
        let hidden = defaults.string(forKey: HomeModulePreferences.hiddenKey) ?? ""
        strings[HomeModulePreferences.hiddenKey] = HomeModulePreferences.validEncoded(hidden) ? hidden : ""
        let order = defaults.string(forKey: HomeModulePreferences.key) ?? ""
        strings[HomeModulePreferences.key] = HomeModulePreferences.validEncoded(order) ? order : ""
        let covers = defaults.string(forKey: CategoryCoverPreferences.key) ?? ""
        strings[CategoryCoverPreferences.key] = CategoryCoverPreferences.valid(covers) ? covers : ""
        return Self(booleans: Dictionary(uniqueKeysWithValues: booleanDefaults.map { key, value in
            (key, defaults.object(forKey: key) as? Bool ?? value)
        }), strings: strings, integers: [
            PlaybackSeekPreferences.backwardKey: PlaybackSeekPreferences.seconds(for: PlaybackSeekPreferences.backwardKey, defaults: defaults),
            PlaybackSeekPreferences.forwardKey: PlaybackSeekPreferences.seconds(for: PlaybackSeekPreferences.forwardKey, defaults: defaults),
            PlaybackDefaultPreferences.rateKey: PlaybackDefaultPreferences.ratePercent(in: defaults),
            BrowsePageSettings.key: BrowsePageSettings.normalized(defaults.object(forKey: BrowsePageSettings.key) as? Int ?? 12)
        ].merging(Dictionary(uniqueKeysWithValues: PlayerStyle.allCases.map { style in
            (style.subtitleFontSizeKey, PlaybackDefaultPreferences.normalizedSubtitleFontSize(defaults.integer(forKey: style.subtitleFontSizeKey)))
        })) { current, _ in current })
    }

    func validate() throws {
        guard (integers ?? [:]).allSatisfy({
            (($0.key == PlaybackSeekPreferences.backwardKey || $0.key == PlaybackSeekPreferences.forwardKey)
                && PlaybackSeekPreferences.options.contains($0.value))
                || ($0.key == PlaybackDefaultPreferences.rateKey && PlaybackDefaultPreferences.rateOptions.contains($0.value))
                || ($0.key == PlaybackDefaultPreferences.subtitleFontSizeKey && PlaybackDefaultPreferences.subtitleFontSizeOptions.contains($0.value))
                || (PlayerStyle.allCases.map(\.subtitleFontSizeKey).contains($0.key) && PlaybackDefaultPreferences.subtitleFontSizeOptions.contains($0.value))
                || ($0.key == BrowsePageSettings.key && BrowsePageSettings.options.contains($0.value))
        }), booleans.keys.allSatisfy({ Self.booleanDefaults[$0] != nil }),
              strings.filter({ $0.key != "playback.equalizer" && $0.key != "playback.defaultQueueOrder" }).allSatisfy({ Self.stringOptions[$0.key]?.contains($0.value) == true
                  || HomeHeaderPreferences.valid($0.value, for: $0.key)
                  || ($0.key == HomeGreetingPreferences.key || $0.key == HomeGreetingPreferences.landscapeKey) && HomeGreetingPreferences.validEncoded($0.value)
                  || $0.key == HomeModulePreferences.hiddenKey && HomeModulePreferences.validEncoded($0.value)
                  || $0.key == HomeModulePreferences.key && HomeModulePreferences.validEncoded($0.value)
                  || $0.key == CategoryCoverPreferences.key && CategoryCoverPreferences.valid($0.value) }) else { throw BackupError.invalid }
    }
    @MainActor func restoreMissing(in defaults: UserDefaults = .standard) {
        // 注册的默认值不算用户设置；已有持久偏好不被备份覆盖。
        let existing = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        for (key, value) in booleans where existing[key] == nil { defaults.set(value, forKey: key) }
        // 已移除的旧均衡器偏好不再恢复；仍允许打开包含该字段的旧备份。
        for (key, value) in strings where existing[key] == nil && key != "playback.equalizer" && key != "playback.defaultQueueOrder" { defaults.set(value, forKey: key) }
        for (key, value) in integers ?? [:] where existing[key] == nil { defaults.set(value, forKey: key) }
    }
}
nonisolated struct BackupManifest: Codable, Sendable {
    var format = "CherryPlayBackup"
    var version = 1
    var kind: String? = nil
    var isLightweight: Bool { (2...4).contains(version) && kind == "lightweight" }
    var createdAt = Date()
    var works: [BackupWork]
    var workLists: [BackupList]
    var trackCollections: [BackupList]
    var preferences: BackupPreferences
    var files: [BackupFile] = []
    // 可选扩展：旧备份缺少人物整理时仍可读取。
    var pickProfiles: [BackupPickProfile]? = nil
    var greetingImages: [BackupGreetingImage]? = nil
    var archiveImages: [BackupArchiveImage]? = nil
    var archivesPersonEntries: Bool? = nil
    var singleWorkExport: UUID? = nil
    var tagLibrary: Data? = nil
    var deletedTagLibraryIDs: Data? = nil
    var tagLibraryOrder: Data? = nil
    var tagCategoryTexts: Data? = nil
    var payloads: [BackupPayload] {
        files.map { BackupPayload(archivePath: $0.archivePath, size: $0.size, sha256: $0.sha256) }
        + (greetingImages ?? []).map { BackupPayload(archivePath: $0.archivePath, size: $0.size, sha256: $0.sha256) }
        + (archiveImages ?? []).map { BackupPayload(archivePath: $0.archivePath, size: $0.size, sha256: $0.sha256) }
    }

    func adoptedImagePaths() throws -> Set<String> {
        var paths = Set<String>()
        for work in works {
            guard let archive = WorkMetadataArchive.read(work.overviewArchive) else { continue }
            var images = Array((archive.roleImages ?? [:]).values)
            if let cover = archive.coverImage { images.append(cover) }
            if let documents = archive.documentImages {
                guard documents.keys.allSatisfy(WorkDocumentStore.validImagePath) else { throw BackupError.invalid }
                images += documents.values
            }
            for image in images {
                guard image.valid, image.owner == work.id else { throw BackupError.invalid }
                paths.insert("Works/\(image.owner.uuidString)/Images/\(image.filename)")
            }
        }
        for profile in pickProfiles ?? [] {
            if let filename = PickPhoto.read(profile.customPhoto)?.assetFilename {
                paths.insert("ProfileImages/" + filename)
            }
            if let data = profile.archivedEntryData {
                guard let entry = DetachedPickArchive.read(data) else { throw BackupError.invalid }
                if let filename = entry.coverAsset { paths.insert("ProfileImages/" + filename) }
            }
        }
        return paths
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }
    static func safePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0")
            && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
    static func mediaPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return safePath(path) && parts.count >= 2 && parts[0] == "Media" && UUID(uuidString: String(parts[1])) != nil
    }
    static func sourcePath(_ path: String) -> Bool {
        guard safePath(path) else { return false }
        return !path.hasPrefix(ScanFolderStore.prefix) || (try? ScanFolderStore.split(path)) != nil
    }
    static func canonical(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }
    func validate() throws {
        guard format == "CherryPlayBackup" else { throw BackupError.invalid }
        guard version == 1 || (version == 3 && kind == nil) || isLightweight else { throw BackupError.version }
        if let id = singleWorkExport {
            guard version == 4, isLightweight, works.count == 1, works.first?.id == id else { throw BackupError.invalid }
        }
        let adoptedImages = archiveImages ?? []
        if version == 4 {
            let expected = try adoptedImagePaths()
            guard Set(adoptedImages.map(\.path)) == expected, adoptedImages.count == expected.count else { throw BackupError.incomplete }
        } else if !adoptedImages.isEmpty { throw BackupError.invalid }
        if let tagLibrary, !PickTags.valid(tagLibrary) { throw BackupError.invalid }
        if let deletedTagLibraryIDs, !PickTagLibraryStore.validDeletedIDs(deletedTagLibraryIDs) { throw BackupError.invalid }
        if let tagCategoryTexts, !PickTagCategoryTexts.valid(tagCategoryTexts) { throw BackupError.invalid }
        if let tagLibraryOrder, !PickTagLibraryStore.validOrder(tagLibraryOrder) { throw BackupError.invalid }
        guard Set(PickTagLibraryStore.readOrder(tagLibraryOrder).values.flatMap { $0 }).isDisjoint(with: PickTagLibraryStore.deletedIDs(deletedTagLibraryIDs)) else { throw BackupError.invalid }
        guard Set(PickTags.read(tagLibrary).map(\.id)).isDisjoint(with: PickTagLibraryStore.deletedIDs(deletedTagLibraryIDs)) else { throw BackupError.invalid }
        func unique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }
        guard unique(works.map(\.id)), unique(works.flatMap(\.tracks).map(\.id)),
              unique(workLists.map(\.id)), unique(trackCollections.map(\.id)),
              unique(workLists.flatMap(\.items).map(\.id)), unique(trackCollections.flatMap(\.items).map(\.id)) else { throw BackupError.invalid }
        let workIDs = Set(works.map(\.id)), trackIDs = Set(works.flatMap(\.tracks).map(\.id))
        let profiles = pickProfiles ?? []
        guard Set(profiles.map(\.catalogID)).count == profiles.count else { throw BackupError.invalid }
        for profile in profiles {
            if let target = profile.mergedIntoCatalogID {
                guard target != profile.catalogID,
                      profiles.contains(where: { $0.catalogID == target && $0.mergedIntoCatalogID == nil }),
                      profile.trashedAt == nil, profile.permanentlyDeleted != true else { throw BackupError.invalid }
            }
            guard !profile.catalogID.isEmpty,
                  profile.customName.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? true,
                  profile.sourceWorkID.map({ workIDs.contains($0) }) ?? true,
                  Set(profile.linkedWorkIDs).count == profile.linkedWorkIDs.count,
                  profile.linkedWorkIDs.allSatisfy({ workIDs.contains($0) }),
                  profile.silhouette.map({ PickSilhouette(rawValue: $0) != nil }) ?? true else { throw BackupError.invalid }
            if profile.catalogID.hasPrefix("manual:"), UUID(uuidString: String(profile.catalogID.dropFirst(7))) == nil { throw BackupError.invalid }
            if profile.permanentlyDeleted == true {
                guard profile.trashedAt == nil, profile.isFavorite != true, profile.sourceWorkID == nil,
                      profile.customName == nil, profile.customActor == nil, profile.customFields == nil,
                      profile.customIntroduction == nil, profile.customTags == nil, profile.customPhoto == nil,
                      profile.silhouette == nil, profile.archivedEntryData == nil, profile.detailLayout == nil else { throw BackupError.invalid }
                continue
            }
            if profile.catalogID.hasPrefix("manual:") {
                guard UUID(uuidString: String(profile.catalogID.dropFirst(7))) != nil,
                      profile.customName != nil,
                      profile.sourceWorkID.map({ profile.linkedWorkIDs.contains($0) }) ?? true else { throw BackupError.invalid }
            } else if !profile.linkedWorkIDs.isEmpty {
                guard let name = profile.automaticIdentityName, !name.isEmpty else { throw BackupError.invalid }
            }
            if let data = profile.detailLayout, PickProfileLayout.read(data) == nil { throw BackupError.invalid }
            if let data = profile.customFields {
                guard let fields = try? JSONDecoder().decode([PickProfileField].self, from: data),
                      fields.allSatisfy({ !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw BackupError.invalid }
            }
            if let data = profile.customTags, !PickTags.valid(data) { throw BackupError.invalid }
            if profile.archivedEntryData != nil, version < 4 || archivesPersonEntries != true { throw BackupError.invalid }
            if let data = profile.customPhoto {
                if let builtin = PickBuiltinPhoto.read(data) {
                    guard builtin.builtinPortrait == profile.silhouette else { throw BackupError.invalid }
                } else {
                    guard let photo = PickPhoto.read(data) else { throw BackupError.invalid }
                    if version < 4 || photo.assetFilename == nil {
                        guard files.contains(where: { $0.workID == photo.workID && $0.path == photo.path }) else { throw BackupError.invalid }
                    }
                }
            }
        }
        let trackWorks = Dictionary(uniqueKeysWithValues: works.flatMap { work in work.tracks.map { ($0.id, work.id) } })
        var paths = Set<String>()
        for file in files {
            if isLightweight {
                guard ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "avif"].contains((file.path as NSString).pathExtension.lowercased()), file.size <= 64 * 1024 * 1024 else { throw BackupError.invalid }
            }
            guard workIDs.contains(file.workID), Self.safePath(file.path), file.size >= 0,
                  file.sha256.count == 64, file.sha256.allSatisfy({ "0123456789abcdef".contains($0) }),
                  paths.insert(Self.canonical(file.archivePath)).inserted else { throw BackupError.unsafePath }
        }
        let expectedImages = Set(HomeGreetingPreferences.allEntries(in: preferences.strings).compactMap { $0.image?.filename })
        let images = greetingImages ?? []
        guard Set(images.map(\.filename)) == expectedImages, images.count == expectedImages.count else { throw BackupError.invalid }
        for image in images {
            guard HomeGreetingImage.validFilename(image.filename), image.size >= 0, image.size <= 64 * 1024 * 1024,
                  image.sha256.count == 64, image.sha256.allSatisfy({ "0123456789abcdef".contains($0) }),
                  paths.insert(Self.canonical(image.archivePath)).inserted else { throw BackupError.unsafePath }
        }
        for image in adoptedImages {
            guard image.size > 0, image.size <= 64 * 1024 * 1024,
                  image.sha256.count == 64, image.sha256.allSatisfy({ "0123456789abcdef".contains($0) }),
                  paths.insert(Self.canonical(image.archivePath)).inserted else { throw BackupError.unsafePath }
        }
        for work in works {
            if let data = work.customRoleCVs, !WorkRoleCV.valid(data) { throw BackupError.invalid }
            if let data = work.documentOrganization {
                guard let organization = try? JSONDecoder().decode(WorkDocumentOrganization.self, from: data), organization.valid else { throw BackupError.invalid }
            }
            let workFiles = files.filter { $0.workID == work.id }
            let archive = WorkMetadataArchive.read(work.overviewArchive)
            if let data = work.overviewArchive {
                guard data.count <= 16 * 1024 * 1024, let archive, archive.legacyImageDirectory == nil else { throw BackupError.invalid }
                if version == 4, let mapping = archive.audioFilePaths {
                    guard mapping.allSatisfy({ Self.safePath($0.key) && ($0.value.isEmpty || Self.safePath($0.value)) }) else {
                        throw BackupError.unsafePath
                    }
                }
                if let mapping = archive.subtitleOriginalPaths {
                    guard mapping.allSatisfy({ Self.safePath($0.key) && Self.safePath($0.value) }) else { throw BackupError.unsafePath }
                }
                if version == 4 {
                    let organization = WorkDocumentOrganization.read(work.documentOrganization)
                    let required = WorkDocumentStore.legacyImagePaths(archive, indexed: organization.order + organization.excluded)
                    let available = Set(workFiles.map(\.path)).union((archive.documentImages ?? [:]).keys)
                    guard required.isSubset(of: available) else { throw BackupError.incomplete }
                }
                if let description = archive.dlsiteDescription {
                    guard description.valid, (description.localImages ?? []).allSatisfy({ $0.localImagePath != nil }), description.imageReferences.allSatisfy({ element in
                        guard let path = element.path else { return true }
                        return (version == 4 && archive.documentImages?[path] != nil) || workFiles.contains(where: { $0.path == path })
                    }) else { throw BackupError.invalid }
                }
            }
            if let path = archive?.defaultCoverPath {
                let hasIndependentCover = version == 4 && archive?.coverImage != nil
                guard Self.safePath(path), hasIndependentCover || workFiles.contains(where: { $0.path == path }) else { throw BackupError.invalid }
            }
            if let paths = archive?.imagePaths {
                guard paths.allSatisfy({ entry in !entry.key.isEmpty && Self.safePath(entry.value)
                    && entry.value.hasPrefix("_CherryPlayImages/") && (workFiles.contains(where: { $0.path == entry.value })
                        || (version == 4 && (entry.key == "cover" ? archive?.coverImage : archive?.roleImages?[entry.key]) != nil)) }) else { throw BackupError.invalid }
            }
            if let data = work.restoredListening, WorkListeningRecord.read(data) == nil { throw BackupError.invalid }
            let validDirectory = version == 4 ? Self.sourcePath(work.mediaDirectory) : Self.mediaPath(work.mediaDirectory)
            if let source = work.openListSource {
                guard version >= 3, OpenListSource.read(source) != nil else { throw BackupError.invalid }
            }
            if work.usesOpenList == true && work.openListSource == nil { throw BackupError.invalid }
            guard work.fileCount >= 0, work.audioCount >= 0, (0...1).contains(work.trackRecordsVersion),
                  (work.mediaDirectory.isEmpty ? ((version == 4 || work.tracks.allSatisfy { $0.openListFile != nil }) && workFiles.isEmpty && work.directories.isEmpty) : validDirectory) else { throw BackupError.invalid }
            let filePaths = Set(workFiles.map { Self.canonical($0.path) })
            var directoryPaths = Set<String>()
            for directory in work.directories {
                guard Self.safePath(directory), directoryPaths.insert(Self.canonical(directory)).inserted,
                      !filePaths.contains(Self.canonical(directory)) else { throw BackupError.unsafePath }
            }
            for path in workFiles.map(\.path) + work.directories {
                let parts = path.split(separator: "/")
                for count in 1..<parts.count {
                    guard !filePaths.contains(Self.canonical(parts.prefix(count).joined(separator: "/"))) else { throw BackupError.unsafePath }
                }
            }
            guard Set(work.tracks.map { ($0.openListFile.map { $0.base64EncodedString() } ?? "local") + ":" + Self.canonical($0.relativePath) }).count == work.tracks.count else { throw BackupError.invalid }
            for track in work.tracks {
                if let data = track.openListFile {
                    guard version >= 3, let file = OpenListFile.read(data), file.relativePath == track.relativePath else { throw BackupError.invalid }
                }
                guard Self.safePath(track.relativePath), (track.openListFile != nil || isLightweight || workFiles.contains(where: { $0.path == track.relativePath })),
                      track.laterPosition.map({ $0 >= 0 && $0 < Int.max / 2 }) ?? true,
                      track.playbackSeconds.map({ $0.isFinite && $0 >= 0 }) ?? true,
                      track.listeningDays.map(ListeningHistory.valid) ?? true,
                      track.defaultOrder >= 0, track.defaultOrder < Int.max / 2, track.listeningPosition.isFinite, track.listeningPosition >= 0,
                      track.duration.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw BackupError.invalid }
            }
        }
        for list in workLists + trackCollections {
            guard list.position >= 0, list.position < Int.max / 2, list.items.allSatisfy({ $0.position >= 0 && $0.position < Int.max / 2 }),
                  list.coverWorkID.map({ workIDs.contains($0) }) ?? true else { throw BackupError.invalid }
        }
        for list in workLists {
            let targets = list.items.compactMap(\.targetID)
            guard Set(targets).count == targets.count, targets.allSatisfy({ workIDs.contains($0) }),
                  list.coverWorkID.map({ targets.contains($0) }) ?? true else { throw BackupError.invalid }
        }
        for list in trackCollections {
            let targets = list.items.compactMap(\.targetID)
            guard Set(targets).count == targets.count, targets.allSatisfy({ trackIDs.contains($0) }),
                  list.coverWorkID.map({ cover in targets.contains { trackWorks[$0] == cover } }) ?? true else { throw BackupError.invalid }
        }
        try preferences.validate()
    }
}
