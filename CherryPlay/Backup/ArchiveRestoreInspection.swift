import Foundation
import Observation
import SwiftData

nonisolated enum ArchiveRestoreHandling: String, CaseIterable, Sendable {
    case existing = "覆盖现有，不新增", combined = "覆盖现有，并新增", newOnly = "仅新增"
}
nonisolated enum ArchiveRestoreCategory: String, CaseIterable, Sendable {
    case metadata = "作品与人物资料", images = "档案图片", tracks = "音轨整理", tags = "标签与分类"
    case lists = "收藏与列表", listening = "收听记录", purchases = "购入记录", settings = "App 设置"
}

/// 预览和执行共用作品匹配规则。
@MainActor @Observable final class ArchiveRestoreInspection {
    struct Entry: Identifiable, Sendable {
        let id: UUID
        let title: String
        let code: String
        let reason: String
    }
    nonisolated struct Incoming: Equatable, Sendable {
        let id: UUID
        let title: String
        let identity: WorkSalesIdentity?
    }
    nonisolated struct Source: Sendable {
        let works: [Incoming]
        let categories: Set<ArchiveRestoreCategory>
        let isShare: Bool
    }
    var busy = false
    var error: String?
    var filename = ""
    var isShare = false
    var available = Set(ArchiveRestoreCategory.allCases)
    var matched: [Entry] = []
    var missing: [Entry] = []
    var ambiguous: [Entry] = []
    var ready = false
    private(set) var targetIDs: [UUID: UUID] = [:]
    private(set) var url: URL?
    private(set) var incoming: [Incoming] = []

    nonisolated static func source(_ manifest: BackupManifest) -> Source {
        Source(works: manifest.works.map {
            Incoming(id: $0.id, title: $0.customTitle.isEmpty ? $0.officialTitle : $0.customTitle,
                     identity: WorkSalesIdentity.resolve(fields: WorkSalesIdentity.archivedFields($0.overviewArchive) ?? [:], platform: $0.salesPlatform))
        }, categories: Set(ArchiveRestoreCategory.allCases), isShare: false)
    }

    nonisolated static func source(_ share: LibraryMetadataShare) -> Source {
        Source(works: share.stories.map { Incoming(id: $0.id, title: $0.title, identity: $0.identity) },
               categories: [.metadata], isShare: true)
    }

    func read(_ url: URL, context: ModelContext) async {
        guard !busy else { return }
        busy = true; error = nil; ready = false
        matched = []; missing = []; ambiguous = []
        defer { busy = false }
        do {
            let source = try await Task.detached {
                if url.pathExtension.lowercased() == "json" {
                    return Self.source(try LibraryMetadataShare.read(url))
                }
                return Self.source(try BackupArchive.readRecordManifest(url))
            }.value
            try resolve(source, context: context)
            filename = url.lastPathComponent; available = source.categories; isShare = source.isShare
            incoming = source.works; self.url = url; ready = true
        } catch { self.error = error.localizedDescription }
    }

    func resolve(_ source: Source, context: ModelContext) throws {
        targetIDs = [:]; matched = []; missing = []; ambiguous = []
        let local = try context.fetch(FetchDescriptor<Work>())
        let byID = Dictionary(grouping: local, by: \.id)
        let byCode = Dictionary(grouping: local.filter { $0.trashedAt == nil }.compactMap { work in
            WorkSalesIdentityStore.identity(for: work).map { ($0, work.id) }
        }, by: \.0)
        let incomingCodes = Dictionary(grouping: source.works.compactMap(\.identity), by: { $0 })
        var candidates: [(Incoming, UUID)] = []
        for incoming in source.works {
            func entry(_ reason: String) -> Entry {
                Entry(id: incoming.id, title: incoming.title.isEmpty ? "未命名作品" : incoming.title,
                      code: incoming.identity?.code ?? "无编号", reason: reason)
            }
            if let sameID = byID[incoming.id] {
                if sameID.count == 1, sameID[0].trashedAt == nil { candidates.append((incoming, sameID[0].id)) }
                else { ambiguous.append(entry("档案身份重复或位于回收站，暂不处理。")) }
            } else if let identity = incoming.identity, (incomingCodes[identity]?.count ?? 0) > 1 {
                ambiguous.append(entry("备份内有多个同编号档案，暂不处理。"))
            } else if let identity = incoming.identity, let matches = byCode[identity], !matches.isEmpty {
                if matches.count == 1, incomingCodes[identity]?.count == 1 { candidates.append((incoming, matches[0].1)) }
                else { ambiguous.append(entry("同编号存在多个候选，暂不处理。")) }
            } else { missing.append(entry("未匹配到现有档案。")) }
        }
        let targets = Dictionary(grouping: candidates, by: \.1)
        for (incoming, target) in candidates {
            let duplicate = targets[target]!.count > 1
            let entry = Entry(id: incoming.id, title: incoming.title.isEmpty ? "未命名作品" : incoming.title,
                              code: incoming.identity?.code ?? "无编号",
                              reason: duplicate ? "多份备份档案指向同一现有档案，暂不处理。" : "已匹配现有档案。")
            if duplicate { ambiguous.append(entry) } else { matched.append(entry); targetIDs[incoming.id] = target }
        }
    }
}
