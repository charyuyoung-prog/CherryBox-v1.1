import Foundation
import SwiftData

/// 页面生命周期内复用整理结果；比较真实输入值，不依赖时间或长期磁盘缓存。
@MainActor final class PickEntriesCache {
    struct SourceState: Equatable {
        let id: UUID
        let date: Date
        let root: URL?
        let fields: [String: String]
        let userFields: [String: String]?
        let characters: String
        let roleAliases: [String: String]
        let nameAliases: [String: String]
        let cover: URL?
        let artwork: [URL]
        let roleArtwork: [String: URL]
        let cv: String?
        let aliases: Data?
        let roleCVs: Data?
        init(_ source: PickSource) {
            id = source.id; date = source.importedAt; root = source.overview.mediaRoot; fields = source.overview.fields
            userFields = source.overview.userFields
            characters = source.overview.characters; roleAliases = source.overview.roleAliases
            nameAliases = source.overview.sourceNameAliases; cover = source.overview.cover
            artwork = source.overview.artwork; roleArtwork = source.overview.roleArtwork
            cv = source.customCV; aliases = source.customCVAliases; roleCVs = source.customRoleCVs
        }
    }
    struct WorkState: Equatable {
        let id: UUID
        let path: String
        let archive: Data?
        let cv: String?
        let aliases: Data?
        let roleCVs: Data?
        let date: Date
        let hidden: Bool
        let trash: Date?
        let deleted: Bool
        init(_ work: Work) {
            id = work.id; path = work.mediaDirectory; archive = work.overviewArchive
            cv = work.customCV; aliases = work.customCVAliases; roleCVs = work.customRoleCVs
            date = work.importedAt; hidden = work.isHidden; trash = work.trashedAt; deleted = work.isDeleted
        }
    }
    struct ProfileState: Equatable {
        let id: String
        let favorite: Bool
        let trash: Date?
        let permanent: Bool
        let merged: String?
        let identity: String?
        let source: UUID?
        let name: String?
        let actor: String?
        let fields: Data?
        let introduction: String?
        let detailLayout: Data?
        let tags: Data?
        let photo: Data?
        let detached: Data?
        let silhouette: String?
        let excluded: Data?
        let works: [WorkState]
        init(_ profile: PickProfile) {
            id = profile.catalogID; favorite = profile.isFavorite; trash = profile.trashedAt
            permanent = profile.permanentlyDeleted; merged = profile.mergedIntoCatalogID
            identity = profile.automaticIdentityName; source = profile.sourceWorkID
            name = profile.customName; actor = profile.customActor; fields = profile.customFields
            introduction = profile.customIntroduction; tags = profile.customTags; photo = profile.customPhoto; detached = profile.archivedEntryData
            detailLayout = profile.detailLayout
            silhouette = profile.silhouette; excluded = profile.excludedWorkIDs
            works = profile.linkedWorks.map(WorkState.init)
        }
    }
    private var sourceState: [SourceState] = []
    private var profileState: [ProfileState] = []
    private var previousAutomatic: [PickEntry] = []
    private var management = false
    private var result: [PickEntry]?
    private var hasUnobservedArchive = false
    private var favoriteIDs: Set<UUID> = []
    private(set) var rebuildCount = 0

    func entries(automatic: [PickEntry], sources: [PickSource], profiles: [PickProfile], forManagement: Bool = false) -> [PickEntry] {
        let nextSources = sources.map(SourceState.init)
        let nextProfiles = profiles.map(ProfileState.init)
        let sameInputs = nextSources == sourceState && nextProfiles == profileState
            && automatic == previousAutomatic && management == forManagement
        if sameInputs, let result, !hasUnobservedArchive { return result }
        // 缺少可观察来源的旧档案仍实时整理，但输入未变时不重解码排除ID。
        if result == nil || !sameInputs {
            let observedIDs = Set(sources.map(\.id) + profiles.flatMap { $0.linkedWorks.map(\.id) })
            hasUnobservedArchive = profiles.contains {
                !PickProfileStore.excludedIDs($0).isSubset(of: observedIDs)
            }
        }
        let prepared = PickProfileStore.entries(automatic: automatic, sources: sources, profiles: profiles, forManagement: forManagement)
        sourceState = nextSources; profileState = nextProfiles; previousAutomatic = automatic
        management = forManagement; result = prepared; rebuildCount += 1
        favoriteIDs = Set(prepared.filter(\.isFavorite).flatMap(\.workIDs))
        return prepared
    }
    func favoriteWorkIDs(automatic: [PickEntry], sources: [PickSource], profiles: [PickProfile]) -> Set<UUID> {
        _ = entries(automatic: automatic, sources: sources, profiles: profiles)
        return favoriteIDs
    }

}
