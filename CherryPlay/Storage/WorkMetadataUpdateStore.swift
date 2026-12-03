import Foundation
import SwiftData

/// 更新只写已确认的文字快照和作品 CV 对应，补充源音轨内容要素，不更改媒体、音轨身份或用户整理字段。
@MainActor enum WorkMetadataUpdateStore {
    static func save(_ review: WorkMetadataReview, for work: Work, roles: [String: String], cvAliases: [String: String],
                     expectedArchive: Data?, expectedCV: String?, expectedAliases: Data?, expectedRoleCVs: Data? = nil, in context: ModelContext) throws {
        guard !work.isDeleted, work.id == review.workID, work.overviewArchive == expectedArchive,
              work.customCV == expectedCV, work.customCVAliases == expectedAliases,
              work.customRoleCVs == expectedRoleCVs else { throw WorkMetadataUpdateError.stale }
        let current = try WorkPresentation.overview(relativePath: work.mediaDirectory, archivedData: work.overviewArchive)
        guard try WorkMetadataArchive(current).encoded() == WorkMetadataArchive(review.current).encoded() else { throw WorkMetadataUpdateError.stale }
        let oldCode = review.current.fields["车牌"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let newCode = review.proposed.fields["车牌"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !oldCode.isEmpty, oldCode.caseInsensitiveCompare(newCode) == .orderedSame else { throw WorkMetadataUpdateError.workCode }
        guard Set(review.current.fields.keys).isSubset(of: Set(review.proposed.fields.keys)),
              review.current.synopsis.isEmpty || !review.proposed.synopsis.isEmpty,
              review.current.characters.isEmpty || !review.proposed.characters.isEmpty else { throw WorkMetadataUpdateError.incomplete }
        let oldIDs = Set(review.oldRoles.map(\.id)), newIDs = Set(review.newRoles.map(\.id))
        guard Set(roles.keys) == newIDs, roles.count == oldIDs.count, Set(roles.values) == oldIDs else { throw WorkMetadataUpdateError.correspondence }
        // 同名不同人和交换姓名需要更细的来源管理，此阶段不猜手动名片的对应。
        guard Set(review.oldRoles.map { PickCatalog.normalized($0.name) }).count == oldIDs.count,
              Set(review.newRoles.map { PickCatalog.normalized($0.name) }).count == newIDs.count else { throw WorkMetadataUpdateError.ambiguous }
        var proposed = review.proposed
        proposed.roleAliases = [:]
        let rawRoles = PickCatalog.build([PickSource(id: work.id, overview: proposed, customCV: work.customCV, customCVAliases: work.customCVAliases, customRoleCVs: work.customRoleCVs)])
        guard rawRoles.count == review.newRoles.count else { throw WorkMetadataUpdateError.correspondence }
        for (raw, new) in zip(rawRoles, review.newRoles) {
            guard raw.name == new.name, let oldID = roles[new.id], let old = review.oldRoles.first(where: { $0.id == oldID }) else { throw WorkMetadataUpdateError.correspondence }
            let oldName = PickCatalog.normalized(old.name), newName = PickCatalog.normalized(new.name)
            guard !review.oldRoles.contains(where: { $0.id != oldID && PickCatalog.normalized($0.name) == newName }) else { throw WorkMetadataUpdateError.ambiguous }
            proposed.roleAliases[raw.id] = oldID
            for key in proposed.sourceNameAliases.keys where proposed.sourceNameAliases[key] == oldName {
                proposed.sourceNameAliases[key] = newName
            }
            proposed.sourceNameAliases[oldName] = newName
        }
        var newAliases = WorkCV.aliases(work.customCVAliases)
        if work.customCV != nil {
            let effective = Set(WorkCV.names(overview: proposed, customCV: work.customCV))
            guard review.newSourceCVs.allSatisfy({ original in
                guard let target = cvAliases[original] else { return false }
                return target.isEmpty || effective.contains(target)
            }) else { throw WorkMetadataUpdateError.cv }
            newAliases.merge(cvAliases) { _, new in new }
        }
        var archive = WorkMetadataArchive(proposed)
        archive.mediaAudioDurations = current.mediaAudioDurations
        archive.lastAudioPaths = WorkMetadataArchive.read(expectedArchive)?.lastAudioPaths
        archive.appreciation = current.appreciation ?? proposed.appreciation
        archive.coverImage = current.coverImage
        archive.roleImages = current.roleImages.isEmpty ? nil : current.roleImages
        archive.documentImages = current.documentImages.isEmpty ? nil : current.documentImages
        archive.legacyImageDirectory = current.legacyImageDirectory
        archive.coverFollowingRoleIDs = current.coverFollowingRoleIDs.isEmpty ? nil : current.coverFollowingRoleIDs.sorted()
        archive.coverSelectionFrozen = current.coverSelectionFrozen ? true : nil
        archive.audioFilePaths = current.audioFilePaths.isEmpty ? nil : current.audioFilePaths
        archive.subtitleOriginalPaths = current.subtitleOriginalPaths.isEmpty ? nil : current.subtitleOriginalPaths
        archive.imagePaths = current.imagePaths
        archive.defaultCoverPath = current.defaultCoverPath
        archive.userFields = current.userFields
        archive.characterIntroductionOrigins = current.characterIntroductionOrigins.isEmpty ? nil : current.characterIntroductionOrigins
        archive.dlsiteDescription = current.dlsiteDescription
        archive.isUserUpdate = true
        let data = try archive.encoded()
        let aliasesData = work.customCV == nil ? work.customCVAliases : try JSONEncoder().encode(newAliases)
        // 新原名取代旧原名时保留用户已明确的出演 CV，不能凭角色位置重新配对。
        var roleAssignments = WorkRoleCV.read(work.customRoleCVs)
        if let data = work.customRoleCVs, !WorkRoleCV.valid(data) { throw WorkMetadataUpdateError.cv }
        let originals = Set(WorkCV.names(overview: proposed, customCV: nil))
        for (id, assignment) in roleAssignments {
            if case .original(let name) = assignment, !originals.contains(name) {
                let actor = WorkRoleCV.actor(assignment, overview: review.current, customCV: work.customCV, aliases: work.customCVAliases)
                if !actor.isEmpty, WorkCV.names(overview: proposed, customCV: work.customCV).contains(actor) {
                    roleAssignments[id] = .added(actor)
                }
            }
        }
        let rolesData = roleAssignments == WorkRoleCV.read(work.customRoleCVs) ? work.customRoleCVs : try JSONEncoder().encode(roleAssignments)
        let previous = (work.overviewArchive, work.officialTitle, work.customCVAliases, work.customRoleCVs)
        work.overviewArchive = data
        work.customCVAliases = aliasesData
        work.customRoleCVs = rolesData
        if let title = proposed.fields["标题"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { work.officialTitle = title }
        do { try context.save() }
        catch {
            (work.overviewArchive, work.officialTitle, work.customCVAliases, work.customRoleCVs) = previous
            throw error
        }
    }
}

nonisolated enum WorkMetadataUpdateError: LocalizedError {
    case stale, workCode, incomplete, correspondence, ambiguous, cv
    var errorDescription: String? {
        switch self {
        case .stale: "当前资料或 CV 整理已变化，请重新选择文件并核对。"
        case .workCode: "本阶段要求新旧资料填写相同车牌，请检查作品信息文件。"
        case .incomplete: "新版缺少原有字段或章节，请补齐后再更新。本阶段不清空遗漏的资料。"
        case .correspondence: "请为每个新版角色选择一个不同的原角色。本阶段支持一一对应的更新；新增、删除或合并角色需另行处理。"
        case .ambiguous: "角色同名或姓名交换存在歧义，本阶段无法安全更新。请保留原姓名，稍后在角色管理阶段处理。"
        case .cv: "请在作品侧为新版原始 CV 确认统一写法，或明确选择移除对应。"
        }
    }
}
