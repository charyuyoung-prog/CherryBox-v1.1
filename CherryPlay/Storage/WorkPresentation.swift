import Foundation
import AVFoundation

/// 从用户整理的本地文件生成作品页面，不改动官方信息或原文件。
nonisolated struct WorkOverview: Sendable {
    var importFallbackTitle: String?
    var codeFromFilename: Bool?
    var mediaRoot: URL?
    var mediaAudioDurations: [String: Double]?
    var mediaFiles: [String]?
    var cover: URL?
    var coverImage: ArchivedWorkImage?
    var roleImages: [String: ArchivedWorkImage] = [:]
    var documentImages: [String: ArchivedWorkImage] = [:]
    var legacyImageDirectory: String?
    var coverFollowingRoleIDs: Set<String> = []
    var coverSelectionFrozen = false
    var audioFilePaths: [String: String] = [:]
    var openListSkippedTrackIDs: [String] = []
    var localInventorySkippedTrackIDs: [String] = []
    var manuallyMatchedTrackIDs: [String] = []
    var inventoryCandidateTrackIDs: [String] = []
    var subtitleOriginalPaths: [String: String] = [:]
    var defaultCoverPath: String?
    var artwork: [URL] = []
    var fields: [String: String] = [:]
    var userFields: [String: String]? = nil
    var effectiveFields: [String: String] { fields.merging(userFields ?? [:]) { _, edited in edited } }
    var synopsis = ""
    var characters = ""
    var appreciation: String?
    var characterIntroductionOrigins: [String: String] = [:]
    var dlsiteDescription: DLsiteDescription?
    var trackTags: [String: [String]] = [:]
    var trackEdits: [String: TrackMetadataEdit] = [:]
    var roleAliases: [String: String] = [:]
    var sourceNameAliases: [String: String] = [:]
    var imagePaths: [String: String] = [:]
    var roleArtwork: [String: URL] = [:]
}

nonisolated struct PresentedTrack: Identifiable, Sendable {
    let id: UUID
    let relativePath: String
    let title: String
    let duration: Double?
    let subtitle: URL?
    let tags: [String]
    var isAvailable = true
    var hasOnlineSubtitle = false
    var hasSubtitle: Bool { subtitle != nil || hasOnlineSubtitle }
}

/// 在主线程取出数据库字段后交给文件读取任务，不跨线程传递 SwiftData 对象。
nonisolated struct StoredTrack: Equatable, Sendable {
    let id: UUID
    let relativePath: String
    let duration: Double?
    let defaultOrder: Int
}

nonisolated struct PresentedTrackGroup: Identifiable, Sendable {
    var id: String { path }
    let path: String
    let title: String
    var tracks: [PresentedTrack]
    var duration: Double { tracks.compactMap(\.duration).reduce(0, +) }
}

nonisolated struct WorkPresentation: Sendable {
    /// 本次文件读取使用的内存版本；不写入数据库或档案。
    var mediaVersion: WorkMediaVersion? = nil
    var overview = WorkOverview()
    var groups: [PresentedTrackGroup] = []
    var documents: [URL] = []
    var archivedDocumentPaths: [URL: String] = [:]
    var trackCount: Int { groups.reduce(0) { $0 + $1.tracks.count } }
    var missingTrackCount: Int { groups.flatMap(\.tracks).filter { !$0.isAvailable }.count }
    var duration: Double { groups.reduce(0) { $0 + $1.duration } }

    /// 外部原目录用于重新关联预览；不写入资料库，也不使用已有档案掩盖来源车牌。
    static func overview(directory: URL) throws -> WorkOverview {
        let root = try WorkFiles.canonicalDirectory(directory)
        return try readOverview(root: root, files: allFiles(in: root))
    }

    /// 浏览只读取已保存的档案和路径索引，不枚举媒体目录，也不重新解析文字文件。
    static func overview(relativePath: String, archivedData: Data? = nil) throws -> WorkOverview {
        let trace = PerformanceTrace.begin(.overviewRead)
        defer { trace.end() }
        let archive = WorkMetadataArchive.read(archivedData)
        guard !relativePath.isEmpty else { return archive?.applying(to: WorkOverview()) ?? WorkOverview() }
        let root = try WorkFiles.url(for: relativePath)
        var base = WorkOverview()
        base.mediaRoot = root
        base.mediaFiles = archive?.mediaFiles
        let pictures: [URL]
        let imageDirectory = archive?.legacyImageDirectory ?? relativePath
        let archivedPaths = try ArchiveAssets.paths(directory: imageDirectory)
        if archive?.mediaFiles != nil || !archivedPaths.isEmpty {
            let paths = Array(Set((archive?.mediaFiles ?? []) + archivedPaths)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            // 先按路径筛图片；不为随后会丢弃的音频／字幕逐项检查磁盘。
            pictures = try paths.filter {
                ["png", "jpg", "jpeg", "heic", "webp"].contains(($0 as NSString).pathExtension.lowercased())
                    && BackupManifest.safePath($0)
            }.map { path in
                if let saved = ArchiveAssets.legacyImage(directory: archive?.legacyImageDirectory, path: path) { return saved }
                return try WorkFiles.mediaFileURL(for: path, in: root)
            }.filter(isExistingFile)
        } else {
            // 旧档案只有文字：探测约定图片路径，不遍历目录，不写回资料库。
            let names = ["cover", "folder", "封面"] + WorkIntroduction.characters(from: archive?.characters ?? "").map { "character_" + $0.name }
            pictures = names.flatMap { name in ["jpg", "png", "jpeg", "heic", "webp"].map { root.appendingPathComponent(name).appendingPathExtension($0) } }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        let coverCandidates = pictures.filter { !$0.pathComponents.contains(WorkDocumentOrganization.imageFolder) }
        base.cover = coverCandidates.first { ["封面", "cover", "folder"].contains($0.deletingPathExtension().lastPathComponent.lowercased()) } ?? coverCandidates.first
        if let cover = try archive?.defaultCoverPath ?? ArchiveAssets.cover(directory: imageDirectory) {
            base.cover = try ArchiveAssets.legacyImage(directory: archive?.legacyImageDirectory, path: cover)
                ?? WorkFiles.mediaFileURL(for: cover, in: root)
            base.defaultCoverPath = cover
        }
        base.artwork = pictures.filter { $0 != base.cover }
        var result = archive?.applying(to: base, mediaRoot: root) ?? base
        // 旧快照可能没有音轨标签索引；只读原资料文件，不扫描音频或覆盖文字整理。
        if result.trackTags.isEmpty {
            result.trackTags = originalTrackTags(root: root, indexedFiles: result.mediaFiles)
        }
        return result
    }

    /// 缓存命中时只核对当前音轨存在性，不重扫目录、不改媒体快照或统计。
    static func checkingAvailability(_ content: WorkPresentation, directory: String) throws -> WorkPresentation {
        guard !directory.isEmpty else { return content }
        let root = try WorkFiles.url(for: directory)
        var result = content
        for group in result.groups.indices {
            for index in result.groups[group].tracks.indices {
                try Task.checkCancellation()
                let track = result.groups[group].tracks[index]
                guard !track.hasOnlineSubtitle else { continue }
                let url = try WorkFiles.audioFileURL(path: track.relativePath, id: track.id, mappings: result.overview.audioFilePaths, in: root)
                result.groups[group].tracks[index].isAvailable = FileManager.default.fileExists(atPath: url.path)
            }
        }
        return result
    }

    /// 路径索引是查找提示，不能作为当前设备上文件存在的证明。
    private static func isExistingFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    /// 仅导入或用户明确更新时读取当前文件资料。
    static func liveOverview(relativePath: String, archivedData: Data? = nil) throws -> WorkOverview {
        let trace = PerformanceTrace.begin(.overviewRead)
        defer { trace.end() }
        let archive = WorkMetadataArchive.read(archivedData)
        guard !relativePath.isEmpty else { return archive?.applying(to: WorkOverview()) ?? WorkOverview() }
        let root = try WorkFiles.url(for: relativePath)
        do {
            let canonicalRoot = try WorkFiles.canonicalDirectory(root)
            let live = try readOverview(root: canonicalRoot, files: allFiles(in: canonicalRoot))
            return archive?.applying(to: live, mediaRoot: canonicalRoot) ?? live
        } catch {
            guard let archive else { throw error }
            return archive.applying(to: WorkOverview())
        }
    }

    static func load(relativePath: String, storedTracks: [StoredTrack]? = nil, archivedData: Data? = nil,
                     durationPaths: Set<String>? = nil, coalescingFileAliases: Bool = true) async throws -> WorkPresentation {
        let trace = PerformanceTrace.begin(storedTracks == nil ? .mediaScan : .savedTrackRead, count: storedTracks?.count ?? 0)
        defer { trace.end() }
        guard !relativePath.isEmpty else {
            let overview = WorkMetadataArchive.read(archivedData)?.applying(to: WorkOverview()) ?? WorkOverview()
            let adopted = archivedDocuments(in: overview)
            let tracks = (storedTracks ?? []).sorted { $0.defaultOrder < $1.defaultOrder }.map { track in
                PresentedTrack(id: track.id, relativePath: track.relativePath,
                    title: overview.trackEdits[track.id.uuidString]?.title ?? URL(fileURLWithPath: track.relativePath).deletingPathExtension().lastPathComponent,
                    duration: track.duration, subtitle: nil, tags: overview.trackEdits[track.id.uuidString]?.tags ?? [],
                    isAvailable: false)
            }
            let groups = tracks.isEmpty ? [] : [PresentedTrackGroup(path: "", title: "音轨", tracks: tracks)]
            return WorkPresentation(overview: overview, groups: groups, documents: adopted.map(\.url),
                                    archivedDocumentPaths: Dictionary(uniqueKeysWithValues: adopted.map { ($0.url, $0.path) }))
        }
        let sourceRoot = try WorkFiles.url(for: relativePath)
        // 新扫描的枚举结果使用规范路径；截取图片与音轨的相对路径也必须用同一根目录。
        // 已有档案允许源目录缺失，读取持久记录时不要求目录存在。
        let root = storedTracks == nil ? try WorkFiles.canonicalDirectory(sourceRoot) : sourceRoot
        let files: [URL]
        var overview: WorkOverview
        if let storedTracks {
            overview = try self.overview(relativePath: relativePath, archivedData: archivedData)
            // 空标签时 overview 已尝试补读，避免立即再读同一资料文件。
            if !overview.trackTags.isEmpty, storedTracks.contains(where: {
                let file = (try? WorkFiles.mediaFileURL(for: $0.relativePath, in: root)) ?? root.appendingPathComponent($0.relativePath)
                return overview.trackTags[key(file.path)] == nil
            }) {
                let original = originalTrackTags(root: root, indexedFiles: overview.mediaFiles)
                overview.trackTags = original.merging(overview.trackTags) { _, archived in archived }
            }
            // 音频路径由持久化音轨逐条处理；索引这里只用于字幕和文档附件。
            files = try (overview.mediaFiles ?? []).filter {
                ["srt", "vtt", "lrc", "pdf", "txt", "png", "jpg", "jpeg", "heic", "webp"].contains(($0 as NSString).pathExtension.lowercased())
                    && BackupManifest.safePath($0)
            }.map { try WorkFiles.sourceFileURL(for: $0, in: root) }.filter(isExistingFile)
        } else {
            files = try allFiles(in: root)
            let live = try readOverview(root: root, files: files)
            overview = WorkMetadataArchive.read(archivedData)?.applying(to: live, mediaRoot: root) ?? live
        }
        let subtitles = Dictionary(files.filter { ["srt", "vtt", "lrc"].contains($0.pathExtension.lowercased()) }.map {
            (key($0.path), $0)
        }, uniquingKeysWith: { first, _ in first })
        var grouped: [String: [PresentedTrack]] = [:]
        let records: [StoredTrack]
        if let storedTracks {
            records = storedTracks.sorted {
                if $0.defaultOrder != $1.defaultOrder { return $0.defaultOrder < $1.defaultOrder }
                if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
                return $0.id.uuidString < $1.id.uuidString
            }
        } else {
            var scanned: [StoredTrack] = []
            for file in files where WorkFiles.playableExtensions.contains(file.pathExtension.lowercased()) {
                try Task.checkCancellation()
                let path = String(file.path.dropFirst(root.path.count + 1))
                var time: CMTime?
                if durationPaths == nil || durationPaths?.contains(path) == true {
                    let durationTrace = PerformanceTrace.begin(.audioDurationRead)
                    defer { durationTrace.end() }
                    time = try? await AVURLAsset(url: file).load(.duration)
                }
                let seconds = time.map { CMTimeGetSeconds($0) }
                let duration = seconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                scanned.append(StoredTrack(id: UUID(), relativePath: path, duration: duration, defaultOrder: scanned.count))
            }
            records = scanned
            overview.mediaAudioDurations = Dictionary(uniqueKeysWithValues: scanned.compactMap { record in
                guard let duration = record.duration, duration.isFinite, duration > 0 else { return nil }
                return (record.relativePath, duration)
            })
        }
        var groupOrders: [String: Int] = [:]
        var displayedFiles: Set<String> = []
        for (position, record) in records.enumerated() {
            try Task.checkCancellation()
            let path = record.relativePath
            let file = try WorkFiles.audioFileURL(path: path, id: record.id, mappings: overview.audioFilePaths, in: root)
            let sourcePath = overview.audioFilePaths[path] ?? (file.path.hasPrefix(root.path + "/") ? String(file.path.dropFirst(root.path.count + 1)) : path)
            // 已扫描的当前媒体是唯一清单。未匹配旧记录保留统计，但不成为额外媒体。
            if storedTracks != nil, let inventory = overview.mediaAudioDurations, inventory[sourcePath] == nil { continue }
            // 历史别名和正常路径可能指向同一文件。仅合并展示，保留持久记录与历史；
            // 管理页使用完整记录处理显隐／排序草稿，不按名称合并不同文件。
            if coalescingFileAliases || overview.mediaAudioDurations != nil, !displayedFiles.insert(file.path).inserted { continue }
            // 文件夹跟随当前关联文件；记录路径与UUID继续承载原进度、统计及整理。
            // 空对应表示尚未匹配，仍保留原目录位置，不使用缺失占位文件的内部路径。
            let mappedPath = overview.audioFilePaths[path].flatMap { $0.isEmpty ? nil : $0 }
            let displayedPath = mappedPath ?? (file.path.hasPrefix(root.path + "/") ? String(file.path.dropFirst(root.path.count + 1)) : path)
            let parent = (displayedPath as NSString).deletingLastPathComponent
            if groupOrders[parent] == nil { groupOrders[parent] = position }
            grouped[parent, default: []].append(PresentedTrack(
                id: record.id, relativePath: path, title: overview.trackEdits[record.id.uuidString]?.title ?? (((displayedPath as NSString).lastPathComponent as NSString).deletingPathExtension),
                duration: overview.mediaAudioDurations?[sourcePath] ?? record.duration,
                subtitle: subtitle(for: file, indexed: subtitles, originalPath: overview.subtitleOriginalPaths[path]
                    ?? (overview.audioFilePaths[path] == nil ? nil : path)),
                tags: overview.trackEdits[record.id.uuidString]?.tags ?? overview.trackTags[key(root.appendingPathComponent(path).path)] ?? overview.trackTags[key(file.path)] ?? [],
                isAvailable: FileManager.default.fileExists(atPath: file.path)))
        }
        let paths = grouped.keys.sorted {
            if storedTracks != nil {
                return (groupOrders[$0] ?? 0) < (groupOrders[$1] ?? 0)
            }
            let left = groupPriority($0), right = groupPriority($1)
            return left == right ? $0.localizedStandardCompare($1) == .orderedAscending : left < right
        }
        let groups = paths.map { path in
            PresentedTrackGroup(path: path,
                title: path.isEmpty ? "音轨" : (path as NSString).lastPathComponent
                    .replacingOccurrences(of: #"^\d+[\s._-]+"#, with: "", options: .regularExpression),
                tracks: grouped[path] ?? [])
        }
        // 旧档案没有媒体索引时，沿用已探测的约定图片路径。
        let namedImages = (overview.artwork + [overview.cover].compactMap { $0 }).filter { url in
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            return url.path.hasPrefix(root.path + "/")
                && (["cover", "folder", "封面"].contains(stem) || stem.hasPrefix("character_"))
        }
        let documentTypes: Set<String> = ["pdf", "txt", "png", "jpg", "jpeg", "heic", "webp"]
        var seenDocuments = Set<URL>()
        let documents = (files + namedImages).filter { file in
            guard documentTypes.contains(file.pathExtension.lowercased()), seenDocuments.insert(file).inserted else { return false }
            let relative = String(file.path.dropFirst(root.path.count + 1))
            return overview.documentImages[relative] == nil
        }
        let adopted = archivedDocuments(in: overview)
        return WorkPresentation(overview: overview, groups: groups, documents: documents + adopted.map(\.url),
                                archivedDocumentPaths: Dictionary(uniqueKeysWithValues: adopted.map { ($0.url, $0.path) }))
    }

    private static func archivedDocuments(in overview: WorkOverview) -> [(url: URL, path: String)] {
        var seen = Set<URL>()
        return overview.documentImages.sorted(by: { $0.key < $1.key }).compactMap { path, image in
            guard let url = try? image.url(), isExistingFile(url), seen.insert(url).inserted else { return nil }
            return (url, path)
        }
    }

    /// 排序保存后同步当前页面的展示快照，不重新扫描媒体。
    func applyingOrder(_ ids: [UUID]) -> Self {
        let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
        var result = self
        result.groups = groups.map { group in
            var copy = group
            copy.tracks.sort { (positions[$0.id] ?? Int.max) < (positions[$1.id] ?? Int.max) }
            return copy
        }.sorted {
            ($0.tracks.compactMap { positions[$0.id] }.min() ?? Int.max)
                < ($1.tracks.compactMap { positions[$0.id] }.min() ?? Int.max)
        }
        return result
    }

    static func timeLabel(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func groupPriority(_ path: String) -> Int {
        let first = path.split(separator: "/").first.map(String.init) ?? ""
        if first.contains("正篇") || first.contains("本篇") { return 0 }
        if first.contains("特典") { return 1 }
        return 2
    }

    private static func allFiles(in root: URL) throws -> [URL] {
        let trace = PerformanceTrace.begin(.directoryScan)
        defer { trace.end() }
        var failure: Error?
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles],
            errorHandler: { _, error in failure = error; return false }) else { throw CocoaError(.fileReadUnknown) }
        var files: [URL] = []
        for case let url as URL in enumerator {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { files.append(url) }
        }
        if let failure { throw failure }
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func readOverview(root: URL, files: [URL]) throws -> WorkOverview {
        var overview = WorkOverview()
        overview.mediaRoot = root
        overview.mediaFiles = files.map { String($0.path.dropFirst(root.path.count + 1)) }
        let pictures = files.filter { ["png", "jpg", "jpeg", "heic", "webp"].contains($0.pathExtension.lowercased()) }
        let coverCandidates = pictures.filter { !$0.pathComponents.contains(WorkDocumentOrganization.imageFolder) }
        overview.cover = coverCandidates.first { ["封面", "cover", "folder"].contains($0.deletingPathExtension().lastPathComponent.lowercased()) }
        overview.artwork = pictures.filter { $0 != overview.cover }
        if overview.cover == nil { overview.cover = coverCandidates.first }
        let documents = files.filter {
            isMetadataDocument($0)
        }.sorted {
            // 多份资料时优先作品根目录，再优先无前缀的标准名称。
            if $0.pathComponents.count != $1.pathComponents.count { return $0.pathComponents.count < $1.pathComponents.count }
            let left = $0.deletingPathExtension().lastPathComponent == "作品信息"
            let right = $1.deletingPathExtension().lastPathComponent == "作品信息"
            return left != right ? left : $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        guard let document = documents.first else { return overview }
        // 文档作为本地展示资料读取，不写回用户文件，不覆盖 SwiftData 自定义数据。
        let size = try document.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 2 * 1024 * 1024 else { return overview }
        guard let text = try? String(contentsOf: document, encoding: .utf8) else { return overview }
        let metadata = parseMetadata(text, root: root, document: document)
        overview.fields = metadata.fields
        overview.synopsis = metadata.synopsis
        overview.characters = metadata.characters
        overview.appreciation = metadata.appreciation
        overview.trackTags = metadata.trackTags
        return overview
    }

    static func originalTrackTags(root: URL, indexedFiles: [String]?) -> [String: [String]] {
        let candidates: [URL]
        if let indexedFiles {
            // 文档名判断只需路径字符串，兼容路径修正仍在真正使用候选时执行。
            candidates = indexedFiles.filter {
                ["md", "txt"].contains(($0 as NSString).pathExtension.lowercased())
                    && isMetadataDocument(URL(fileURLWithPath: $0)) && BackupManifest.safePath($0)
            }.compactMap { try? WorkFiles.mediaFileURL(for: $0, in: root) }
        } else {
            candidates = ((try? FileManager.default.contentsOfDirectory(at: root,
                includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []).filter(isMetadataDocument)
        }
        let documents = candidates.sorted {
            if $0.pathComponents.count != $1.pathComponents.count { return $0.pathComponents.count < $1.pathComponents.count }
            let left = $0.deletingPathExtension().lastPathComponent == "作品信息"
            let right = $1.deletingPathExtension().lastPathComponent == "作品信息"
            return left != right ? left : $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        guard let document = documents.first,
              document.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
              let handle = try? FileHandle(forReadingFrom: document) else { return [:] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 2 * 1024 * 1024 + 1),
              data.count <= 2 * 1024 * 1024,
              let text = String(data: data, encoding: .utf8) else { return [:] }
        return parseMetadata(text, root: root, document: document).trackTags
    }

    static func isMetadataDocument(_ url: URL) -> Bool {
        guard ["md", "txt"].contains(url.pathExtension.lowercased()) else { return false }
        let name = url.deletingPathExtension().lastPathComponent
        return name == "作品信息" || name.range(of: #"^(?:RJ|BJ)\d+[_\s-]+作品信息$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 预览和正式导入共用同一套资料解析，不读取同目录的私人媒体。
    static func parseMetadata(_ text: String, root: URL, document: URL) -> WorkOverview {
        let root = (try? WorkFiles.canonicalDirectory(root)) ?? root
        let documentParent = (try? WorkFiles.canonicalDirectory(document.deletingLastPathComponent())) ?? document.deletingLastPathComponent()
        let document = documentParent.appendingPathComponent(document.lastPathComponent)
        var overview = WorkOverview()
        overview.mediaRoot = root
        var section = ""
        var sections: [String: [String]] = [:]
        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines)
        let sectionNames: Set<String> = ["基本信息", "购买信息", "剧情简介", "赏析", "角色介绍", "角色", "音轨信息", "音轨", "曲目信息", "曲目",
            "完整音轨简介", "完整音轨介绍", "音轨简介", "音轨介绍"]
        let characterFields: Set<String> = ["姓名", "名字", "CV", "声优", "年龄", "身高", "性别", "职业", "生日", "血型", "读音", "出演", "介绍"]
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("## ") || (line.hasPrefix("【") && line.hasSuffix("】")) {
                let heading = (line.hasPrefix("## ") ? String(line.dropFirst(3)) : String(line.dropFirst().dropLast()))
                    .trimmingCharacters(in: .whitespaces)
                // 部分旧资料把角色姓名写成二级标题；仅在角色区且随后有角色字段时兼容。
                let isCharacter = ["角色介绍", "角色"].contains(section) && line.hasPrefix("## ") && !sectionNames.contains(heading)
                    && lines.dropFirst(index + 1).prefix(while: {
                        let next = $0.trimmingCharacters(in: .whitespaces)
                        return !next.hasPrefix("#") && !next.hasPrefix("【")
                    }).contains { field($0).map { characterFields.contains($0.0) } ?? false }
                if isCharacter { sections[section, default: []].append("### " + heading) }
                else { section = heading }
            } else { sections[section, default: []].append(raw) }
        }
        for section in ["基本信息", "购买信息"] {
            for line in sections[section] ?? [] {
                if let pair = field(line) { overview.fields[pair.0] = pair.1 }
            }
        }
        overview.synopsis = WorkIntroduction.withoutTrackNotes((sections["剧情简介"] ?? []).joined(separator: "\n"))
        overview.characters = WorkIntroduction.withoutTrackNotes((sections["角色介绍"] ?? sections["角色"] ?? []).joined(separator: "\n"))
        overview.appreciation = sections["赏析"]?.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var trackFields: [String: String] = [:]
        func saveTrack() {
            guard let path = trackFields["音频文件"], !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return }
            // standardizedFileURL 会把已存在文件的 /private/var 变回 /var 别名，
            // 与上面规范化的作品根目录不一致，导致合法音轨被误判为越界。
            // 上面已拒绝绝对路径和 ..；仅清理相对路径中的 .，保留同一规范根目录。
            let components = path.split(separator: "/").filter { $0 != "." }
            guard !components.isEmpty else { return }
            let file = document.deletingLastPathComponent().appendingPathComponent(components.joined(separator: "/"))
            guard file.path.hasPrefix(root.path + "/") else { return }
            let tags = (trackFields["内容要素"] ?? "").components(separatedBy: CharacterSet(charactersIn: "／/、"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            overview.trackTags[key(file.path)] = Array(NSOrderedSet(array: tags)) as? [String] ?? tags
        }
        for line in sections["音轨信息"] ?? sections["音轨"] ?? sections["曲目信息"] ?? sections["曲目"] ?? [] {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("### ") { saveTrack(); trackFields = [:] }
            else if let pair = field(line) {
                // 没有三级标题的资料也可按重复的标题／音频路径划分曲目。
                if (pair.0 == "标题" && trackFields["标题"] != nil)
                    || (pair.0 == "音频文件" && trackFields["音频文件"] != nil) {
                    saveTrack(); trackFields = [:]
                }
                trackFields[pair.0] = pair.1
            }
        }
        saveTrack()
        return overview
    }

    private static func field(_ raw: String) -> (String, String)? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("- ") || line.hasPrefix("* ") { line = String(line.dropFirst(2)) }
        guard let separator = line.firstIndex(where: { $0 == "：" || $0 == ":" }) else { return nil }
        return (String(line[..<separator]).trimmingCharacters(in: .whitespaces),
                String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces))
    }

    /// 保持同目录匹配；兼容「音轨.vtt」和「音轨.wav.vtt」，SRT、VTT、LRC依次优先。
    private static func subtitle(for audio: URL, indexed: [String: URL], originalPath: String? = nil) -> URL? {
        for type in ["srt", "vtt", "lrc"] {
            for base in subtitleBases(for: audio, originalPath: originalPath) {
                let candidate = base.appendingPathExtension(type)
                if let file = indexed[key(candidate.path)] { return file }
                if isExistingFile(candidate) { return candidate }
            }
        }
        return nil
    }

    static func directSubtitle(for audio: URL, originalPath: String? = nil) -> URL? {
        subtitle(for: audio, indexed: [:], originalPath: originalPath)
    }

    /// 显式关联后，允许在实际音频的同目录沿用原音轨的字幕名。
    /// 顺序保持当前音频名优先，不搜索其他目录或猜测其他音轨。
    private static func subtitleBases(for audio: URL, originalPath: String?) -> [URL] {
        var bases = [audio.deletingPathExtension(), audio]
        if let originalPath, BackupManifest.safePath(originalPath) {
            let name = (originalPath as NSString).lastPathComponent
            let original = audio.deletingLastPathComponent().appendingPathComponent(name)
            if WorkFiles.playableExtensions.contains(original.pathExtension.lowercased()) {
                bases += [original.deletingPathExtension(), original]
            }
        }
        // WAV 转为同名 FLAC 后，字幕仍可原地保留 .wav.vtt／.wav.srt；不依赖旧备份或旧音轨身份。
        if audio.pathExtension.lowercased() == "flac" { bases.append(audio.deletingPathExtension().appendingPathExtension("wav")) }
        return bases
    }

    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }
}
