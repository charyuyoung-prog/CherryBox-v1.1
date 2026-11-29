import Foundation
import SwiftData

enum WorkTitleError: LocalizedError {
    case empty, unavailable, duplicate(Int)
    var errorDescription: String? {
        switch self {
        case .empty: "请输入作品名称。"
        case .unavailable: "作品已不存在，请返回资料库。"
        case .duplicate(let count): "此 RJ 已有 \(count) 份档案（包含隐藏及回收站）。另建会保留原档案。"
        }
    }
}


enum LibraryStore {
    // 容器可跨线程传递；这里只打开存储，不在后台访问界面使用的 mainContext。
    nonisolated static func makeContainer() throws -> ModelContainer {
        let manager = FileManager.default
        if !LibraryResetStore.isPending { try WorkFiles.prepareVisibleLibrary() }
        // 文件夹失联不阻止打开档案；扫描页会提示处理，不能因此换用另一套空数据库。
        try? ScanFolderStore.shared.prepare()
        let library = try WorkFiles.privateLibraryURL()
        let database = library.appendingPathComponent("Database", isDirectory: true)
        try manager.createDirectory(at: database, withIntermediateDirectories: true)
        let schema = Schema([Work.self, Track.self, WorkList.self, WorkListItem.self, TrackCollection.self, TrackCollectionItem.self, PickProfile.self, PickTagLibraryRecord.self])
        let configuration = ModelConfiguration(
            "CherryPlay",
            schema: schema,
            url: database.appendingPathComponent("Library.store"),
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// CV 使用现有作品名单，封面保存独立档案副本；全部准备好后一次保存。
    @MainActor static func createManualWork(title: String, cv: String,
                                          cover: PreparedWorkArtwork?, audioURLs: [URL] = [],
                                          metadata: DLsiteMetadataDraft? = nil, allowDuplicate: Bool = false,
                                          descriptionImages: [String: PreparedWorkArtwork] = [:],
                                          circle: String? = nil,
                                          in context: ModelContext) async throws -> Work {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw WorkTitleError.empty }
        let work = Work(customTitle: clean)
        let names = WorkCV.split(cv)
        work.customCV = names.isEmpty ? nil : names.joined(separator: "、")
        var archive = WorkMetadataArchive(WorkOverview())
        if let metadata {
            try checkDuplicate(metadata, allowed: allowDuplicate, in: context)
            work.salesPlatform = WorkSalesIdentity.dlsite
            work.officialTitle = metadata.title ?? ""
            work.customTitle = clean == metadata.title ? "" : clean
            // 明确清空CV同样是用户覆盖；不能回退恢复源名单。
            work.customCV = names == WorkCV.split(metadata.voiceActors.joined(separator: "、")) ? nil : names.joined(separator: "、")
            archive.fields = metadata.sourceFields
            if var description = metadata.description?.textOnly {
                guard description.code == metadata.code, description.valid else { throw DLsiteMetadataError.mismatchedCode }
                let routed = try description.routedIntroduction()
                work.customSynopsis = routed.synopsis.isEmpty ? nil : routed.synopsis
                work.customCharacters = routed.characters.isEmpty ? nil : routed.characters
                work.customCV = try description.indexCollectedCharacters(in: &archive, workID: work.id,
                                                                       customCV: work.customCV, aliases: work.customCVAliases)
                for index in description.sections.indices { description.sections[index].destination = nil }
                archive.dlsiteDescription = description.sections.isEmpty ? nil : description
            }
        }
        if let circle {
            let clean = circle.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
            if clean != (archive.fields["社团"] ?? "") {
                var edits = archive.userFields ?? [:]
                edits["社团"] = clean
                archive.userFields = edits
            }
        }
        var createdDirectory: URL?
        var saved = false
        var archivedCover: ArchivedWorkImage?
        var archivedDocuments: [String: ArchivedWorkImage] = [:]
        defer {
            // 仅移除本次新建的 UUID 目录，绝不清理已有作品或外部原图。
            if !saved {
                if let createdDirectory { try? FileManager.default.removeItem(at: createdDirectory) }
                WorkDocumentStore.discardImages(archivedDocuments.values)
                if let archivedCover, let url = try? archivedCover.url() { try? FileManager.default.removeItem(at: url) }
            }
        }
        if !audioURLs.isEmpty {
            let relativeDirectory = "Media/" + work.id.uuidString
            let directory = try WorkFiles.url(for: relativeDirectory)
            guard !FileManager.default.fileExists(atPath: directory.path) else { throw CocoaError(.fileWriteFileExists) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            createdDirectory = directory
            work.mediaDirectory = relativeDirectory
            if !audioURLs.isEmpty {
                let copier = Task.detached(priority: .userInitiated) { try WorkAudioFileImport.copy(audioURLs, to: directory) }
                try await withTaskCancellationHandler { try await copier.value } onCancel: { copier.cancel() }
                work.fileCount = audioURLs.count
            }
        }
        if let source = cover?.file ?? BuiltinCatCover.randomURL {
            let owner = work.id
            let copier = Task.detached(priority: .utility) { try ArchiveAssets.storeWorkImage(owner: owner, source: source) }
            archivedCover = try await withTaskCancellationHandler { try await copier.value } onCancel: { copier.cancel() }
            archive.coverImage = archivedCover
            try Task.checkCancellation()
        }
        archivedDocuments = try await WorkDocumentStore.archiveImages(descriptionImages, owner: work.id)
        if !archivedDocuments.isEmpty { archive.documentImages = archivedDocuments }
        var audioPresentation: WorkPresentation?
        if !audioURLs.isEmpty, let directory = createdDirectory {
            var presentation = try await TrackStore.scan(relativePath: work.mediaDirectory)
            guard presentation.trackCount == audioURLs.count,
                  presentation.groups.flatMap(\.tracks).allSatisfy({ $0.duration.map { $0.isFinite && $0 > 0 } == true }) else { throw WorkAudioFileImport.ReadError.audio }
            try Task.checkCancellation()
            presentation.overview = archive.applying(to: presentation.overview, mediaRoot: directory)
            archive = WorkMetadataArchive(presentation.overview)
            work.audioCount = presentation.trackCount
            audioPresentation = presentation
        }
        try Task.checkCancellation()
        if let metadata { try checkDuplicate(metadata, allowed: allowDuplicate, in: context) }
        work.overviewArchive = try archive.encoded()
        work.trackRecordsVersion = audioPresentation == nil ? 1 : 0
        context.insert(work)
        do {
            if let audioPresentation { try TrackStore.saveRecords(from: audioPresentation, for: work, context: context) }
            else { try context.save() }
            saved = true; return work
        }
        catch { context.delete(work); throw error }
    }

    @MainActor private static func checkDuplicate(_ metadata: DLsiteMetadataDraft, allowed: Bool, in context: ModelContext) throws {
        guard !allowed else { return }
        let identity = WorkSalesIdentity(platform: WorkSalesIdentity.dlsite, code: metadata.code)
        let count = try WorkSalesIdentityStore.candidates(for: identity, in: context).count
        if count > 0 { throw WorkTitleError.duplicate(count) }
    }



    static func setHidden(_ hidden: Bool, for work: Work, in context: ModelContext) throws {
        guard !work.isDeleted else { throw WorkTitleError.unavailable }
        let previous = work.isHidden
        work.isHidden = hidden
        do { try context.save() }
        catch { work.isHidden = previous; throw error }
    }


}
