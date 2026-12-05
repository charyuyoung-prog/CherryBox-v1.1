import Foundation
import SwiftData

enum PickProfileError: LocalizedError {
    case emptyName, unavailable, invalidField, invalidPortrait, emptyTag, deletedTag
    var errorDescription: String? {
        switch self {
        case .emptyName: "请填写人物姓名或昵称。"
        case .unavailable: "关联作品或资料来源已变化，请重新打开人物名片。"
        case .invalidField: "请为每项人物资料填写名称。"
        case .invalidPortrait: "请选择可用的默认照片。"
        case .emptyTag: "请填写标签名称，或删除空白标签。"
        case .deletedTag: "所选标签已被删除或改名，请重新选择；如需同名标签，请点击新建。"
        }
    }
}

/// 人物整理与来源摘录的保存入口；资源准备集中处理，不修改故事原文件。
enum PickProfileStore {
    /// 只应用成员草稿相对初始选择的差异，一次保存增减，保留其他标签和并行改动。
    static func setTagMembership(_ tag: PickTag, initialIDs: Set<String>, selectedIDs: Set<String>,
                                 entries: [PickEntry], in context: ModelContext) throws {
        guard !tag.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PickProfileError.emptyTag }
        let library = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        if let data = library?.deletedTagIDs, !PickTagLibraryStore.validDeletedIDs(data) { throw PickProfileError.unavailable }
        guard !PickTagLibraryStore.deletedIDs(library?.deletedTagIDs).contains(tag.id) else { throw PickProfileError.unavailable }
        let changedIDs = initialIDs.symmetricDifference(selectedIDs)
        guard changedIDs.isSubset(of: Set(entries.map(\.id))) else { throw PickProfileError.unavailable }
        var changes: [(profile: PickProfile, previous: Data?, inserted: Bool)] = []
        var seen = Set<String>()
        do {
            for entry in entries where changedIDs.contains(entry.id) && seen.insert(entry.id).inserted {
                let adding = selectedIDs.contains(entry.id)
                let key = entry.id
                let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
                guard existing != nil || !key.hasPrefix("manual:"),
                      existing?.trashedAt == nil, existing?.permanentlyDeleted != true,
                      existing?.mergedIntoCatalogID == nil else { throw PickProfileError.unavailable }
                // 无效旧数据不能当作空标签覆盖。
                if let data = existing?.customTags, !PickTags.valid(data) { throw PickProfileError.unavailable }
                var tags = PickTags.read(existing?.customTags)
                let contains = tags.contains { $0.id == tag.id }
                guard adding != contains else { continue }
                if adding { tags.append(tag) } else { tags.removeAll { $0.id == tag.id } }
                let data = tags.isEmpty ? nil : try JSONEncoder().encode(PickTags.unique(tags))
                let profile = existing ?? PickProfile(catalogID: key)
                changes.append((profile, profile.customTags, existing == nil))
                if existing == nil { context.insert(profile) }
                profile.customTags = data
            }
            if !changes.isEmpty { try context.save() }
        } catch {
            for change in changes {
                if change.inserted { context.delete(change.profile) }
                else { change.profile.customTags = change.previous }
            }
            throw error
        }
    }

    /// 写入收藏及来源锚点；沿用人物 catalogID，不影响作品收藏或用户整理资料。
    static func setFavorite(_ favorite: Bool, for entries: [PickEntry], in context: ModelContext) throws {
        var changes: [(profile: PickProfile, previous: Bool, name: String?, works: [Work], inserted: Bool)] = []
        do {
            for entry in entries {
                let key = entry.id
                let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
                guard existing != nil || !key.hasPrefix("manual:") else { throw PickProfileError.unavailable }
                if existing == nil && !favorite { continue }
                let profile = existing ?? PickProfile(catalogID: key)
                changes.append((profile, profile.isFavorite, profile.automaticIdentityName, profile.linkedWorks, existing == nil))
                if existing == nil { context.insert(profile) }
                profile.isFavorite = favorite
                if !profile.isManual {
                    if profile.automaticIdentityName == nil { profile.automaticIdentityName = PickCatalog.normalized(entry.usingSource(nil).name) }
                    let ids = Set(entry.workIDs)
                    let related = try context.fetch(FetchDescriptor<Work>()).filter { ids.contains($0.id) }
                    // 收藏操作不移除已隐藏的关联或原资料来源。
                    let existingIDs = Set(profile.linkedWorks.map(\.id))
                    profile.linkedWorks += related.filter { !existingIDs.contains($0.id) }
                }
            }
            try context.save()
        } catch {
            for change in changes {
                if change.inserted { context.delete(change.profile) }
                else {
                    change.profile.isFavorite = change.previous
                    change.profile.automaticIdentityName = change.name
                    change.profile.linkedWorks = change.works
                }
            }
            throw error
        }
    }

    static func savePhoto(_ photo: PickPhoto?, silhouette: String?, builtinAdjustment: ArtworkAdjustment? = nil, for entry: PickEntry, in context: ModelContext) throws {
        guard silhouette.map({ PickSilhouette(rawValue: $0) != nil }) ?? true,
              photo == nil || silhouette == nil else { throw PickProfileError.invalidPortrait }
        guard builtinAdjustment == nil || (photo == nil && silhouette != nil && builtinAdjustment?.valid == true) else {
            throw PickProfileError.invalidPortrait
        }
        if let photo {
            guard photo.valid, photo.assetFilename != nil, (entry.workIDs.contains(photo.workID) || photo.assetFilename != nil),
                  let url = photo.url(in: context), PickPhoto.thumbnail(url) != nil else { throw PickProfileError.invalidPortrait }
        }
        let key = entry.id
        let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
        guard existing != nil || !key.hasPrefix("manual:") else { throw PickProfileError.unavailable }
        let profile = existing ?? PickProfile(catalogID: key)
        let previous = (profile.customPhoto, profile.silhouette)
        let data: Data?
        if let builtinAdjustment, let silhouette {
            data = try JSONEncoder().encode(PickBuiltinPhoto(builtinPortrait: silhouette, adjustment: builtinAdjustment))
        } else { data = try photo.map { try JSONEncoder().encode($0) } }
        if existing == nil { context.insert(profile) }
        profile.customPhoto = data; profile.silhouette = silhouette
        do { try context.save() }
        catch {
            if existing == nil { context.delete(profile) }
            else { (profile.customPhoto, profile.silhouette) = previous }
            throw error
        }
    }
    static func saveTags(_ tags: [PickTag], newlyCreated: [PickTag] = [], for entry: PickEntry, in context: ModelContext) throws {
        guard tags.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw PickProfileError.emptyTag
        }
        let library = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        if let data = library?.deletedTagIDs, !PickTagLibraryStore.validDeletedIDs(data) { throw PickProfileError.unavailable }
        let clean = PickTags.unique(tags)
        let deleted = PickTagLibraryStore.deletedIDs(library?.deletedTagIDs)
        // 仅本页明确新建且仍被选中的同名标签可重建；过期选择不能自动复活标签。
        let createdIDs = Set(PickTags.unique(newlyCreated).map(\.id))
        let selectedDeleted = Set(clean.map(\.id)).intersection(deleted)
        guard selectedDeleted.isSubset(of: createdIDs) else { throw PickProfileError.deletedTag }
        let remainingDeleted = deleted.subtracting(selectedDeleted)
        let deletedData = remainingDeleted.isEmpty ? nil : try JSONEncoder().encode(remainingDeleted.sorted())
        let data = clean.isEmpty ? nil : try JSONEncoder().encode(clean)
        let key = entry.id
        let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
        guard existing != nil || !key.hasPrefix("manual:") else { throw PickProfileError.unavailable }
        if existing == nil && clean.isEmpty { return }
        let profile = existing ?? PickProfile(catalogID: key)
        let previous = profile.customTags
        let previousDeleted = library?.deletedTagIDs
        if existing == nil { context.insert(profile) }
        profile.customTags = data
        if !selectedDeleted.isEmpty { library?.deletedTagIDs = deletedData }
        do { try context.save() }
        catch {
            if existing == nil { context.delete(profile) }
            else { profile.customTags = previous }
            if !selectedDeleted.isEmpty { library?.deletedTagIDs = previousDeleted }
            throw error
        }
    }

    static func entries(automatic: [PickEntry], sources: [PickSource], profiles: [PickProfile], forManagement: Bool = false) -> [PickEntry] {
        let profilesByID = Dictionary(profiles.map { ($0.catalogID, $0) }, uniquingKeysWith: { first, _ in first })
        let profilesByCatalogID = Dictionary(grouping: profiles, by: \.catalogID)
        let automaticIDs = Set(automatic.map(\.id))
        let automaticByName = Dictionary(grouping: automatic, by: { PickCatalog.normalized($0.name) })
        let profilesByName = Dictionary(grouping: profiles.filter { !$0.isManual }, by: { $0.automaticIdentityName ?? "" })
        let legacyCounts = automatic.reduce(into: [String: Int]()) { counts, entry in
            for id in Set(entry.legacyIDs) { counts[id, default: 0] += 1 }
        }
        let identityMatches = profiles.reduce(into: [String: Int]()) { counts, profile in
            let linked = Set(profile.linkedWorks.map(\.id))
            counts[profile.catalogID] = (automaticByName[profile.automaticIdentityName ?? ""] ?? []).filter {
                !linked.isDisjoint(with: $0.workIDs)
            }.count
        }
        var sourceAssignments: [UUID: [String: WorkRoleCV.Assignment]] = [:]
        // 只在本次整理内复用，不跨保存缓存资料；异常重复来源仍按原规则分别解析。
        let uniqueSources = Set(sources.map(\.id)).count == sources.count
        var sourceCatalogs: [UUID: [PickEntry]] = [:]
        func characters(in source: PickSource) -> [PickEntry] {
            if uniqueSources, let cached = sourceCatalogs[source.id] { return cached }
            let result = PickCatalog.build([source])
            if uniqueSources { sourceCatalogs[source.id] = result }
            return result
        }
        func assignments(in source: PickSource) -> [String: WorkRoleCV.Assignment] {
            if uniqueSources, let cached = sourceAssignments[source.id] { return cached }
            let parsed = WorkRoleCV.read(source.customRoleCVs)
            if uniqueSources { sourceAssignments[source.id] = parsed }
            return parsed
        }
        let manual = profiles.filter(\.isManual).compactMap { profile -> PickEntry? in
            let ids = Set(profile.linkedWorks.map(\.id)).subtracting(forManagement ? [] : excludedIDs(profile))
            let related = PickCatalog.orderedSources(sources.filter { ids.contains($0.id) })
            if related.isEmpty, let archived = DetachedPickArchive.read(profile.archivedEntryData) {
                return archived.entry(id: profile.catalogID)
            }
            let name = profile.customName ?? "未命名人物"
            let sourceName = DetachedPickArchive.read(profile.archivedEntryData)?.name ?? name
            let details = related.map { source -> PickCharacterSource in
                // 只带入明确同名人物的摘录，不把另一角色的介绍附到实录名片上。
                let match = characters(in: source).first { PickCatalog.matchesSourceName($0, anchor: profile.automaticIdentityName ?? sourceName, overview: source.overview) }
                let assignment = assignments(in: source)[profile.catalogID]
                return PickCharacterSource(id: source.id, name: match?.name ?? sourceName,
                    actor: assignment.map { WorkRoleCV.actor($0, overview: source.overview, customCV: source.customCV, aliases: source.customCVAliases) }
                        ?? match?.actor ?? WorkCV.roleActor("", overview: source.overview, customCV: source.customCV, singleRole: true, customCVAliases: source.customCVAliases),
                    cover: match != nil ? match?.cover : source.overview.cover, fields: match?.fields ?? [], introduction: match?.introduction ?? "")
            }
            return PickEntry(id: profile.catalogID, name: name, actor: "", circle: "",
                cover: nil, workIDs: related.map(\.id), sources: details)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var resolved = automatic.map { entry -> PickEntry in
            if let exact = profilesByID[entry.id] { return entry.applying(exact) }
            let legacy = Set(entry.legacyIDs).flatMap { profilesByCatalogID[$0] ?? [] }.filter { profile in
                !profile.isManual
                    && !automaticIDs.contains(profile.catalogID) && legacyCounts[profile.catalogID] == 1
            }
            if legacy.count == 1, let profile = legacy.first {
                var stable = entry
                stable.id = profile.catalogID
                return stable.applying(profile)
            }
            // 只在来源作品与姓名都匹配且双方唯一时复用身份，避免将最爱误移到同名人物。
            let matches = (profilesByName[PickCatalog.normalized(entry.name)] ?? []).filter { profile in
                !profile.isManual && profile.automaticIdentityName == PickCatalog.normalized(entry.name)
                    && profile.linkedWorks.contains { entry.workIDs.contains($0.id) }
            }
            guard matches.count == 1, let profile = matches.first,
                  !automaticIDs.contains(profile.catalogID), identityMatches[profile.catalogID] == 1 else { return entry }
            var stable = entry
            stable.id = profile.catalogID
            return stable.applying(profile)
        }
        // 原来源作品隐藏时，仍可用其文字档案恢复身份，再按可见来源筛关联作品。
        let represented = Set(resolved.map(\.id))
        for profile in profiles where !profile.isManual && !represented.contains(profile.catalogID) {
            guard var entry = archivedEntry(for: profile) else { continue }
            entry.id = profile.catalogID
            resolved.append(entry.applying(profile))
        }
        let automaticEntries = resolved.compactMap { entry -> PickEntry? in
            guard let profile = profilesByID[entry.id] else { return entry }
            var linked = entry
            let excluded = forManagement ? Set<UUID>() : excludedIDs(profile)
            let ids = Set(entry.workIDs).union(profile.linkedWorks.map(\.id)).subtracting(excluded)
            let related = PickCatalog.orderedSources(sources.filter { ids.contains($0.id) })
            if !forManagement, ids.isEmpty, !excluded.isEmpty, let archived = DetachedPickArchive.read(profile.archivedEntryData) {
                return archived.entry(id: profile.catalogID).applying(profile)
            }
            linked.workIDs = related.map(\.id)
            linked.sources = related.map { source in
                if let existing = entry.sources.first(where: { $0.id == source.id }) { return existing }
                let anchor = profile.automaticIdentityName ?? entry.usingSource(nil).name
                let match = characters(in: source).first {
                    PickCatalog.matchesSourceName($0, anchor: anchor, overview: source.overview)
                }
                return PickCharacterSource(
                    id: source.id, name: match?.name ?? entry.usingSource(nil).name,
                    actor: match?.actor ?? WorkCV.roleActor("", overview: source.overview, customCV: source.customCV, singleRole: true, customCVAliases: source.customCVAliases),
                    cover: match != nil ? match?.cover : PickCatalog.portrait(for: anchor, overview: source.overview),
                    fields: match?.fields ?? entry.fields, introduction: match?.introduction ?? entry.introduction)
            }
            // 真正脱离作品的独立摘录仍是人物档案；关联作品只是隐藏时沿用原筛选。
            let detached = entry.workIDs.isEmpty && profile.linkedWorks.isEmpty && DetachedPickArchive.read(profile.archivedEntryData) != nil
            guard !linked.workIDs.isEmpty || forManagement || detached else { return nil }
            return linked.applying(profile)
        }
        let visible = (automaticEntries + manual.map { entry in entry.applying(profilesByID[entry.id]) })
            .filter { entry in !profiles.contains { PickTrashStore.blocks(entry, profile: $0) } }
        let merged = PickMergeStore.applying(to: visible, profiles: profiles, sources: sources, forManagement: forManagement)
        let foundations = PickStoryFoundation.visibleIDs(automatic: automatic, sources: sources, profiles: profiles)
        return merged.filter { entry in
            profilesByID[entry.id] == nil || foundations.contains(entry.id)
        }

    }

    private static func archivedEntry(for profile: PickProfile) -> PickEntry? {
        var works = profile.linkedWorks.filter { !$0.isDeleted }
        let excluded = excludedIDs(profile)
        if works.isEmpty, !excluded.isEmpty, let archived = DetachedPickArchive.read(profile.archivedEntryData) { return archived.entry(id: profile.catalogID) }
        // 兼容旧版本已移除关联、但仍保留排除标记的原来源作品。
        let excludedArray = Array(excluded)
        if !excluded.isEmpty, let context = profile.modelContext,
           let records = try? context.fetch(FetchDescriptor<Work>(predicate: #Predicate { excludedArray.contains($0.id) })) {
            let known = Set(works.map(\.id))
            works += records.filter { !$0.isDeleted && excluded.contains($0.id) && !known.contains($0.id) }
        }
        let sources = works.compactMap { work -> PickSource? in
            guard let archive = WorkMetadataArchive.read(work.overviewArchive) else { return nil }
            return PickSource(id: work.id, overview: archive.applying(to: WorkOverview()), importedAt: work.importedAt, customCV: work.customCV, customCVAliases: work.customCVAliases, customRoleCVs: work.customRoleCVs)
        }
        let candidates = PickCatalog.build(sources)
        let exact = candidates.filter { $0.id == profile.catalogID || $0.legacyIDs.contains(profile.catalogID) }
        if exact.count == 1 { return exact[0] }
        guard exact.isEmpty, let name = profile.automaticIdentityName else { return DetachedPickArchive.read(profile.archivedEntryData)?.entry(id: profile.catalogID) }
        let matching = candidates.filter { PickCatalog.normalized($0.name) == name }
        return matching.count == 1 ? matching[0] : DetachedPickArchive.read(profile.archivedEntryData)?.entry(id: profile.catalogID)
    }

    static func excludedIDs(_ profile: PickProfile) -> Set<UUID> {
        guard let data = profile.excludedWorkIDs,
              let ids = try? JSONDecoder().decode([UUID].self, from: data) else { return [] }
        return Set(ids)
    }

    /// 只改变当前作品的关联；保留名片、最爱、标签、照片与其他作品关系。
    static func setLinked(_ linked: Bool, work: Work, entry: PickEntry, in context: ModelContext) async throws {
        guard !work.isDeleted else { throw PickProfileError.unavailable }
        let key = entry.id
        let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
        guard existing != nil || !key.hasPrefix("manual:") else { throw PickProfileError.unavailable }
        let ids = Set(entry.workIDs).union(existing?.linkedWorks.map(\.id) ?? []).union([work.id])
        let pending = try await PickProfileArchiveWrite.prepare(id: key, manualName: existing?.customName ?? entry.name,
            anchor: existing?.automaticIdentityName, workIDs: ids, selected: existing?.sourceWorkID, existing: existing, in: context)
        var saved = false
        defer { if !saved { pending.prepared.discard() } }
        try pending.validate(id: key, in: context)
        let profile = existing ?? PickProfile(catalogID: key)
        let previous = (profile.linkedWorks, profile.excludedWorkIDs, profile.automaticIdentityName, profile.archivedEntryData, profile.sourceWorkID)
        do {
            if existing == nil { context.insert(profile) }
            if !profile.isManual {
                let ids = Set(entry.workIDs).subtracting(excludedIDs(profile))
                let lookup = Array(ids)
                let related = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { lookup.contains($0.id) }))
                let existingIDs = Set(profile.linkedWorks.map(\.id))
                profile.linkedWorks += related.filter { !existingIDs.contains($0.id) }
            }
            var excluded = excludedIDs(profile)
            if linked {
                if !profile.linkedWorks.contains(where: { $0.id == work.id }) { profile.linkedWorks.append(work) }
                excluded.remove(work.id)
            } else {
                profile.linkedWorks.removeAll { $0.id == work.id }
                excluded.insert(work.id)
            }
            if !profile.isManual && profile.automaticIdentityName == nil { profile.automaticIdentityName = PickCatalog.normalized(entry.usingSource(nil).name) }
            profile.excludedWorkIDs = excluded.isEmpty ? nil : try JSONEncoder().encode(excluded.sorted { $0.uuidString < $1.uuidString })
            profile.archivedEntryData = pending.prepared.data
            if !linked, profile.sourceWorkID == work.id { profile.sourceWorkID = nil }
            try context.save(); saved = true
        } catch {
            if existing == nil { context.delete(profile) }
            else { (profile.linkedWorks, profile.excludedWorkIDs, profile.automaticIdentityName, profile.archivedEntryData, profile.sourceWorkID) = previous }
            throw error
        }
    }

    @discardableResult
    static func create(name: String, works: [Work], silhouette: String, builtinAdjustment: ArtworkAdjustment? = nil,
                       localImage: URL? = nil, roleCV: WorkRoleCV.Assignment? = nil, introduction: String? = nil,
                       occupation: String = "",
                       in context: ModelContext) async throws -> PickEntry {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw PickProfileError.emptyName }
        guard let firstWork = works.first, works.allSatisfy({ !$0.isDeleted }),
              Set(works.map(\.id)).count == works.count else { throw PickProfileError.unavailable }
        guard roleCV == nil || works.count == 1 else { throw WorkRoleCVError.invalid }
        guard silhouette.isEmpty || PickSilhouette(rawValue: silhouette) != nil else { throw PickProfileError.invalidPortrait }
        guard builtinAdjustment?.valid != false, builtinAdjustment == nil || !silhouette.isEmpty else { throw PickProfileError.invalidPortrait }
        let profile = PickProfile(catalogID: "manual:" + UUID().uuidString)
        profile.customName = name
        profile.customIntroduction = introduction?.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.automaticIdentityName = PickCatalog.normalized(name)
        profile.silhouette = localImage != nil || silhouette.isEmpty ? nil : silhouette
        if localImage == nil, let builtinAdjustment {
            profile.customPhoto = try JSONEncoder().encode(PickBuiltinPhoto(builtinPortrait: silhouette, adjustment: builtinAdjustment))
        }
        let pending = try await PickProfileArchiveWrite.prepare(id: profile.catalogID, manualName: name,
            anchor: profile.automaticIdentityName, workIDs: Set(works.map(\.id)), selected: nil, existing: nil, in: context)
        var saved = false
        var portraitAsset: String?
        defer {
            if !saved {
                pending.prepared.discard()
                if let portraitAsset, let url = try? ArchiveAssets.portrait(portraitAsset) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        if let localImage {
            let worker = Task.detached(priority: .utility) { try ArchiveAssets.storePortrait(source: localImage) }
            portraitAsset = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            profile.customPhoto = try JSONEncoder().encode(PickPhoto(workID: firstWork.id, path: localImage.lastPathComponent,
                assetFilename: portraitAsset))
        }
        try pending.validate(id: profile.catalogID, in: context)
        var entry = pending.source
        let occupation = occupation.trimmingCharacters(in: .whitespacesAndNewlines)
        if !occupation.isEmpty {
            var fields = entry.fields
            if let index = fields.firstIndex(where: \.isOccupation) {
                fields[index].value = occupation
            } else {
                fields.append(PickProfileField(label: PickProfileField.occupationLabel, value: occupation))
            }
            profile.customFields = try JSONEncoder().encode(fields)
        }
        let priorRoles = firstWork.customRoleCVs
        if let roleCV {
            if let priorRoles, !WorkRoleCV.valid(priorRoles) { throw WorkRoleCVError.invalid }
            let loaded = await HomeGreetingCatalog.shared.load([HomeGreetingCatalog.Snapshot(firstWork)], includingPeople: false)
            try pending.validate(id: profile.catalogID, in: context)
            guard let overview = loaded.sources.first?.overview else { throw WorkRoleCVError.invalid }
            let actor = WorkRoleCV.actor(roleCV, overview: overview, customCV: firstWork.customCV, aliases: firstWork.customCVAliases)
            guard roleCV == .unknown || !actor.isEmpty else { throw WorkRoleCVError.invalid }
            var assignments = WorkRoleCV.read(priorRoles)
            assignments[profile.catalogID] = roleCV
            let encoded = try JSONEncoder().encode(assignments)
            if let index = entry.sources.firstIndex(where: { $0.id == firstWork.id }) {
                let source = entry.sources[index]
                entry.sources[index] = PickCharacterSource(id: source.id, name: source.name, actor: actor, cover: source.cover,
                    fields: source.fields, introduction: source.introduction)
            }
            if var archive = DetachedPickArchive.read(pending.prepared.data) {
                archive.actor = actor
                profile.archivedEntryData = try JSONEncoder().encode(archive)
            }
            firstWork.customRoleCVs = encoded
        }
        if profile.archivedEntryData == nil { profile.archivedEntryData = pending.prepared.data }
        profile.linkedWorks = works
        context.insert(profile)
        do { try context.save(); saved = true }
        catch {
            if roleCV != nil { firstWork.customRoleCVs = priorRoles }
            context.delete(profile)
            throw error
        }
        return entry.applying(profile)
    }

    static func save(entry: PickEntry, sourceWorkID: UUID?, name: String,
                     fields: [PickProfileField], introduction: String, silhouette: String?, resetToSource: Bool = false,
                     detailLayout: PickProfileLayout? = nil,
                     expected: PickEntriesCache.ProfileState?, in context: ModelContext) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw PickProfileError.emptyName }
        guard sourceWorkID == nil || entry.sources.contains(where: { $0.id == sourceWorkID }) else {
            throw PickProfileError.unavailable
        }
        guard silhouette.map({ PickSilhouette(rawValue: $0) != nil }) ?? true else { throw PickProfileError.invalidPortrait }
        let introduction = introduction.trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = fields.map {
            PickProfileField(label: $0.label.trimmingCharacters(in: .whitespacesAndNewlines),
                             value: $0.value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard fields.allSatisfy({ !$0.label.isEmpty }) else { throw PickProfileError.invalidField }
        let key = entry.id
        let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
        guard existing.map(PickEntriesCache.ProfileState.init) == expected else { throw PickProfileError.unavailable }
        let pending = try await PickProfileArchiveWrite.prepare(id: key, manualName: existing?.customName ?? entry.name,
            anchor: existing?.automaticIdentityName, workIDs: Set(entry.workIDs), selected: sourceWorkID, existing: existing, in: context)
        var saved = false
        defer { if !saved { pending.prepared.discard() } }
        try pending.validate(id: key, in: context)
        let source = pending.source
        if detailLayout?.valid == false { throw PickProfileError.invalidField }
        let followsFieldOrder = detailLayout?.usesCustomFieldOrder != true
        let matchesSource: Bool
        if detailLayout != nil && followsFieldOrder {
            matchesSource = PickProfileField.orderedForDisplay(fields) == PickProfileField.orderedForDisplay(source.fields)
        } else {
            matchesSource = fields == source.fields
        }
        let encoded = followsFieldOrder && matchesSource && (existing?.customFields == nil || resetToSource)
            ? nil : try JSONEncoder().encode(fields)
        let encodedLayout: Data?
        if let detailLayout {
            encodedLayout = detailLayout == PickProfileLayout() ? nil : try JSONEncoder().encode(detailLayout)
        } else {
            encodedLayout = existing?.detailLayout
        }
        let profile = existing ?? PickProfile(catalogID: key)
        let previous = (profile.sourceWorkID, profile.customName, profile.customActor, profile.customFields, profile.customIntroduction, profile.silhouette, profile.customPhoto, profile.automaticIdentityName)
        let previousArchive = profile.archivedEntryData
        let previousLayout = profile.detailLayout
        if existing == nil {
            profile.linkedWorks = pending.works
            if !profile.isManual { profile.automaticIdentityName = PickCatalog.normalized(source.name) }
            context.insert(profile)
        }
        profile.archivedEntryData = pending.prepared.data
        profile.sourceWorkID = sourceWorkID
        if profile.isManual && profile.automaticIdentityName == nil {
            profile.automaticIdentityName = PickCatalog.normalized(profile.customName ?? source.name)
        }
        profile.customName = !profile.isManual && name == source.name && (existing?.customName == nil || resetToSource) ? nil : name
        // 旧 customActor 留存，不再由角色编辑写入或作为当前 CV 来源。
        profile.customFields = encoded
        profile.detailLayout = encodedLayout
        profile.customIntroduction = introduction == source.introduction && (existing?.customIntroduction == nil || resetToSource) ? nil : introduction
        if profile.silhouette != silhouette { profile.customPhoto = nil }
        profile.silhouette = silhouette
        do { try context.save(); saved = true }
        catch {
            if existing == nil { context.delete(profile) }
            else {
                profile.archivedEntryData = previousArchive
                profile.detailLayout = previousLayout
                (profile.sourceWorkID, profile.customName, profile.customActor, profile.customFields, profile.customIntroduction, profile.silhouette, profile.customPhoto, profile.automaticIdentityName) = previous
            }
            throw error
        }
    }
}
