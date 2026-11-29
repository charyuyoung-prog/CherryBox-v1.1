import Foundation

/// 复用正式导入的 ZIP 校验，仅解压到独立临时目录，不创建新作品。
nonisolated struct WorkRelinkZIP: Sendable {
    let directory: URL
    let source: URL
    let preview: ZIPImportPreview

    static func prepare(_ url: URL) throws -> Self {
        let preview = try ZIPImportPreview.read(url)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CherryPlayRelinkZIP-" + UUID().uuidString, isDirectory: true)
        var retained = false
        defer { if !retained { try? FileManager.default.removeItem(at: directory) } }
        let imported = try ZIPImporter.run(source: url, library: directory) { _, _ in }
        let root = directory.appendingPathComponent(imported.mediaDirectory, isDirectory: true)
        let usage = try WorkMediaUsage.scan(root: root)
        let documents = usage.files.filter {
            !$0.path.split(separator: "/").contains("__MACOSX") &&
            WorkPresentation.isMetadataDocument(root.appendingPathComponent($0.path))
        }
        let parents = Set(documents.map {
            root.appendingPathComponent($0.path).deletingLastPathComponent().standardizedFileURL
        })
        let source: URL
        if parents.isEmpty {
            let scan = try PendingWorkScan.scan(root, singleWork: true)
            guard scan.issues.isEmpty, scan.entries.count == 1, scan.entries.first?.id.isEmpty == true else { throw WorkRelinkZIPError.ambiguous }
            source = root
        } else if parents.count == 1, let parent = parents.first { source = parent }
        else { throw WorkRelinkZIPError.ambiguous }
        guard
              usage.files.filter(\.isPlayableTrack).allSatisfy({
                  root.appendingPathComponent($0.path).standardizedFileURL.path.hasPrefix(source.path + "/")
              }) else { throw WorkRelinkZIPError.ambiguous }
        try Task.checkCancellation()
        retained = true
        return Self(directory: directory, source: source, preview: preview)
    }

    func discard() { try? FileManager.default.removeItem(at: directory) }
}

nonisolated enum WorkRelinkZIPError: LocalizedError {
    case ambiguous
    var errorDescription: String? {
        "请选择单部作品的 ZIP。缺资料来源需要明确确认目标档案；多个作品或多个资料目录不能作为同一来源。"
    }
}

nonisolated struct WorkRelinkInput: Sendable {
    let review: WorkRelinkReview
    let source: URL
    let zip: WorkRelinkZIP?
}
