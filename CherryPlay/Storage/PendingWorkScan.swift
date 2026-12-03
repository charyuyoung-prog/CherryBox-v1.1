import Foundation

/// 待导入区只读取目录和小型作品信息；不解压、移动媒体或写数据库。
nonisolated enum PendingWorkScan {
    struct Entry: Identifiable, Sendable {
        let id: String
        let title: String
        let code: String
        let identity: WorkSalesIdentity?
        var overview: WorkOverview? = nil
        var metadataURL: URL? = nil
        var audioFileCount = 0
        var sourceBinding: String? = nil
        var codeWarning: String? = nil
        var boundPath: String { sourceBinding ?? id }
        var hasCompleteMetadata: Bool {
            overview?.importFallbackTitle == nil && overview?.codeFromFilename != true && !code.isEmpty
        }
    }
    struct Issue: Identifiable, Sendable {
        let id: String
        let message: String
    }
    struct Result: Sendable {
        var entries: [Entry] = []
        var issues: [Issue] = []
    }

    static func inboxURL() throws -> URL {
        let manager = FileManager.default
        let documents = try manager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var inbox = documents.appendingPathComponent("待导入", isDirectory: true)
        if manager.fileExists(atPath: inbox.path) {
            let values = try inbox.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
        } else { try manager.createDirectory(at: inbox, withIntermediateDirectories: true) }
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try inbox.setResourceValues(values)
        return inbox
    }

    static func scan(_ inbox: URL, singleWork: Bool = false, excludingFolders: Set<String> = []) throws -> Result {
        let trace = PerformanceTrace.begin(.pendingScan)
        defer { trace.end() }
        let manager = FileManager.default
        let values = try inbox.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
        let root = inbox.resolvingSymlinksInPath()
        var result = Result()
        var documents: [String: [URL]] = [:]
        var topFolders: [String] = []
        var folders: [String] = []
        var audioPaths: [String] = []
        var filePaths: [String] = []
        var visited = 0
        func relative(_ url: URL) -> String {
            // 系统可能将 /tmp 与 /private/tmp 表示成不同路径；统一父目录，保留链接本身的名字。
            let local = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
            let path = String(local.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return path
        }
        func walk(_ directory: URL, depth: Int) throws {
            try Task.checkCancellation()
            guard depth <= 16 else { result.issues.append(Issue(id: relative(directory), message: "文件夹层级过深，请减少外层目录")); return }
            let children: [URL]
            do { children = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) }
            catch { result.issues.append(Issue(id: relative(directory), message: "目录无法读取：" + error.localizedDescription)); return }
            for url in children.sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                visited += 1
                guard visited <= 100_000 else { throw CocoaError(.fileReadTooLarge) }
                if url.lastPathComponent == "__MACOSX" { continue }
                do {
                    let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard info.isSymbolicLink != true else {
                        result.issues.append(Issue(id: relative(url), message: "符号链接未扫描")); continue
                    }
                    guard url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else { throw CocoaError(.fileReadInvalidFileName) }
                    if excludingFolders.contains(relative(url)) { continue }
                    if info.isDirectory == true {
                        folders.append(relative(url))
                        if depth == 0 { topFolders.append(relative(url)) }
                        try walk(url, depth: depth + 1)
                    } else {
                        let extensionName = url.pathExtension.lowercased()
                        if ["zip", "rar", "7z", "tar", "tgz", "gz", "bz2", "xz", "tbz", "txz"].contains(extensionName) { continue }
                        let path = relative(url)
                        filePaths.append(path)
                        if WorkFiles.playableExtensions.contains(extensionName) { audioPaths.append(path) }
                        if WorkPresentation.isMetadataDocument(url) || (depth == 0 && !singleWork && ["txt", "md"].contains(extensionName)) {
                            documents[relative(directory), default: []].append(url)
                        }
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { result.issues.append(Issue(id: relative(url), message: "未能读取：" + error.localizedDescription)) }
            }
        }
        try walk(root, depth: 0)
        func contains(_ path: String, in folder: String) -> Bool {
            folder.isEmpty || path == folder || path.hasPrefix(folder + "/")
        }
        func name(_ folder: String) -> String {
            folder.isEmpty ? root.lastPathComponent : (folder as NSString).lastPathComponent
        }
        func append(_ original: WorkOverview, folder: String) throws {
            let children = folders.filter { contains($0, in: folder) }.map { ($0 as NSString).lastPathComponent }
            let folderName = name(folder)
            let codes = Set(([folderName] + children).flatMap { ZIPImportPreview.filenameCodes($0) })
            var input = original
            // 多编号只请求确认。目录本身的编号优先于下级目录，资料正文仍优先。
            if (input.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               codes.count > 1,
               let preferred = firstFilenameCode(folderName) {
                let platform = input.fields["销售平台"] ?? input.fields["平台"]
                if platform == nil || platform?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "DLSITE" {
                    input.fields["车牌"] = preferred
                    input.codeFromFilename = true
                }
            }
            var overview = try ZIPImportPreview.resolved(input, sourceName: folderName, folderNames: children)
            if overview.importFallbackTitle != nil {
                overview.importFallbackTitle = folderTitle(folderName)
            }
            let title = overview.importFallbackTitle ?? (overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let code = (overview.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            result.entries.append(Entry(id: folder, title: title, code: code,
                identity: WorkSalesIdentity.resolve(fields: overview.fields, platform: nil), overview: overview,
                audioFileCount: audioPaths.filter { contains($0, in: folder) }.count,
                codeWarning: codes.count > 1
                    ? "发现多个作品编号：" + codes.sorted().joined(separator: "、") + "。继续建档将采用 " + code + "。"
                    : nil))
        }
        for folder in documents.keys.sorted() {
            try Task.checkCancellation()
            let files = documents[folder]!
            if folder.isEmpty && !singleWork {
                for document in files {
                    do {
                        let preview = try WorkMetadataFileImport.read(document)
                        result.entries.append(Entry(id: document.lastPathComponent, title: preview.title,
                            code: preview.code, identity: preview.identity, overview: preview.overview, metadataURL: document))
                    } catch { result.issues.append(Issue(id: document.lastPathComponent, message: error.localizedDescription)) }
                }
                continue
            }
            guard files.count == 1, let document = files.first else {
                result.issues.append(Issue(id: folder, message: "同目录有多份作品信息，请保留一份明确的资料")); continue
            }
            do {
                let info = try document.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      document.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
                      let size = info.fileSize, size <= 2 * 1024 * 1024 else { throw ZIPImportPreviewError.large }
                let handle = try FileHandle(forReadingFrom: document); defer { try? handle.close() }
                let data = try handle.read(upToCount: 2 * 1024 * 1024 + 1) ?? Data()
                guard data.count <= 2 * 1024 * 1024 else { throw ZIPImportPreviewError.large }
                guard let text = String(data: data, encoding: .utf8) else { throw ZIPImportPreviewError.encoding }
                let workRoot = folder.isEmpty ? root : root.appendingPathComponent(folder)
                let overview = WorkPresentation.parseMetadata(text, root: workRoot, document: document)
                try append(overview, folder: folder)
            } catch { result.issues.append(Issue(id: folder, message: error.localizedDescription)) }
        }
        func fallback(_ folder: String) throws {
            try Task.checkCancellation()
            guard !result.issues.contains(where: { contains($0.id, in: folder) }) else { return }
            // 已有资料定义的作品范围不再重复建档；容器里的其他作品分别判断。
            if documents.keys.contains(where: { (!$0.isEmpty || singleWork) && contains(folder, in: $0) }) { return }
            let children = folders.filter { ($0 as NSString).deletingLastPathComponent == folder }
            if documents.keys.contains(where: { contains($0, in: folder) }) || excludingFolders.contains(where: { $0.hasPrefix(folder + "/") }) {
                for child in children { try fallback(child) }
                if audioPaths.contains(where: { ($0 as NSString).deletingLastPathComponent == folder }) {
                    result.issues.append(Issue(id: folder, message: "容器中有多个作品，散放的音频请移入对应作品文件夹"))
                }
                return
            }
            guard filePaths.contains(where: { contains($0, in: folder) }) else {
                result.issues.append(Issue(id: folder, message: "空文件夹，暂无可识别文件")); return
            }
            let codes = Set(([name(folder)] + folders.filter { contains($0, in: folder) }.map { ($0 as NSString).lastPathComponent })
                .flatMap { ZIPImportPreview.filenameCodes($0) })
            if codes.count > 1 {
                if !ZIPImportPreview.filenameCodes(name(folder)).isEmpty || children.isEmpty {
                    // 有外层编号时保留整部媒体，append 会生成可继续建档的提示。
                    try append(WorkOverview(), folder: folder)
                } else {
                    for child in children { try fallback(child) }
                    if audioPaths.contains(where: { ($0 as NSString).deletingLastPathComponent == folder }) {
                        result.issues.append(Issue(id: folder, message: "容器中有多个作品，散放的音频请移入对应作品文件夹"))
                    }
                }
                return
            }
            do { try append(WorkOverview(), folder: folder) }
            catch { result.issues.append(Issue(id: folder, message: error.localizedDescription)) }
        }
        if singleWork { try fallback("") }
        else {
            for folder in topFolders { try fallback(folder) }
            if audioPaths.contains(where: { ($0 as NSString).deletingLastPathComponent.isEmpty }), documents[""] == nil {
                result.issues.append(Issue(id: "", message: "请将散放的音频放在独立作品文件夹中"))
            }
        }
        return result
    }

    private static func firstFilenameCode(_ name: String) -> String? {
        let text = name.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? name
        let regex = try! NSRegularExpression(pattern: "(?i)(?<![A-Z0-9])(?:RJ|BJ)[0-9]{6,8}(?![A-Z0-9])")
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return WorkSalesIdentity.resolve(fields: ["车牌": String(text[range])], platform: nil)?.code
    }

    private static func folderTitle(_ name: String) -> String {
        let parts = name.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let code = parts.first,
              code == code.trimmingCharacters(in: .whitespacesAndNewlines),
              WorkSalesIdentity.resolve(fields: ["车牌": String(code)], platform: nil) != nil else { return name }
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? name : title
    }
}
