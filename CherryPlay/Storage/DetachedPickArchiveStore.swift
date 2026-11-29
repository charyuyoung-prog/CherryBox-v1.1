import Foundation
import SwiftData

/// 人物摘录的资源准备只接收纯值，不读取媒体目录，也不保存模型。
nonisolated enum DetachedPickArchiveStore {
    struct Prepared: Sendable {
        var data: Data
        var created: String?
        func discard() {
            if let created, let url = try? ArchiveAssets.portrait(created) { try? FileManager.default.removeItem(at: url) }
        }
    }
    static func prepare(entry: PickEntry, previous: Data? = nil) throws -> Prepared {
        try Task.checkCancellation()
        var proposed = DetachedPickArchive(entry, coverAsset: nil)
        if let cover = entry.cover {
            let prefix = ArchiveAssets.root().standardizedFileURL.path + "/"
            let path = cover.standardizedFileURL.path
            if path.hasPrefix(prefix) {
                let relative = String(path.dropFirst(prefix.count)), parts = relative.split(separator: "/")
                if parts.count == 4, parts[0] == "Works", parts[2] == "Images",
                   let owner = UUID(uuidString: String(parts[1])), ArchivedWorkImage(owner: owner, filename: String(parts[3])).valid {
                    proposed.sourceImagePath = relative
                }
            }
        }
        if let old = DetachedPickArchive.read(previous) {
            var comparable = old; comparable.coverAsset = nil
            if comparable == proposed, (entry.cover == nil && old.coverAsset == nil || proposed.sourceImagePath != nil && old.coverAsset != nil),
               old.coverAsset.map({ (try? ArchiveAssets.portrait($0).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }) ?? true {
                return Prepared(data: previous!, created: nil)
            }
        }
        var created: String?
        do {
            // 这里只保留已采用的来源角色图／封面；自定义头像与构图仍归人物整理字段。
            if let source = entry.cover { created = try ArchiveAssets.storePortrait(source: source) }
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            proposed.coverAsset = created
            let data = try encoder.encode(proposed)
            guard DetachedPickArchive.read(data) != nil else { throw PickProfileError.unavailable }
            try Task.checkCancellation()
            return Prepared(data: data, created: created)
        } catch {
            if let created, let url = try? ArchiveAssets.portrait(created) { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
    static func sourceEntry(id: String, manualName: String?, anchor: String?, sources: [PickSource]) -> PickEntry? {
        let candidates = PickCatalog.build(sources)
        if !id.hasPrefix("manual:") {
            let exact = candidates.filter { $0.id == id || $0.legacyIDs.contains(id) }
            let base: PickEntry
            if exact.count == 1 { base = exact[0] }
            else {
                guard exact.isEmpty, let anchor else { return nil }
                let matching = candidates.filter { PickCatalog.normalized($0.name) == anchor }
                guard matching.count == 1 else { return nil }
                base = matching[0]
            }
            var resolved = base
            let originalName = anchor ?? base.usingSource(nil).name
            let related = PickCatalog.orderedSources(sources)
            resolved.sources = related.map { source in
                if let detail = base.sources.first(where: { $0.id == source.id }) { return detail }
                let match = PickCatalog.build([source]).first { PickCatalog.matchesSourceName($0, anchor: originalName, overview: source.overview) }
                return PickCharacterSource(id: source.id, name: match?.name ?? base.name,
                    actor: match?.actor ?? WorkCV.roleActor("", overview: source.overview, customCV: source.customCV, singleRole: true, customCVAliases: source.customCVAliases),
                    cover: match != nil ? match?.cover : PickCatalog.portrait(for: originalName, overview: source.overview),
                    fields: match?.fields ?? base.fields, introduction: match?.introduction ?? base.introduction)
            }
            resolved.workIDs = related.map(\.id)
            return resolved
        }
        guard let name = manualName, !name.isEmpty else { return nil }
        let related = PickCatalog.orderedSources(sources)
        let details = related.map { source -> PickCharacterSource in
            let match = PickCatalog.build([source]).first {
                PickCatalog.matchesSourceName($0, anchor: anchor ?? name, overview: source.overview)
            }
            let assignment = WorkRoleCV.read(source.customRoleCVs)[id]
            return PickCharacterSource(id: source.id, name: match?.name ?? name,
                actor: assignment.map { WorkRoleCV.actor($0, overview: source.overview, customCV: source.customCV, aliases: source.customCVAliases) }
                    ?? match?.actor ?? WorkCV.roleActor("", overview: source.overview, customCV: source.customCV, singleRole: true, customCVAliases: source.customCVAliases),
                cover: match != nil ? match?.cover : source.overview.cover, fields: match?.fields ?? [], introduction: match?.introduction ?? "")
        }
        return PickEntry(id: id, name: name, actor: "", circle: "", cover: nil,
            workIDs: related.map(\.id), sources: details)
    }
}

/// 兼容已有且有来源锚点的人物，逐批在独立context处理；不为一个人物读取全库。
@ModelActor actor DetachedPickArchiveMigration {
    struct Report: Sendable { var converted = 0; var retained = 0; var unavailable = 0 }
    func run() throws -> Report {
        modelContext.autosaveEnabled = false
        var report = Report(), offset = 0
        while true {
            try Task.checkCancellation()
            var request = FetchDescriptor<PickProfile>(sortBy: [SortDescriptor(\PickProfile.catalogID)])
            request.fetchLimit = 64; request.fetchOffset = offset
            let profiles = try modelContext.fetch(request)
            guard !profiles.isEmpty else { return report }
            for profile in profiles {
                try Task.checkCancellation()
                guard !profile.permanentlyDeleted else { continue }
                if let previous = profile.archivedEntryData {
                    if DetachedPickArchive.read(previous) != nil { report.retained += 1 }
                    else { report.unavailable += 1 }
                    continue
                }
                let excluded = Set((profile.excludedWorkIDs.flatMap { try? JSONDecoder().decode([UUID].self, from: $0) }) ?? [])
                var ids = Set(profile.linkedWorks.filter { !$0.isDeleted }.map(\.id)).union(excluded)
                if let selected = profile.sourceWorkID { ids.insert(selected) }
                let lookup = Array(ids)
                let works = try modelContext.fetch(FetchDescriptor<Work>(predicate: #Predicate { lookup.contains($0.id) }))
                guard works.contains(where: { !$0.isDeleted && $0.trashedAt == nil }) else {
                    if works.isEmpty { report.unavailable += 1 }
                    continue
                }
                let sources = works.compactMap { work -> PickSource? in
                    guard let summary = WorkSummaryArchive.read(work.overviewArchive) else { return nil }
                    return PickSource(id: work.id, overview: summary.overview, importedAt: work.importedAt,
                        customCV: work.customCV, customCVAliases: work.customCVAliases,
                        customRoleCVs: work.customRoleCVs)
                }
                guard var entry = DetachedPickArchiveStore.sourceEntry(id: profile.catalogID, manualName: profile.customName, anchor: profile.automaticIdentityName, sources: sources) else { report.unavailable += 1; continue }
                entry = entry.usingSource(profile.sourceWorkID)
                let prepared: DetachedPickArchiveStore.Prepared
                do { prepared = try DetachedPickArchiveStore.prepare(entry: entry) }
                catch let error as CocoaError where [CocoaError.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadInvalidFileName, .fileReadUnknown].contains(error.code) {
                    report.unavailable += 1; continue
                }
                catch PickProfileError.unavailable { report.unavailable += 1; continue }
                do {
                    profile.archivedEntryData = prepared.data
                    try modelContext.save(); report.converted += 1
                } catch {
                    profile.archivedEntryData = nil
                    prepared.discard(); throw error
                }
            }
            offset += profiles.count
        }
    }

}
