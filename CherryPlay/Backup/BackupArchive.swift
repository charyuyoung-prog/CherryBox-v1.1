import Foundation
import CryptoKit
import ZIPFoundation

nonisolated struct PreparedBackup: Sendable {
    let manifest: BackupManifest
    let directory: URL
}
nonisolated enum BackupArchive {
    static let indexLimit = 32 * 1024 * 1024
    static let reserve: Int64 = 64 * 1024 * 1024

    static func safeURL(_ path: String, in root: URL) throws -> URL {
        guard BackupManifest.safePath(path) else { throw BackupError.unsafePath }
        let target = root.appendingPathComponent(path).standardizedFileURL
        var componentURL = root
        for component in path.split(separator: "/") {
            componentURL.appendPathComponent(String(component))
            do {
                let values = try componentURL.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { throw BackupError.unsafePath }
            } catch CocoaError.fileReadNoSuchFile { continue }
        }
        // 新目录还不存在时，从最近的现有父目录取得系统规范路径，避免路径别名误报。
        func canonicalPath(_ url: URL) throws -> String {
            do {
                if let value = try url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath { return value }
            } catch CocoaError.fileReadNoSuchFile {
                let parent = url.deletingLastPathComponent()
                guard parent.path != url.path else { throw BackupError.unsafePath }
                return try canonicalPath(parent) + "/" + url.lastPathComponent
            }
            throw BackupError.unsafePath
        }
        guard try canonicalPath(target) == canonicalPath(root) + "/" + path else { throw BackupError.unsafePath }
        return target
    }
    static func requireSpace(_ bytes: Int64, at root: URL) throws {
        guard bytes >= 0, bytes <= Int64.max - reserve else { throw BackupError.space }
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: root.path)
        if let free = attributes[.systemFreeSize] as? NSNumber, free.int64Value < bytes + reserve { throw BackupError.space }
    }
    static func checkedSum(_ sizes: [Int64]) throws -> Int64 {
        try sizes.reduce(0) { total, size in
            let (sum, overflow) = total.addingReportingOverflow(size)
            guard size >= 0, !overflow else { throw BackupError.invalid }
            return sum
        }
    }
    static func check(_ progress: Progress) throws {
        try Task.checkCancellation()
        if progress.isCancelled { throw CancellationError() }
    }
    static func makeTaskDirectory(in root: URL) throws -> URL {
        let url = root.appendingPathComponent("BackupTasks/" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var excluded = url; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        return url
    }

    static func export(_ snapshot: BackupManifest, library: URL, directory: URL, progress: Progress,
                       update: @Sendable (String, Double) -> Void) throws -> URL {
        var manifest = snapshot
        var sources: [String: URL] = [:]
        let legacyPortraits = Dictionary(grouping: (manifest.pickProfiles ?? []).compactMap {
            PickPhoto.read($0.customPhoto)
        }.filter { $0.assetFilename == nil }, by: \.workID)
        for index in manifest.works.indices {
            try check(progress)
            let work = manifest.works[index]
            if work.mediaDirectory.isEmpty { continue }
            let savedArchive = WorkMetadataArchive.read(work.overviewArchive)
            let imageDirectory = savedArchive?.legacyImageDirectory ?? work.mediaDirectory
            if var portable = savedArchive {
                portable.legacyImageDirectory = nil
                if portable.defaultCoverPath == nil { portable.defaultCoverPath = try ArchiveAssets.cover(directory: imageDirectory) }
                manifest.works[index].overviewArchive = try portable.encoded()
            }
            let portraits = Set((legacyPortraits[work.id] ?? []).map(\.path))
            let otherImages = portraits.union((savedArchive?.imagePaths ?? [:]).values)
                .union([savedArchive?.defaultCoverPath].compactMap { $0 })
            let independentlySaved = manifest.version == 4
                ? Set((savedArchive?.documentImages ?? [:]).keys).subtracting(otherImages) : []
            if manifest.version == 4, !BackupManifest.mediaPath(work.mediaDirectory) {
                // 新目录只读取仍以相对路径保存的旧档案图，不扫描源文件夹中的图库。
                var paths = portraits
                if savedArchive?.legacyImageDirectory != nil { paths.formUnion(try ArchiveAssets.paths(directory: imageDirectory)) }
                if let archive = savedArchive {
                    if archive.coverImage == nil, let cover = archive.defaultCoverPath { paths.insert(cover) }
                    for (key, path) in archive.imagePaths ?? [:]
                        where (key == "cover" ? archive.coverImage : archive.roleImages?[key]) == nil {
                        paths.insert(path)
                    }
                    let organization = WorkDocumentOrganization.read(work.documentOrganization)
                    paths.formUnion(WorkDocumentStore.legacyImagePaths(archive, indexed: organization.order + organization.excluded))
                }
                paths.subtract(independentlySaved)
                if !paths.isEmpty {
                    for path in paths.sorted() {
                        try check(progress)
                        let file: URL
                        if let saved = ArchiveAssets.legacyImage(directory: savedArchive?.legacyImageDirectory, path: path) {
                            file = saved
                        } else {
                            file = try safeURL(path, in: WorkFiles.scanURL(for: work.mediaDirectory))
                        }
                        let item = BackupFile(workID: work.id, path: path, size: try imageSize(file), sha256: String(repeating: "0", count: 64))
                        manifest.files.append(item); sources[item.archivePath] = file
                    }
                }
                continue
            }
            guard BackupManifest.mediaPath(work.mediaDirectory) else { throw BackupError.unsafePath }
            let root = try safeURL(work.mediaDirectory, in: library).resolvingSymlinksInPath()
            // 档案图来自独立持久副本；媒体目录整体缺失时仍可导出轻量档案。
            var collected = Set<String>()
            if FileManager.default.fileExists(atPath: root.path) {
                let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else { throw BackupError.incomplete }
                var walkError: Error?
                guard let enumerator = FileManager.default.enumerator(at: root,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey],
                    errorHandler: { _, error in walkError = error; return false }) else { throw BackupError.incomplete }
                for case let file as URL in enumerator {
                    try check(progress)
                    let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                    let path = String(file.path.dropFirst(root.path.count + 1))
                    guard BackupManifest.safePath(path), values.isSymbolicLink != true else { throw BackupError.unsafePath }
                    if values.isDirectory == true { if !manifest.isLightweight { manifest.works[index].directories.append(path) }; continue }
                    guard values.isRegularFile == true else { throw BackupError.unsafePath }
                    let image = ArchiveAssets.imageExtensions.contains(file.pathExtension.lowercased())
                    if manifest.isLightweight && (!image || independentlySaved.contains(path)) { continue }
                    let source = image ? ArchiveAssets.legacyImage(directory: imageDirectory, path: path) ?? file : file
                    let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    guard let size else { throw BackupError.incomplete }
                    let item = BackupFile(workID: work.id, path: path, size: Int64(size), sha256: String(repeating: "0", count: 64))
                    manifest.files.append(item); sources[item.archivePath] = source; collected.insert(path)
                }
                if let walkError { throw walkError }
            }
            for path in try ArchiveAssets.paths(directory: imageDirectory) where !collected.contains(path) && !independentlySaved.contains(path) {
                let source = try ArchiveAssets.target(directory: imageDirectory, path: path)
                let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else { throw BackupError.incomplete }
                let item = BackupFile(workID: work.id, path: path, size: Int64(size), sha256: String(repeating: "0", count: 64))
                manifest.files.append(item); sources[item.archivePath] = source
            }
            manifest.works[index].directories.sort()
        }
        manifest.files.sort { $0.archivePath < $1.archivePath }
        manifest.greetingImages = try Set(HomeGreetingPreferences.allEntries(in: manifest.preferences.strings).compactMap { $0.image?.filename }).sorted().map { filename in
            let file = try ArchiveAssets.greeting(filename)
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize else { throw BackupError.incomplete }
            let item = BackupGreetingImage(filename: filename, size: Int64(size), sha256: String(repeating: "0", count: 64))
            sources[item.archivePath] = file
            return item
        }
        if manifest.version == 4 {
            manifest.archiveImages = try manifest.adoptedImagePaths().sorted().map { path in
                try check(progress)
                let file = try safeURL(path, in: ArchiveAssets.root())
                let item = BackupArchiveImage(path: path, size: try imageSize(file), sha256: String(repeating: "0", count: 64))
                sources[item.archivePath] = file
                return item
            }
        }
        try manifest.validate()
        let estimatedIndex = try BackupManifest.encoder().encode(manifest)
        guard estimatedIndex.count <= indexLimit else { throw BackupError.invalid }
        let total = try checkedSum(manifest.payloads.map(\.size))
        let overhead = try checkedSum(manifest.payloads.map { Int64($0.archivePath.utf8.count * 2 + 256) })
        try requireSpace(try checkedSum([total, overhead, Int64(estimatedIndex.count)]), at: library)
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"; formatter.locale = Locale(identifier: "en_US_POSIX")
        let output = directory.appendingPathComponent("CherryBox-Backup-\(formatter.string(from: Date())).zip")
        let archive = try Archive(url: output, accessMode: .create)
        var completed: Int64 = 0
        let payloads = manifest.payloads
        for index in payloads.indices {
            try check(progress)
            let file = payloads[index]
            guard let source = sources[file.archivePath] else { throw BackupError.incomplete }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            var digest = SHA256(); var read: Int64 = 0; var lastReport = Date.distantPast
            update("正在备份：\(source.lastPathComponent)", Double(completed) / Double(max(total, 1)))
            try archive.addEntry(with: file.archivePath, type: .file, uncompressedSize: file.size,
                                 compressionMethod: .none, bufferSize: 1024 * 1024, progress: progress) { position, count in
                try check(progress)
                guard position == read else { throw BackupError.incomplete }
                let data = try input.read(upToCount: count) ?? Data()
                guard data.count == count else { throw BackupError.incomplete }
                digest.update(data: data); read += Int64(data.count)
                if Date().timeIntervalSince(lastReport) >= 0.1 {
                    lastReport = Date()
                    update("正在备份：\(source.lastPathComponent)", Double(completed + read) / Double(max(total, 1)))
                }
                return data
            }
            guard read == file.size, try input.read(upToCount: 1)?.isEmpty != false else { throw BackupError.incomplete }
            let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
            if index < manifest.files.count { manifest.files[index].sha256 = hash }
            else if index < manifest.files.count + (manifest.greetingImages?.count ?? 0) {
                manifest.greetingImages?[index - manifest.files.count].sha256 = hash
            } else {
                manifest.archiveImages?[index - manifest.files.count - (manifest.greetingImages?.count ?? 0)].sha256 = hash
            }
            completed += read
        }
        try check(progress)
        let index = try BackupManifest.encoder().encode(manifest)
        try archive.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(index.count),
                             compressionMethod: .none, progress: progress) { position, count in
            try check(progress)
            return index.subdata(in: Int(position)..<(Int(position) + count))
        }
        update("备份文件已生成", 1)
        return output
    }

    private static func imageSize(_ url: URL) throws -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size > 0 else {
            throw BackupError.incomplete
        }
        return Int64(size)
    }

    /// 只迁回记录时只读档案索引，不复制、解压、升级或恢复旧图片和媒体。
    /// 校验索引的体积、CRC 和资料关系；不宣称校验了不使用的附件内容。
    static func readRecordManifest(_ source: URL) throws -> BackupManifest {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let archive = try Archive(url: source, accessMode: .read)
        let indexes = archive.filter { $0.path == "manifest.json" }
        guard indexes.count == 1, let index = indexes.first, index.type == .file,
              index.uncompressedSize <= UInt64(indexLimit) else { throw BackupError.invalid }
        var data = Data()
        let crc = try archive.extract(index, bufferSize: 1024 * 1024) { chunk in
            try Task.checkCancellation()
            guard data.count + chunk.count <= indexLimit else { throw BackupError.invalid }
            data.append(chunk)
        }
        guard crc == index.checksum, UInt64(data.count) == index.uncompressedSize else { throw BackupError.incomplete }
        let manifest: BackupManifest
        do { manifest = try BackupManifest.decoder().decode(BackupManifest.self, from: data) }
        catch { throw BackupError.invalid }
        try manifest.validate()
        return manifest
    }

    static func prepare(_ source: URL, library: URL, directory: URL, progress: Progress,
                        update: @Sendable (String, Double) -> Void) throws -> PreparedBackup {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try requireSpace(Int64(size), at: library)
        let copy = directory.appendingPathComponent("source.zip")
        guard FileManager.default.createFile(atPath: copy.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: copy)
        do {
            defer { try? input.close(); try? output.close() }
            var copied: Int64 = 0; var lastReport = Date.distantPast
            while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
                try check(progress); try output.write(contentsOf: data); copied += Int64(data.count)
                if Date().timeIntervalSince(lastReport) >= 0.1 {
                    lastReport = Date()
                    update("正在读取备份", 0.15 * Double(copied) / Double(max(size, 1)))
                }
            }
        }
        try check(progress)
        let archive = try Archive(url: copy, accessMode: .read)
        let entries = Array(archive)
        guard let index = entries.first(where: { $0.path == "manifest.json" }), index.type == .file,
              index.uncompressedSize <= UInt64(indexLimit) else { throw BackupError.invalid }
        var indexData = Data()
        let crc = try archive.extract(index, bufferSize: 1024 * 1024, progress: progress) { data in
            try check(progress)
            guard indexData.count + data.count <= indexLimit else { throw BackupError.invalid }
            indexData.append(data)
        }
        guard crc == index.checksum, UInt64(indexData.count) == index.uncompressedSize else { throw BackupError.incomplete }
        let manifest: BackupManifest
        do { manifest = try BackupManifest.decoder().decode(BackupManifest.self, from: indexData) }
        catch { throw BackupError.invalid }
        try manifest.validate()
        let expected = Dictionary(uniqueKeysWithValues: manifest.payloads.map { ($0.archivePath, $0) })
        var seen = Set<String>()
        for entry in entries {
            guard entry.type == .file, seen.insert(BackupManifest.canonical(entry.path)).inserted,
                  entry.path == "manifest.json" || expected[entry.path] != nil else { throw BackupError.unsafePath }
        }
        guard entries.count == manifest.payloads.count + 1 else { throw BackupError.incomplete }
        let total = try checkedSum(manifest.payloads.map(\.size)); try requireSpace(total, at: library)
        var completed: Int64 = 0
        for entry in entries where entry.path != "manifest.json" {
            try check(progress)
            guard let expected = expected[entry.path], UInt64(expected.size) == entry.uncompressedSize else { throw BackupError.incomplete }
            let target = try safeURL(entry.path, in: directory)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var digest = SHA256(); var written: Int64 = 0; var lastReport = Date.distantPast
            let crc = try archive.extract(entry, bufferSize: 1024 * 1024, progress: progress) { data in
                try check(progress); written += Int64(data.count)
                guard written <= expected.size else { throw BackupError.incomplete }
                digest.update(data: data); try output.write(contentsOf: data)
                if Date().timeIntervalSince(lastReport) >= 0.1 {
                    lastReport = Date()
                    update("正在校验：\(target.lastPathComponent)", 0.15 + 0.85 * Double(completed + written) / Double(max(total, 1)))
                }
            }
            let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
            guard written == expected.size, crc == entry.checksum, hash == expected.sha256 else { throw BackupError.incomplete }
            completed += written
        }
        try check(progress)
        update("备份校验完成", 1)
        return try preparedWithDocumentImages(manifest, directory: directory, progress: progress)
    }

    /// 旧包的图文图片从已校验的暂存文件升级，预览前不写入正式档案区。
    private static func preparedWithDocumentImages(_ manifest: BackupManifest, directory: URL, progress: Progress) throws -> PreparedBackup {
        guard manifest.isLightweight else { return PreparedBackup(manifest: manifest, directory: directory) }
        var converted = manifest
        let workFiles = Dictionary(grouping: manifest.files, by: \.workID)
        let legacyPortraits = Dictionary(grouping: (manifest.pickProfiles ?? []).compactMap {
            PickPhoto.read($0.customPhoto)
        }.filter { $0.assetFilename == nil }, by: \.workID)
        var obsoleteEntries = Set<String>()
        for index in converted.works.indices {
            try check(progress)
            let work = converted.works[index]
            guard var archive = WorkMetadataArchive.read(work.overviewArchive) else { continue }
            let files = workFiles[work.id] ?? []
            let images = WorkDocumentStore.legacyImagePaths(archive, indexed: files.map(\.path))
            let stillNeeded = Set((archive.imagePaths ?? [:]).values)
                .union([archive.defaultCoverPath].compactMap { $0 })
                .union((legacyPortraits[work.id] ?? []).map(\.path))
            var changed = false
            for file in files where images.contains(file.path) {
                try check(progress)
                if archive.documentImages?[file.path] == nil {
                    let ext = URL(fileURLWithPath: file.path).pathExtension.lowercased()
                    // 同一个旧包重复预览或恢复时，仍使用同一份图片身份。
                    let digest = Array(SHA256.hash(data: Data((file.path + "\0" + file.sha256).utf8)).prefix(16))
                    let imageID = UUID(uuid: (digest[0], digest[1], digest[2], digest[3],
                                              digest[4], digest[5], digest[6], digest[7],
                                              digest[8], digest[9], digest[10], digest[11],
                                              digest[12], digest[13], digest[14], digest[15]))
                    let image = ArchivedWorkImage(owner: work.id, filename: imageID.uuidString + "." + ext)
                    let payload = BackupArchiveImage(path: "Works/\(work.id.uuidString)/Images/\(image.filename)", size: file.size, sha256: file.sha256)
                    let source = try safeURL(file.archivePath, in: directory)
                    let target = try safeURL(payload.archivePath, in: directory)
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if stillNeeded.contains(file.path) { try FileManager.default.copyItem(at: source, to: target) }
                    else { try FileManager.default.moveItem(at: source, to: target) }
                    var references = archive.documentImages ?? [:]
                    references[file.path] = image
                    archive.documentImages = references
                    if converted.archiveImages == nil { converted.archiveImages = [] }
                    converted.archiveImages?.append(payload)
                    changed = true
                }
                if !stillNeeded.contains(file.path) { obsoleteEntries.insert(file.archivePath) }
            }
            if changed { converted.works[index].overviewArchive = try archive.encoded() }
        }
        if converted.archiveImages?.count != manifest.archiveImages?.count || !obsoleteEntries.isEmpty {
            converted.version = 4
            converted.files.removeAll { obsoleteEntries.contains($0.archivePath) }
            try converted.validate()
        }
        return PreparedBackup(manifest: converted, directory: directory)
    }
}
