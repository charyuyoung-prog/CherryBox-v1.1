import Foundation

/// 首页、花名册与问候设置共用轻量资料；人物目录和列表摘要按实际需求准备。
actor HomeGreetingCatalog {
    static let shared = HomeGreetingCatalog()
    nonisolated struct Snapshot: Hashable, Sendable {
        let id: UUID
        let mediaRevision: UInt64
        let directory: String
        let archive: Data?
        let importedAt: Date
        let cv: String?
        let aliases: Data?
        let roleCVs: Data?
        @MainActor static func unique(_ works: [Work]) -> [Self] {
            var seen = Set<UUID>()
            return works.filter { seen.insert($0.id).inserted }.map(Self.init)
        }
        @MainActor init(_ work: Work) {
            mediaRevision = MediaContentChanges.shared.version(for: work.id).summary
            id = work.id; directory = work.mediaDirectory; archive = work.overviewArchive
            importedAt = work.importedAt; cv = work.customCV
            aliases = work.customCVAliases; roleCVs = work.customRoleCVs
        }
    }
    nonisolated struct Result: Sendable {
        let sources: [PickSource]
        let automatic: [PickEntry]
        let sourceMilliseconds: Double
        let catalogMilliseconds: Double
        let reusedSources: Int
        let legacySources: Int
        let decodedArchives: Int
        let rebuiltCatalog: Bool
        let unreadableIDs: Set<UUID>
        var unreadableSources: Int { unreadableIDs.count }
        let information: [UUID: LibraryWorkInfo]
        let builtInformation: Int
        let retainedOtherSources: Int
        let retainedOtherArchiveBytes: Int
    }
    private struct CachedSource {
        let snapshot: Snapshot
        let summary: WorkSummaryArchive?
        let source: PickSource
        let unreadable: Bool
        var information: LibraryWorkInfo? = nil
        let version: UInt64
        var lastUsed: UInt64
    }
    private var cache: [UUID: CachedSource] = [:]
    private var previousInputs: [Snapshot] = []
    private var previousResult: Result?
    private var automaticEntries: [PickEntry] = []
    private struct SourceVersion: Equatable {
        let id: UUID
        let version: UInt64
    }
    private struct PreparedCatalog {
        let inputs: [SourceVersion]
        let entries: [PickEntry]
    }
    // 当前请求完整保留；范围外最多2048份／16MiB原档案，避免越浏览越积累。
    private static let historyLimit = 2048
    private static let historyByteLimit = 16 * 1024 * 1024
    private var catalogs: [PreparedCatalog] = []
    private var lastRequestHasPeople = false
    private var clock: UInt64 = 0
    private var sourceVersion: UInt64 = 0

    func load(_ inputs: [Snapshot], includingPeople: Bool = true, includingInformation: Bool = false) -> Result {
        var seen = Set<UUID>()
        let snapshots = inputs.filter { seen.insert($0.id).inserted }
        if snapshots == previousInputs, let previousResult,
           (!includingPeople || lastRequestHasPeople),
           (!includingInformation || previousResult.information.count == snapshots.count) {
            return Result(sources: previousResult.sources, automatic: includingPeople ? automaticEntries : [],
                          sourceMilliseconds: 0, catalogMilliseconds: 0, reusedSources: snapshots.count, legacySources: 0, decodedArchives: 0, rebuiltCatalog: false, unreadableIDs: previousResult.unreadableIDs,
                          information: includingInformation ? previousResult.information : [:], builtInformation: 0,
                          retainedOtherSources: previousResult.retainedOtherSources, retainedOtherArchiveBytes: previousResult.retainedOtherArchiveBytes)
        }
        clock &+= 1
        let started = Date()
        var next: [UUID: CachedSource] = [:]
        var sources: [PickSource] = []
        var reused = 0, legacy = 0, decoded = 0
        var unreadableIDs: Set<UUID> = []
        for snapshot in snapshots {
            if var existing = cache[snapshot.id], existing.snapshot == snapshot {
                existing.lastUsed = clock
                next[snapshot.id] = existing; sources.append(existing.source); reused += 1
                if existing.unreadable { unreadableIDs.insert(snapshot.id) }
                continue
            }
            let summary: WorkSummaryArchive?
            if let existing = cache[snapshot.id], existing.snapshot.archive == snapshot.archive {
                // CV／角色对应及文件版本独立变化时，原档案不必重复解码。
                summary = existing.summary
            } else {
                summary = WorkSummaryArchive.read(snapshot.archive)
                decoded += 1
            }
            if let summary, let existing = cache[snapshot.id], existing.summary == summary,
               existing.snapshot.mediaRevision == snapshot.mediaRevision,
               existing.snapshot.directory == snapshot.directory,
               existing.snapshot.importedAt == snapshot.importedAt,
               existing.snapshot.cv == snapshot.cv, existing.snapshot.aliases == snapshot.aliases,
               existing.snapshot.roleCVs == snapshot.roleCVs {
                let source = existing.source
                next[snapshot.id] = CachedSource(snapshot: snapshot, summary: summary, source: source, unreadable: existing.unreadable, information: existing.information, version: existing.version, lastUsed: clock)
                sources.append(source); reused += 1
                if existing.unreadable { unreadableIDs.insert(snapshot.id) }
                continue
            }
            let overview: WorkOverview
            var failed = false
            if let existing = cache[snapshot.id], existing.summary == summary,
               existing.snapshot.mediaRevision == snapshot.mediaRevision,
               existing.snapshot.directory == snapshot.directory {
                // 显示覆盖不改变媒体来源；避免为改名字再检查一遍全部图片路径。
                overview = existing.source.overview
                failed = existing.unreadable
            } else if let archive = summary,
               snapshot.directory.isEmpty || archive.imageFiles != nil || archive.imagePaths?.isEmpty == false {
                overview = Self.archivedOverview(archive, directory: snapshot.directory)
            } else {
                // 无图片索引的旧档案保留原读取规则；仅首次／资料变化时回退。
                do { overview = try WorkPresentation.overview(relativePath: snapshot.directory, archivedData: snapshot.archive) }
                catch { overview = WorkOverview(); failed = true }
                legacy += 1
            }
            if failed { unreadableIDs.insert(snapshot.id) }
            let source = PickSource(id: snapshot.id, overview: overview, importedAt: snapshot.importedAt,
                                    customCV: snapshot.cv, customCVAliases: snapshot.aliases, customRoleCVs: snapshot.roleCVs)
            sourceVersion &+= 1
            next[snapshot.id] = CachedSource(snapshot: snapshot, summary: summary, source: source, unreadable: failed,
                                            version: sourceVersion, lastUsed: clock)
            sources.append(source)
        }
        let sourceMilliseconds = Date().timeIntervalSince(started) * 1000
        let catalogStarted = Date()
        let versions = snapshots.compactMap { input in next[input.id].map { SourceVersion(id: input.id, version: $0.version) } }
        var rebuild = false
        if includingPeople {
            let prepared: PreparedCatalog
            if let existing = catalogs.first(where: { $0.inputs == versions }) { prepared = existing }
            else {
                prepared = PreparedCatalog(inputs: versions, entries: PickCatalog.build(sources))
                rebuild = true
            }
            automaticEntries = prepared.entries
            // 仅保留当前目录及一份不超过1024部的近期目录；大范围不额外多存副本。
            catalogs = [prepared] + Array(catalogs.filter { $0.inputs != versions && $0.inputs.count <= 1024 }.prefix(1))
        }
        let catalogMilliseconds = rebuild ? Date().timeIntervalSince(catalogStarted) * 1000 : 0
        var information: [UUID: LibraryWorkInfo] = [:]
        var builtInformation = 0
        if includingInformation {
            for snapshot in snapshots {
                guard var cached = next[snapshot.id] else { continue }
                if cached.information == nil {
                    cached.information = LibraryWorkInfo(overview: cached.source.overview,
                        customCV: cached.source.customCV, customCVAliases: cached.source.customCVAliases)
                    next[snapshot.id] = cached
                    builtInformation += 1
                }
                information[snapshot.id] = cached.information
            }
        }
        var retained = 0, retainedBytes = 0
        // 按最近使用顺序保留范围外来源；当前请求不被此预算截断。
        let history = cache.filter { next[$0.key] == nil }.sorted {
            $0.value.lastUsed == $1.value.lastUsed ? $0.key.uuidString < $1.key.uuidString : $0.value.lastUsed > $1.value.lastUsed
        }
        for (id, entry) in history {
            let bytes = (entry.snapshot.archive?.count ?? 0) + (entry.snapshot.aliases?.count ?? 0) + (entry.snapshot.roleCVs?.count ?? 0)
            guard retained < Self.historyLimit, bytes <= Self.historyByteLimit - retainedBytes else { continue }
            next[id] = entry; retained += 1; retainedBytes += bytes
        }
        let result = Result(sources: sources, automatic: includingPeople ? automaticEntries : [], sourceMilliseconds: sourceMilliseconds,
                            catalogMilliseconds: catalogMilliseconds,
                            reusedSources: reused, legacySources: legacy, decodedArchives: decoded, rebuiltCatalog: rebuild, unreadableIDs: unreadableIDs,
                            information: information, builtInformation: builtInformation,
                            retainedOtherSources: retained, retainedOtherArchiveBytes: retainedBytes)
        cache = next; previousInputs = snapshots; previousResult = result
        lastRequestHasPeople = includingPeople
        return result
    }

    private static func archivedOverview(_ archive: WorkSummaryArchive, directory: String) -> WorkOverview {
        // 不传mediaRoot，避免applying逐轨解析trackTags及对所有音轨检查路径。
        var overview = archive.overview
        guard !directory.isEmpty, let root = try? WorkFiles.url(for: directory) else { return overview }
        overview.mediaRoot = root
        func picture(_ path: String) -> URL? {
            if let saved = ArchiveAssets.legacyImage(directory: archive.legacyImageDirectory, path: path) { return saved }
            if let archived = ArchiveAssets.image(for: path, in: root) { return archived }
            guard BackupManifest.safePath(path), let compatible = try? WorkFiles.mediaFileURL(for: path, in: root),
                  compatible.path.hasPrefix(root.path + "/") else { return nil }
            let relative = String(compatible.path.dropFirst(root.path.count + 1))
            guard let url = try? BackupArchive.safeURL(relative, in: root),
                  let regular = try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile, regular else { return nil }
            return url
        }
        let imageDirectory = archive.legacyImageDirectory ?? directory
        let pictures = Array(Set((archive.imageFiles ?? []) + ((try? ArchiveAssets.paths(directory: imageDirectory)) ?? []))).sorted().filter {
            ["png", "jpg", "jpeg", "heic", "webp"].contains(($0 as NSString).pathExtension.lowercased())
        }.compactMap(picture)
        let covers = pictures.filter { !$0.pathComponents.contains(WorkDocumentOrganization.imageFolder) }
        overview.cover = covers.first { ["cover", "folder", "封面"].contains($0.deletingPathExtension().lastPathComponent.lowercased()) } ?? covers.first
        if let path = archive.defaultCoverPath ?? (try? ArchiveAssets.cover(directory: imageDirectory)), let cover = picture(path) { overview.cover = cover }
        overview.artwork = pictures.filter { $0 != overview.cover }
        for (key, path) in archive.imagePaths ?? [:] {
            guard let url = picture(path) else { continue }
            if key == "cover" {
                if let original = overview.cover, original != url, !overview.artwork.contains(original) { overview.artwork.append(original) }
                overview.cover = url
            }
            else { overview.roleArtwork[key] = url }
            if !overview.artwork.contains(url) { overview.artwork.append(url) }
        }
        if let reference = archive.coverImage { overview.cover = try? reference.url() }
        else if archive.coverSelectionFrozen == true {
            if let source = overview.cover, !overview.artwork.contains(source) { overview.artwork.append(source) }
            overview.cover = nil
        }
        for (key, reference) in archive.roleImages ?? [:] { overview.roleArtwork[key] = try? reference.url() }
        return overview
    }
}

/// 复用现有人物缓存的完整失效规则，避免重进页面重复合并同一份整理资料。
@MainActor enum HomeGreetingPeopleCache {
    static let shared = PickEntriesCache()
}
