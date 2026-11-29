import Foundation

/// 只读取有界的标准文字资料，不扫描或复制同目录媒体。
nonisolated enum WorkMetadataFileImport {
    enum ReadError: LocalizedError {
        case format, empty, file, codes
        var errorDescription: String? {
            switch self {
            case .format: "未识别到作品信息章节，请选择包含「## 基本信息」等章节的 TXT 或 MD。"
            case .empty: "文件中只有空章节或空字段，没有可建立档案的作品资料。请填写标题、车牌、简介等内容后重新选择。"
            case .file: "请选择一份普通的作品信息 TXT 或 MD 文件，不能使用文件夹或符号链接。"
            case .codes: "文件名包含多个作品编码，请填写资料中的车牌或使用单一编码的文件名。"
            }
        }
    }

    static func read(_ source: URL) throws -> ZIPImportPreview {
        try Task.checkCancellation()
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              ["txt", "md"].contains(source.pathExtension.lowercased()) else { throw ReadError.file }
        guard let size = info.fileSize, size <= 2 * 1024 * 1024 else { throw ZIPImportPreviewError.large }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 2 * 1024 * 1024 + 1) ?? Data()
        guard data.count <= 2 * 1024 * 1024 else { throw ZIPImportPreviewError.large }
        guard let text = String(data: data, encoding: .utf8) else { throw ZIPImportPreviewError.encoding }
        let headings = Set(text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        guard !headings.isDisjoint(with: ["## 基本信息", "【基本信息】", "## 剧情简介", "【剧情简介】", "## 角色介绍", "【角色介绍】", "## 角色", "【角色】"]) else {
            throw ReadError.format
        }
        let document = source.resolvingSymlinksInPath()
        let parsed = WorkPresentation.parseMetadata(text.replacingOccurrences(of: "\u{FEFF}", with: ""),
            root: document.deletingLastPathComponent(), document: document)
        guard parsed.fields.values.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                || !parsed.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !parsed.characters.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !parsed.trackTags.isEmpty else { throw ReadError.empty }
        let overview: WorkOverview
        do { overview = try ZIPImportPreview.resolved(parsed, sourceName: source.deletingPathExtension().lastPathComponent) }
        catch ZIPImportPreviewError.ambiguous { throw ReadError.codes }
        let title = overview.importFallbackTitle ?? (overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let code = (overview.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        return ZIPImportPreview(title: title, code: code,
            identity: WorkSalesIdentity.resolve(fields: overview.fields, platform: nil), overview: overview)
    }
}
