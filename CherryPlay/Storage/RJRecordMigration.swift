import Foundation
import SwiftData

/// 迁回已有新库的收听记录及人物标签。所有匹配先用纯值预览，确认后一次保存。
@MainActor enum RJRecordMigration {
    nonisolated struct WorkChange: Sendable {
        let target: UUID
        let history: WorkListeningHistory
        let rj: String
    }
    nonisolated struct PersonChange: Sendable {
        let id: String
        let name: String
        var works: Set<UUID>
        var tags: [PickTag]
    }
    nonisolated struct Plan: Sendable {
        let workCount: Int
        let records: [WorkChange]
        let people: [PersonChange]
        let issues: [String]
    }

    nonisolated private static func code(_ work: BackupWork) -> String? {
        code(work.overviewArchive)
    }
    nonisolated private static func code(_ archive: Data?) -> String? {
        guard let fields = WorkSalesIdentity.archivedFields(archive) else { return nil }
        return WorkSalesIdentity.resolve(fields: ["车牌": fields["车牌"] ?? ""], platform: nil)?.code
    }
    /// 新建档的同 RJ／BJ 编号的作品不能通过整档更新接回旧音轨；应走只迁回记录。
    nonisolated static func hasReimportedWorks(old: BackupManifest, current: BackupManifest) -> Bool {
        let incoming = Dictionary(grouping: old.works.filter { $0.trashedAt == nil }.compactMap { work in
            code(work).map { ($0, work) }
        }, by: { $0.0 })
        return current.works.contains { work in
            guard work.trashedAt == nil, let rj = code(work), let matches = incoming[rj] else { return false }
            return matches.contains { _, previous in
                if previous.id != work.id { return true }
                let oldTracks = previous.tracks.filter { $0.openListFile == nil }
                let newTracks = work.tracks.filter { $0.openListFile == nil }
                guard !oldTracks.isEmpty, !newTracks.isEmpty else { return false }
                return Set(oldTracks.map { $0.id.uuidString + ":" + $0.relativePath })
                    != Set(newTracks.map { $0.id.uuidString + ":" + $0.relativePath })
            }
        }
    }
    nonisolated private static func roles(_ work: BackupWork) -> [PickEntry] {
        guard let archive = WorkMetadataArchive.read(work.overviewArchive) else { return [] }
        let overview = archive.applying(to: WorkOverview())
        return PickCatalog.build([PickSource(id: work.id, overview: overview, customCV: work.customCV,
            customCVAliases: work.customCVAliases, customRoleCVs: work.customRoleCVs)])
    }

    nonisolated static func prepare(old: BackupManifest, current: BackupManifest) -> Plan {
        var issues: [String] = []
        let oldWorks = old.works.filter { $0.trashedAt == nil }
        let newWorks = current.works.filter { $0.trashedAt == nil }
        let groupedOld = Dictionary(grouping: oldWorks.compactMap { work in code(work).map { ($0, work) } }, by: { $0.0 })
        let groupedNew = Dictionary(grouping: newWorks.compactMap { work in code(work).map { ($0, work) } }, by: { $0.0 })
        var pairs: [(BackupWork, BackupWork)] = []
        for work in oldWorks where code(work) == nil { issues.append("旧作品缺少有效 RJ／BJ 编号：" + (work.customTitle.isEmpty ? work.officialTitle : work.customTitle)) }
        for rj in groupedOld.keys.sorted() {
            let source = groupedOld[rj]!, targets = groupedNew[rj] ?? []
            guard source.count == 1, targets.count == 1 else {
                issues.append(rj + " · 旧库 \(source.count) 部，新库 \(targets.count) 部，暂不匹配")
                continue
            }
            pairs.append((source[0].1, targets[0].1))
        }
        var records: [WorkChange] = []
        var people: [String: PersonChange] = [:]
        let oldDefinitions = Dictionary(uniqueKeysWithValues: PickTags.read(old.tagLibrary).map { ($0.id, $0) })
        for (source, target) in pairs {
            let rj = code(source)!
            records.append(WorkChange(target: target.id, history: WorkListeningRecord.history(source), rj: rj))
            let originalRoles = roles(source), targetRoles = roles(target)
            for profile in old.pickProfiles ?? [] where profile.trashedAt == nil && profile.permanentlyDeleted != true
                && profile.mergedIntoCatalogID == nil && !PickTags.read(profile.customTags).isEmpty {
                let excluded = profile.excludedWorkIDs.flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
                if excluded.contains(source.id) { continue }
                let original = originalRoles.filter { $0.id == profile.catalogID || $0.legacyIDs.contains(profile.catalogID) }
                let isLinked = profile.linkedWorkIDs.contains(source.id) || profile.sourceWorkID == source.id
                guard isLinked || !original.isEmpty else { continue }
                let name = original.first?.name ?? profile.automaticIdentityName
                    ?? DetachedPickArchive.read(profile.archivedEntryData)?.name ?? profile.customName ?? ""
                let names = targetRoles.filter { PickCatalog.normalized($0.name) == PickCatalog.normalized(name) }
                let candidates = names.filter { candidate in
                    guard let oldActor = original.first?.actor, !oldActor.isEmpty, !candidate.actor.isEmpty else { return true }
                    return PickCatalog.normalized(oldActor) == PickCatalog.normalized(candidate.actor)
                }
                guard candidates.count == 1, let role = candidates.first else {
                    issues.append(rj + " · 人物标签待核对：" + (profile.customName ?? name))
                    continue
                }
                if let existing = (current.pickProfiles ?? []).first(where: { $0.catalogID == role.id }),
                   existing.trashedAt != nil || existing.permanentlyDeleted == true || existing.mergedIntoCatalogID != nil {
                    issues.append(rj + " · 新库人物已有删除或归并整理：" + role.name)
                    continue
                }
                let tags = PickTags.read(profile.customTags).map { PickTagLibraryStore.resolved($0, definitions: oldDefinitions) }
                var change = people[role.id] ?? PersonChange(id: role.id, name: role.name, works: [], tags: [])
                change.works.insert(target.id)
                change.tags = PickTags.unique(change.tags + tags)
                people[role.id] = change
            }
        }
        return Plan(workCount: pairs.count, records: records,
                    people: people.values.sorted { $0.id < $1.id }, issues: issues)
    }

    static func apply(_ plan: Plan, context: ModelContext) throws {
        guard !LibraryResetStore.isPending else { throw BackupError.conflict }
        try context.save()
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        let works = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Work>()).map { ($0.id, $0) })
        var profiles = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<PickProfile>()).map { ($0.catalogID, $0) })
        let groups = Dictionary(grouping: works.values.filter { !$0.isDeleted && $0.trashedAt == nil }.compactMap { work in
            code(work.overviewArchive).map { ($0, work.id) }
        }, by: { $0.0 })
        for change in plan.records {
            guard let work = works[change.target], !work.isDeleted, work.trashedAt == nil,
                  code(work.overviewArchive) == change.rj, groups[change.rj]?.count == 1, change.history.valid else { throw BackupError.conflict }
        }
        var roleIDs: [UUID: Set<String>] = [:]
        for change in plan.people {
            if let profile = profiles[change.id] {
                guard profile.trashedAt == nil, !profile.permanentlyDeleted, profile.mergedIntoCatalogID == nil else { throw BackupError.conflict }
                let excluded = profile.excludedWorkIDs.flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
                guard change.works.isDisjoint(with: excluded) else { throw BackupError.conflict }
            }
            for id in change.works {
                guard let work = works[id], !work.isDeleted, work.trashedAt == nil else { throw BackupError.conflict }
                if roleIDs[id] == nil {
                    let info = WorkMetadataArchive.read(work.overviewArchive)?.applying(to: WorkOverview()) ?? WorkOverview()
                    roleIDs[id] = Set(PickCatalog.build([PickSource(id: id, overview: info, customCV: work.customCV,
                        customCVAliases: work.customCVAliases, customRoleCVs: work.customRoleCVs)]).map(\.id))
                }
                guard roleIDs[id]?.contains(change.id) == true else { throw BackupError.conflict }
            }
        }
        do {
            for change in plan.records {
                guard let work = works[change.target], !work.isDeleted, work.trashedAt == nil, change.history.valid else { throw BackupError.conflict }
                let data = try WorkListeningStore.recovering(change.history, for: work)
                if work.restoredListening != data { work.restoredListening = data }
            }
            for change in plan.people {
                let profile = profiles[change.id] ?? PickProfile(catalogID: change.id)
                if profiles[change.id] == nil {
                    context.insert(profile); profiles[change.id] = profile
                    profile.automaticIdentityName = change.name
                }
                var linked = Set(profile.linkedWorks.map(\.id))
                for id in change.works where linked.insert(id).inserted {
                    guard let work = works[id], work.trashedAt == nil else { throw BackupError.conflict }
                    profile.linkedWorks.append(work)
                }
                profile.customTags = try JSONEncoder().encode(PickTags.unique(PickTags.read(profile.customTags) + change.tags))
            }
            let incoming = PickTags.unique(plan.people.flatMap(\.tags))
            if !incoming.isEmpty {
                let existing = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
                let record = existing ?? PickTagLibraryRecord()
                if existing == nil { context.insert(record) }
                record.definitions = try JSONEncoder().encode(PickTags.unique(PickTags.read(record.definitions) + incoming))
                record.deletedTagIDs = try JSONEncoder().encode(PickTagLibraryStore.deletedIDs(record.deletedTagIDs).subtracting(incoming.map(\.id)).sorted())
            }
            try context.save()
            // 只保存作品历史与标签；不发送整库媒体恢复事件，不刷新或重建音轨来源。
        } catch { context.rollback(); throw error }
    }
}
