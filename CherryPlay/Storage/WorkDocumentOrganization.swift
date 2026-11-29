import Foundation
import SwiftData

/// 文档只保存相对路径、显示次序与清单隐藏状态，不移动原文件。
nonisolated struct WorkDocumentOrganization: Codable, Sendable {
    /// 共用现有图片目录；用途由封面记录指定，文档不按整个目录排除。
    static let imageFolder = "_CherryPlayImages"
    var order: [String] = []
    var excluded: [String] = []
    static func read(_ data: Data?) -> Self {
        guard let data else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }
    static func kind(_ url: URL) -> String {
        switch url.pathExtension.lowercased() { case "pdf": "PDF"; case "txt": "TXT"; default: "图片" }
    }
    static func path(_ url: URL, root: String, archived: [URL: String] = [:]) -> String {
        if let path = archived[url] { return path }
        return path(url, base: try? WorkFiles.url(for: root))
    }
    private static func path(_ url: URL, base: URL?) -> String {
        guard let base else { return url.lastPathComponent }
        return String(url.path.dropFirst(base.path.count + 1))
    }
    func visible(_ files: [URL], root: String, archived: [URL: String] = [:]) -> [URL] {
        guard !files.isEmpty else { return [] }
        let positions = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let excluded = Set(excluded)
        let base = try? WorkFiles.url(for: root)
        let entries = files.compactMap { url -> (url: URL, path: String, position: Int)? in
            let path = archived[url] ?? Self.path(url, base: base)
            guard !excluded.contains(path) else { return nil }
            return (url, path, positions[path] ?? Int.max)
        }
        return entries.sorted {
            if $0.position != $1.position { return $0.position < $1.position }
            return $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }.map(\.url)
    }
    var valid: Bool {
        Set(order).count == order.count && Set(excluded).count == excluded.count
            && (order + excluded).allSatisfy { BackupManifest.safePath($0) }
    }
}

@MainActor enum WorkDocumentStore {
    static func archiveImages(_ images: [String: PreparedWorkArtwork], owner: UUID) async throws -> [String: ArchivedWorkImage] {
        let worker = Task.detached(priority: .utility) {
            var adopted: [String: ArchivedWorkImage] = [:]
            do {
                for id in images.keys.sorted() {
                    let image = try ArchiveAssets.storeWorkImage(owner: owner, source: images[id]!.file)
                    adopted[WorkDocumentOrganization.imageFolder + "/" + image.filename] = image
                }
                return adopted
            } catch {
                discardImages(adopted.values)
                throw error
            }
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    nonisolated static func discardImages(_ images: Dictionary<String, ArchivedWorkImage>.Values) {
        for image in images { if let url = try? image.url() { try? FileManager.default.removeItem(at: url) } }
    }

    nonisolated static func validImagePath(_ path: String) -> Bool {
        BackupManifest.safePath(path) && path.hasPrefix(WorkDocumentOrganization.imageFolder + "/")
            && ArchiveAssets.imageExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
    }

    nonisolated static func legacyImagePaths(_ archive: WorkMetadataArchive, indexed: [String] = []) -> Set<String> {
        let artwork = Set((archive.imagePaths ?? [:]).values).union([archive.defaultCoverPath].compactMap { $0 })
        let description = Set(archive.dlsiteDescription?.imageReferences.compactMap(\.path) ?? [])
        let documents = Set((archive.mediaFiles ?? []) + indexed).subtracting(artwork)
        return documents.union(description).filter(validImagePath)
    }

    static func save(_ organization: WorkDocumentOrganization, work: Work, context: ModelContext) throws {
        guard organization.valid, !work.isDeleted else { throw BackupError.invalid }
        let previous = work.documentOrganization
        work.documentOrganization = try JSONEncoder().encode(organization)
        do { try context.save() } catch { work.documentOrganization = previous; throw error }
    }
}

/// 只按旧档案记载的图片路径升级，来源目录中的普通图不参与。
@ModelActor actor WorkDocumentImageMigration {
    func run() throws -> Int {
        modelContext.autosaveEnabled = false
        var unavailable = 0, offset = 0
        while true {
            try Task.checkCancellation()
            var request = FetchDescriptor<Work>(sortBy: [SortDescriptor(\Work.importedAt), SortDescriptor(\Work.id)])
            request.fetchLimit = 64; request.fetchOffset = offset
            let works = try modelContext.fetch(request)
            guard !works.isEmpty else { return unavailable }
            for work in works {
                try Task.checkCancellation()
                let previous = work.overviewArchive
                guard var archive = WorkMetadataArchive.read(previous) else { continue }
                let order = WorkDocumentOrganization.read(work.documentOrganization)
                let paths = WorkDocumentStore.legacyImagePaths(archive, indexed: order.order + order.excluded)
                    .filter { archive.documentImages?[$0] == nil }
                guard !paths.isEmpty else { continue }
                let directory = work.mediaDirectory
                let root = directory.isEmpty ? nil : try? WorkFiles.url(for: directory)
                var adopted: [String: ArchivedWorkImage] = [:]
                do {
                    for path in paths.sorted() {
                        try Task.checkCancellation()
                        let source: URL?
                        if ArchiveAssets.contains(directory: directory, path: path) {
                            source = try ArchiveAssets.target(directory: directory, path: path)
                        } else {
                            source = root.flatMap { try? BackupArchive.safeURL(path, in: $0) }
                        }
                        guard let source else { unavailable += 1; continue }
                        do { adopted[path] = try ArchiveAssets.storeWorkImage(owner: work.id, source: source) }
                        catch let error as CocoaError where [.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadInvalidFileName, .fileReadUnknown].contains(error.code) {
                            unavailable += 1
                        }
                    }
                    if !adopted.isEmpty {
                        archive.documentImages = (archive.documentImages ?? [:]).merging(adopted) { original, _ in original }
                        work.overviewArchive = try archive.encoded()
                        try modelContext.save()
                    }
                } catch {
                    work.overviewArchive = previous
                    WorkDocumentStore.discardImages(adopted.values)
                    throw error
                }
            }
            offset += works.count
        }
    }
}
