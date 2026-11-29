import Foundation
import SwiftData

/// 仅准备旧头像明确采用的原图；不扫描作品图片、不改裁剪或来源身份。
nonisolated enum PickPhotoArchiveStore {
    struct Prepared: Sendable {
        var photo: PickPhoto
        var created: String?
        var unavailable = false
        func discard() {
            if let created, let file = try? ArchiveAssets.portrait(created) { try? FileManager.default.removeItem(at: file) }
        }
    }
    static func prepare(_ photo: PickPhoto, directory: String) throws -> Prepared {
        try Task.checkCancellation()
        guard photo.valid else { throw PickProfileError.invalidPortrait }
        var result = Prepared(photo: photo)
        guard photo.assetFilename == nil else { return result }
        guard !directory.isEmpty else { result.unavailable = true; return result }
        let source: URL
        if ArchiveAssets.contains(directory: directory, path: photo.path) {
            source = try ArchiveAssets.target(directory: directory, path: photo.path)
        } else {
            let visible = try WorkFiles.sourceFileURL(for: photo.path, in: WorkFiles.url(for: directory))
            let old = try WorkFiles.sourceFileURL(for: photo.path, in: WorkFiles.privateLibraryLocation().appendingPathComponent(directory))
            source = FileManager.default.fileExists(atPath: visible.path) ? visible : old
        }
        let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true else { result.unavailable = true; return result }
        let filename = try ArchiveAssets.storePortrait(source: source)
        result.created = filename; result.photo.assetFilename = filename
        return result
    }
}

/// 启动准备期间在独立context逐批运行，只查询旧头像所指的那部作品。
@ModelActor actor PickPhotoArchiveMigration {
    struct Report: Sendable {
        var converted = 0
        var retained = 0
        var unavailable = 0
    }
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
                guard let previous = profile.customPhoto else { continue }
                if PickBuiltinPhoto.read(previous) != nil { continue }
                guard let photo = PickPhoto.read(previous) else { report.unavailable += 1; continue }
                if photo.assetFilename != nil { report.retained += 1; continue }
                let id = photo.workID
                let work = try modelContext.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first
                guard let work else { report.unavailable += 1; continue }
                let prepared: PickPhotoArchiveStore.Prepared
                let imageDirectory = WorkMetadataArchive.read(work.overviewArchive)?.legacyImageDirectory ?? work.mediaDirectory
                do { prepared = try PickPhotoArchiveStore.prepare(photo, directory: imageDirectory) }
                catch let error as CocoaError where [CocoaError.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadInvalidFileName, .fileReadUnknown].contains(error.code) {
                    report.unavailable += 1; continue
                }
                guard !prepared.unavailable else { report.unavailable += 1; continue }
                guard prepared.created != nil else { continue }
                do {
                    profile.customPhoto = try JSONEncoder().encode(prepared.photo)
                    try modelContext.save()
                    report.converted += 1
                } catch {
                    profile.customPhoto = previous; prepared.discard()
                    throw error
                }
            }
            offset += profiles.count
        }
    }
}
