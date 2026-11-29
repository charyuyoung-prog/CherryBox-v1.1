import Foundation
import SwiftData

/// 分享格式只包含明确定义的文字字段，和个人备份独立。
nonisolated struct LibraryMetadataShare: Codable, Sendable {
    struct Story: Codable, Sendable, Equatable {
        var id: UUID
        var title: String
        var fields: [String: String]
        var synopsis: String
        var characters: String
        var customCV: String?
        var cvAliases: [String: String]
        var roleCVs: [String: WorkRoleCV.Assignment]
        var roleAliases: [String: String]
        var sourceNameAliases: [String: String]

        var identity: WorkSalesIdentity? { WorkSalesIdentity.resolve(fields: fields, platform: nil) }

        var sharedBasics: [String: String] {
            var values = fields.filter { key, value in
                !value.isEmpty && !["车牌", "销售平台", "平台", "CV", "聲優", "声优", "サークル", "男主角", "男主", "角色姓名", "角色名", "角色"].contains(key)
            }
            if let circle = fields["社团"] ?? fields["サークル"], !circle.isEmpty { values["社团"] = circle }
            return values
        }

        var sharedCV: String? {
            let names = WorkCV.names(overview: overview, customCV: customCV,
                                     customCVAliases: try? JSONEncoder().encode(cvAliases))
            return customCV == nil && names.isEmpty ? nil : names.joined(separator: "、")
        }

        func preview(_ field: StoryField) -> String? {
            switch field {
            case .title: return title.isEmpty ? nil : title
            case .basics:
                let basics = sharedBasics
                guard !basics.isEmpty else { return nil }
                return basics.sorted { $0.key < $1.key }.map { "\($0.key) · \($0.value)" }.joined(separator: "\n")
            case .cv: return sharedCV.map { $0.isEmpty ? "清空 CV" : $0 }
            case .synopsis: return synopsis.isEmpty ? nil : synopsis
            case .characters:
                if !characters.isEmpty { return characters }
                let names = characterNames
                return names.isEmpty ? nil : names.joined(separator: "、")
            }
        }

        var characterNames: [String] {
            ["男主角", "男主", "角色姓名", "角色名", "角色"].compactMap { fields[$0] }
                .filter { !$0.isEmpty }
        }

        var overview: WorkOverview {
            var overview = WorkOverview()
            overview.fields = fields
            overview.synopsis = synopsis
            overview.characters = characters
            overview.roleAliases = roleAliases
            overview.sourceNameAliases = sourceNameAliases
            return overview
        }
    }

    struct Person: Codable, Sendable {
        var id: String
        var identityName: String
        var name: String
        var fields: [PickProfileField]
        var introduction: String
        var sourceWorkID: UUID?
        var workIDs: [UUID]
    }

    enum StoryField: String, CaseIterable, Identifiable, Sendable {
        case title = "作品名", basics = "基本信息", cv = "CV", synopsis = "剧情简介", characters = "角色资料"
        var id: Self { self }
    }

    struct Target: Identifiable, Sendable {
        let id: UUID
        let title: String
        let code: String
    }

    private var format = "CherryBoxMetadataShare"
    private var version = 1
    let stories: [Story]
    let people: [Person]

    private static let basicFields: Set<String> = [
        "车牌", "销售平台", "平台", "社团", "サークル", "系列", "声优", "CV", "聲優",
        "发售日", "更新日", "编剧", "插画", "男主角", "男主", "角色姓名", "角色名", "角色"
    ]
    private static let maximumBytes = 32 * 1024 * 1024

    static func read(_ url: URL) throws -> Self {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes,
              let share = try? JSONDecoder().decode(Self.self, from: data) else { throw BackupError.invalid }
        try share.validate()
        return share
    }

    func encoded() throws -> Data {
        try validate()
        let data = try BackupManifest.encoder().encode(self)
        guard data.count <= Self.maximumBytes else { throw BackupError.invalid }
        return data
    }

    private func validate() throws {
        guard format == "CherryBoxMetadataShare" else { throw BackupError.invalid }
        guard version == 1 else { throw BackupError.version }
        let ids = Set(stories.map(\.id))
        guard ids.count == stories.count, Set(people.map(\.id)).count == people.count,
              stories.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  && Self.basicFields.isSuperset(of: $0.fields.keys) }),
              people.allSatisfy({ person in
                  let linked = Set(person.workIDs)
                  return !person.id.isEmpty && !person.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && !linked.isEmpty && linked.count == person.workIDs.count && linked.isSubset(of: ids)
                      && (person.sourceWorkID.map(linked.contains) ?? true)
                      && (!person.id.hasPrefix("manual:") || UUID(uuidString: String(person.id.dropFirst(7))) != nil)
              }) else { throw BackupError.invalid }
    }

    @MainActor static func capture(in context: ModelContext) throws -> Self {
        let works = try context.fetch(FetchDescriptor<Work>()).filter {
            !$0.isHidden && $0.trashedAt == nil && !$0.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        let sources = works.map(pickSource)
        let stories = zip(works, sources).map { story(for: $0.0, source: $0.1) }

        let ids = Set(stories.map(\.id))
        let byID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.catalogID, $0) })
        let automatic = PickCatalog.build(sources)
        let entries = PickProfileStore.entries(automatic: automatic, sources: sources, profiles: profiles)
        let people = entries.compactMap { entry -> Person? in
            guard let profile = byID[entry.id], !entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let linked = entry.workIDs.filter(ids.contains)
            guard !linked.isEmpty else { return nil }
            return Person(id: entry.id, identityName: profile.automaticIdentityName ?? PickCatalog.normalized(entry.usingSource(nil).name),
                          name: entry.name, fields: entry.fields, introduction: entry.introduction,
                          sourceWorkID: entry.sourceWorkID.flatMap { linked.contains($0) ? $0 : nil }, workIDs: linked)
        }
        return Self(stories: stories.sorted { $0.id.uuidString < $1.id.uuidString }, people: people.sorted { $0.id < $1.id })
    }

    @MainActor private static func pickSource(for work: Work) -> PickSource {
        let archive = WorkMetadataArchive.read(work.overviewArchive)
        var overview = WorkOverview()
        overview.fields = archive?.fields ?? [:]
        overview.userFields = archive?.userFields
        overview.synopsis = work.customSynopsis ?? archive?.synopsis ?? ""
        overview.characters = work.customCharacters ?? archive?.characters ?? ""
        overview.roleAliases = archive?.roleAliases ?? [:]
        overview.sourceNameAliases = archive?.sourceNameAliases ?? [:]
        return PickSource(id: work.id, overview: overview, importedAt: work.importedAt,
                          customCV: work.customCV, customCVAliases: work.customCVAliases,
                          customRoleCVs: work.customRoleCVs)
    }

    @MainActor private static func story(for work: Work, source: PickSource) -> Story {
        var fields = WorkInfoEditing.fields(source.overview).filter { basicFields.contains($0.key) }
        if let identity = WorkSalesIdentity.resolve(fields: fields, platform: work.salesPlatform) {
            fields["车牌"] = identity.code
            fields["销售平台"] = identity.platform
        } else if let platform = work.salesPlatform {
            fields["销售平台"] = platform
        }
        return Story(id: work.id, title: work.displayTitle, fields: fields,
                     synopsis: source.overview.synopsis, characters: source.overview.characters,
                     customCV: work.customCV, cvAliases: WorkCV.aliases(work.customCVAliases),
                     roleCVs: WorkRoleCV.read(work.customRoleCVs), roleAliases: source.overview.roleAliases,
                     sourceNameAliases: source.overview.sourceNameAliases)
    }

    @MainActor func insert(in context: ModelContext) throws -> String {
        try validate()
        try context.save()
        let existing = try context.fetch(FetchDescriptor<Work>())
        var ids = Set(existing.map(\.id))
        var identities = Set(existing.compactMap { WorkSalesIdentityStore.identity(for: $0) })
        let profileIDs = Set(try context.fetch(FetchDescriptor<PickProfile>()).map(\.catalogID))
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        var added: [UUID: Work] = [:]
        var personCount = 0
        do {
            for story in stories {
                guard !ids.contains(story.id), story.identity.map({ !identities.contains($0) }) ?? true else { continue }
                let work = Work(customTitle: story.title)
                work.id = story.id
                work.salesPlatform = story.fields["销售平台"]
                work.overviewArchive = try WorkMetadataArchive(story.overview).encoded()
                work.customCV = story.customCV
                if !story.cvAliases.isEmpty { work.customCVAliases = try JSONEncoder().encode(story.cvAliases) }
                if !story.roleCVs.isEmpty { work.customRoleCVs = try JSONEncoder().encode(story.roleCVs) }
                context.insert(work)
                added[work.id] = work
                ids.insert(work.id)
                if let identity = story.identity { identities.insert(identity) }
            }
            for person in people where !profileIDs.contains(person.id) {
                let related = person.workIDs.compactMap { added[$0] }
                guard !related.isEmpty else { continue }
                let profile = PickProfile(catalogID: person.id)
                profile.customName = person.name
                profile.automaticIdentityName = person.identityName
                profile.customFields = try JSONEncoder().encode(person.fields)
                profile.customIntroduction = person.introduction
                profile.sourceWorkID = person.sourceWorkID.flatMap { added[$0]?.id }
                profile.linkedWorks = related
                context.insert(profile)
                personCount += 1
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return "新增 \(added.count) 部作品、\(personCount) 份人物整理。跳过 \(stories.count - added.count) 部已有或重复作品。"
    }

    @MainActor func overwriteMatchingStories(in context: ModelContext) throws -> String {
        try validate()
        try context.save()
        let works = try context.fetch(FetchDescriptor<Work>())
        let local = Dictionary(grouping: works.compactMap { work in
            WorkSalesIdentityStore.identity(for: work).map { ($0, work) }
        }, by: \.0)
        let incoming = Dictionary(grouping: stories.compactMap { story in story.identity.map { ($0, story) } }, by: \.0)
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        var changed: [Work] = []
        do {
            for (identity, matches) in incoming {
                guard matches.count == 1, let candidates = local[identity], candidates.count == 1,
                      let work = candidates.first?.1, work.trashedAt == nil else { continue }
                try Self.apply(matches[0].1, to: work, fields: Set(StoryField.allCases))
                changed.append(work)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        for work in changed { MediaContentChanges.shared.publish(work, kinds: .documents) }
        return "更新 \(changed.count) 部同编号作品。跳过 \(stories.count - changed.count) 部未匹配或编号不唯一的作品。"
    }

    @MainActor static func mergeSource(id: UUID, in context: ModelContext) throws -> Story {
        let source = FetchDescriptor<Work>(predicate: #Predicate { $0.id == id && $0.trashedAt == nil })
        guard let work = try context.fetch(source).first else { throw BackupError.conflict }
        return story(for: work, source: pickSource(for: work))
    }

    @MainActor static func mergeTargets(excluding sourceID: UUID, in context: ModelContext) throws -> [Target] {
        let active = FetchDescriptor<Work>(predicate: #Predicate { $0.id != sourceID && !$0.isHidden && $0.trashedAt == nil })
        return try context.fetch(active).map { work in
            Target(id: work.id, title: work.displayTitle, code: WorkSalesIdentityStore.identity(for: work)?.code ?? "")
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    @MainActor static func merge(_ story: Story, into targetID: UUID, fields: Set<StoryField>, in context: ModelContext) throws {
        guard story.id != targetID, !fields.isEmpty, fields.allSatisfy({ story.preview($0) != nil }) else { throw BackupError.invalid }
        guard try mergeSource(id: story.id, in: context) == story else { throw BackupError.conflict }
        let target = FetchDescriptor<Work>(predicate: #Predicate { $0.id == targetID && !$0.isHidden && $0.trashedAt == nil })
        guard let work = try context.fetch(target).first else { throw BackupError.conflict }
        try context.save()
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        do {
            try Self.apply(story, to: work, fields: fields)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        MediaContentChanges.shared.publish(work, kinds: .documents)
    }

    @MainActor private static func apply(_ story: Story, to work: Work, fields: Set<StoryField>) throws {
        if fields.contains(.title) { work.customTitle = story.title }
        if fields.contains(.cv), let cv = story.sharedCV { work.customCV = cv }
        guard !fields.isDisjoint(with: [.basics, .synopsis, .characters]) else { return }
        var archive = WorkMetadataArchive.read(work.overviewArchive) ?? WorkMetadataArchive(WorkOverview())
        if fields.contains(.basics), !story.sharedBasics.isEmpty {
            archive.userFields = (archive.userFields ?? [:]).merging(story.sharedBasics) { _, shared in shared }
        }
        if fields.contains(.synopsis), !story.synopsis.isEmpty {
            archive.synopsis = story.synopsis
            work.customSynopsis = story.synopsis
        }
        if fields.contains(.characters) {
            for name in ["男主角", "男主", "角色姓名", "角色名", "角色"] {
                if let value = story.fields[name], !value.isEmpty { archive.fields[name] = value }
            }
            if !story.characters.isEmpty {
                archive.characters = story.characters
                work.customCharacters = story.characters
            }
        }
        work.overviewArchive = try archive.encoded()
    }
}

extension LibraryMetadataShare {
    nonisolated func restoreManifest() throws -> BackupManifest {
        let works = try stories.map { story in
            BackupWork(salesPlatform: story.fields["销售平台"], id: story.id, officialTitle: "", customTitle: story.title,
                customCV: story.customCV, customCVAliases: try JSONEncoder().encode(story.cvAliases),
                customRoleCVs: try JSONEncoder().encode(story.roleCVs),
                overviewArchive: try WorkMetadataArchive(story.overview).encoded(),
                importedAt: Date(), favorite: false, isHidden: false, isPinnedToHome: false,
                mediaDirectory: "", fileCount: 0, audioCount: 0, trackRecordsVersion: 1, tracks: [])
        }
        let profiles = try people.map { person in
            BackupPickProfile(catalogID: person.id, automaticIdentityName: person.identityName, sourceWorkID: person.sourceWorkID,
                customName: person.name, customFields: try JSONEncoder().encode(person.fields),
                customIntroduction: person.introduction, linkedWorkIDs: person.workIDs)
        }
        return BackupManifest(works: works, workLists: [], trackCollections: [],
                              preferences: BackupPreferences(booleans: [:], strings: [:]), pickProfiles: profiles)
    }
}
