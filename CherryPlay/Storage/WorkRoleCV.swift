import Foundation
import SwiftData

nonisolated enum WorkRoleCV {
    enum Assignment: Codable, Hashable, Sendable {
        case original(String), added(String), unknown
    }
    struct Option: Identifiable, Sendable {
        let assignment: Assignment
        let title: String
        var id: Assignment { assignment }
    }
    static func read(_ data: Data?) -> [String: Assignment] {
        guard let data else { return [:] }
        return (try? JSONDecoder().decode([String: Assignment].self, from: data)) ?? [:]
    }
    static func valid(_ data: Data) -> Bool {
        (try? JSONDecoder().decode([String: Assignment].self, from: data)) != nil
    }
    static func actor(_ assignment: Assignment, overview: WorkOverview, customCV: String?, aliases: Data?) -> String {
        let names = WorkCV.names(overview: overview, customCV: customCV, customCVAliases: aliases)
        let value: String
        switch assignment {
        case .original(let original):
            guard WorkCV.names(overview: overview, customCV: nil).contains(original) else { return "" }
            value = WorkCV.aliasTarget(original, in: WorkCV.aliases(aliases)) ?? original
        case .added(let added):
            // 当前名单先按明确改名关系清理；真正仍存在的补充 CV 保留原选择。
            value = names.contains(added) ? added : (WorkCV.aliasTarget(added, in: WorkCV.aliases(aliases)) ?? added)
        case .unknown: return ""
        }
        return names.contains(value) ? value : ""
    }
    static func options(overview: WorkOverview, customCV: String?, aliases: Data?) -> [Option] {
        let originals = WorkCV.names(overview: overview, customCV: nil)
        let options = originals.compactMap { original -> Option? in
            let assignment = Assignment.original(original)
            let effective = actor(assignment, overview: overview, customCV: customCV, aliases: aliases)
            guard !effective.isEmpty else { return nil }
            return Option(assignment: assignment, title: effective == original ? effective : "\(effective)（原名：\(original)）")
        }
        let represented = Set(options.map { actor($0.assignment, overview: overview, customCV: customCV, aliases: aliases) })
        return options + WorkCV.names(overview: overview, customCV: customCV, customCVAliases: aliases).filter { !represented.contains($0) }
            .map { Option(assignment: .added($0), title: $0) }
    }
}

enum WorkRoleCVError: LocalizedError {
    case stale, invalid
    var errorDescription: String? {
        switch self {
        case .stale: "作品或 CV 已变化，请重新打开角色 CV 对应。"
        case .invalid: "存在已失效的角色或 CV 对应，请重新选择，或恢复原资料对应。"
        }
    }
}

enum WorkRoleCVStore {
    static func manualRoles(for work: Work, overview: WorkOverview, profiles: [PickProfile]) -> [PickEntry] {
        let raw = PickCatalog.build([PickSource(id: work.id, overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases)])
        return profiles.filter { profile in
            guard profile.isManual, !profile.isDeleted, profile.trashedAt == nil, !profile.permanentlyDeleted,
                  profile.linkedWorks.contains(where: { $0.id == work.id }),
                  !PickProfileStore.excludedIDs(profile).contains(work.id) else { return false }
            if let targetID = profile.mergedIntoCatalogID {
                guard let target = profiles.first(where: { $0.catalogID == targetID }),
                      !target.isDeleted, target.trashedAt == nil, !target.permanentlyDeleted,
                      target.mergedIntoCatalogID == nil, !PickProfileStore.excludedIDs(target).contains(work.id) else { return false }
            }
            // 归并来源在本作品的对应优先，不额外编辑目标为这个作品生成的回退对应。
            return !profiles.contains { $0.mergedIntoCatalogID == profile.catalogID && $0.linkedWorks.contains(where: { $0.id == work.id }) }
        }.map { profile in
            let name = profile.customName ?? "未命名人物"
            let match = raw.first { PickCatalog.matchesSourceName($0, anchor: profile.automaticIdentityName ?? name, overview: overview) }
            return PickEntry(id: profile.catalogID, name: name, actor: match?.actor ?? WorkCV.roleActor("", overview: overview, customCV: work.customCV, singleRole: true, customCVAliases: work.customCVAliases),
                circle: "", cover: nil, workIDs: [work.id], sources: [])
        }.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func save(_ assignments: [String: WorkRoleCV.Assignment], for work: Work, overview: WorkOverview,
                     expectedArchive: Data?, expectedCV: String?, expectedAliases: Data?, expectedRoles: Data?,
                     resetInvalid: Bool = false, legacyChoices: [WorkLegacyCV.Choice] = [],
                     expectedManualIDs: Set<String>? = nil, in context: ModelContext) throws {
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive,
              work.customCV == expectedCV, work.customCVAliases == expectedAliases,
              work.customRoleCVs == expectedRoles else { throw WorkRoleCVError.stale }
        if let data = expectedRoles, !WorkRoleCV.valid(data), !(resetInvalid && assignments.isEmpty) { throw WorkRoleCVError.invalid }
        let roles = PickCatalog.build([PickSource(id: work.id, overview: overview)])
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        let manualIDs = Set(manualRoles(for: work, overview: overview, profiles: profiles).map(\.id))
        if let expectedManualIDs, expectedManualIDs != manualIDs { throw WorkRoleCVError.stale }
        let ids = Set(roles.map(\.id)).union(manualIDs)
        let previousAssignments = WorkRoleCV.read(expectedRoles)
        let records = legacyChoices.isEmpty ? [] : WorkLegacyCV.records(for: work, overview: overview,
            profiles: profiles)
        let options = WorkRoleCV.options(overview: overview, customCV: expectedCV, aliases: expectedAliases)
        guard Set(legacyChoices.map(\.roleID)).count == legacyChoices.count else { throw WorkRoleCVError.invalid }
        for choice in legacyChoices {
            guard records.contains(choice.record) else { throw WorkRoleCVError.stale }
            guard ids.contains(choice.roleID), choice.record.names.contains(choice.oldName),
                  assignments[choice.roleID] == choice.assignment,
                  choice.addName ? choice.assignment == .added(choice.oldName) : options.contains(where: { $0.assignment == choice.assignment })
            else { throw WorkRoleCVError.invalid }
        }
        let proposedCV = WorkLegacyCV.proposedCV(legacyChoices, overview: overview, customCV: expectedCV, customCVAliases: expectedAliases)
        guard assignments.allSatisfy({ id, assignment in
            // 已移除的手动关系保留原对应，重新关联可恢复；禁止改写不可用角色。
            if id.hasPrefix("manual:"), !manualIDs.contains(id) { return previousAssignments[id] == assignment }
            return ids.contains(id) && (assignment == .unknown ||
                !WorkRoleCV.actor(assignment, overview: overview, customCV: proposedCV, aliases: work.customCVAliases).isEmpty)
        }) else { throw WorkRoleCVError.invalid }
        let previous = (work.customRoleCVs, work.customCV)
        work.customRoleCVs = assignments.isEmpty ? nil : try JSONEncoder().encode(assignments)
        work.customCV = proposedCV
        do { try context.save() }
        catch { (work.customRoleCVs, work.customCV) = previous; throw error }
    }
}

/// 旧名片 CV 仅作为核对来源；不清除旧记录，不按昵称或名单位置猜对应。
enum WorkLegacyCV {
    struct Record: Identifiable, Equatable {
        let id: String
        let name: String
        let actor: String
        let mergedInto: String?
        var names: [String] { WorkCV.split(actor) }
    }
    struct Choice {
        let record: Record
        let oldName: String
        let roleID: String
        let assignment: WorkRoleCV.Assignment
        let addName: Bool
    }
    static func records(for work: Work, overview: WorkOverview, profiles: [PickProfile]) -> [Record] {
        guard !work.isDeleted, work.trashedAt == nil else { return [] }
        let roles = PickCatalog.build([PickSource(id: work.id, overview: overview)])
        return profiles.compactMap { profile in
            guard !profile.isDeleted, profile.trashedAt == nil, !profile.permanentlyDeleted,
                  !PickProfileStore.excludedIDs(profile).contains(work.id),
                  let actor = profile.customActor, !WorkCV.split(actor).isEmpty else { return nil }
            let role = roles.first { $0.id == profile.catalogID || $0.legacyIDs.contains(profile.catalogID) }
            guard role != nil || profile.linkedWorks.contains(where: { $0.id == work.id }) else { return nil }
            if let targetID = profile.mergedIntoCatalogID {
                guard let target = profiles.first(where: { $0.catalogID == targetID }),
                      !target.isDeleted, target.trashedAt == nil, !target.permanentlyDeleted,
                      target.mergedIntoCatalogID == nil, !PickProfileStore.excludedIDs(target).contains(work.id) else { return nil }
            }
            return Record(id: profile.catalogID, name: profile.customName ?? role?.name ?? "未命名人物",
                          actor: actor, mergedInto: profile.mergedIntoCatalogID)
        }.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func proposedCV(_ choices: [Choice], overview: WorkOverview, customCV: String?, customCVAliases: Data? = nil) -> String? {
        let added = choices.filter(\.addName).map(\.oldName)
        guard !added.isEmpty else { return customCV }
        let names = WorkCV.names(overview: overview, customCV: customCV, customCVAliases: customCVAliases)
        return WorkCV.split((names + added).joined(separator: "、")).joined(separator: "、")
    }
}
