import Foundation
import ZIPFoundation

nonisolated struct ZIPImportPreview: Sendable {
    let title: String
    let code: String
    let identity: WorkSalesIdentity?
    var overview = WorkOverview()
    var audioFileCount = 0
    var hasCompleteMetadata: Bool {
        overview.importFallbackTitle == nil && overview.codeFromFilename != true && !code.isEmpty
    }

    /// 只补缺失项，原始标题／车牌优先；临时名称不写入官方标题。
    static func resolved(_ original: WorkOverview, sourceName: String, folderNames: [String] = []) throws -> WorkOverview {
        var result = original
        let code = (result.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if code.isEmpty {
            let declared = result.fields["销售平台"] ?? result.fields["平台"]
            if declared == nil || declared?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "DLSITE" {
                let outer = filenameCodes(sourceName)
                let codes = outer.isEmpty ? Set(folderNames.flatMap { filenameCodes($0) }) : outer
                guard codes.count <= 1 else { throw ZIPImportPreviewError.ambiguous }
                if let inferred = codes.first {
                    result.fields["车牌"] = inferred
                    result.codeFromFilename = true
                }
            }
        }
        if (result.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let code = (result.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
            result.importFallbackTitle = !code.isEmpty ? code : (name.isEmpty ? "未命名作品" : name)
        }
        return result
    }

    static func filenameCodes(_ name: String) -> Set<String> {
        let text = name.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? name
        let regex = try! NSRegularExpression(pattern: "(?i)(?<![A-Z0-9])(?:RJ|BJ)[0-9]{6,8}(?![A-Z0-9])")
        return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let range = Range($0.range, in: text) else { return nil }
            return WorkSalesIdentity.resolve(fields: ["车牌": String(text[range])], platform: nil)?.code
        })
    }

    func validatedOverview(_ original: WorkOverview) throws -> WorkOverview {
        var result = original
        // 正式解压后再次核对预览所读的原文，不能把变化后的资料静默导入。
        let originalFields = overview.fields.filter { !(overview.codeFromFilename == true && $0.key == "车牌") }
        var liveFields = result.fields
        if overview.codeFromFilename == true, (liveFields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { liveFields.removeValue(forKey: "车牌") }
        guard liveFields == originalFields, result.synopsis == overview.synopsis,
              result.characters == overview.characters else { throw ZIPImportPreviewError.changed }
        if overview.codeFromFilename == true { result.fields["车牌"] = code; result.codeFromFilename = true }
        result.importFallbackTitle = overview.importFallbackTitle
        return result
    }

    /// 只解码一个有界文字条目；媒体条目不复制、不解压。
    static func read(_ source: URL) throws -> Self {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let expected = try ZIPImporter.entryCount(in: source)
        let archive = try Archive(url: source, accessMode: .read)
        let entries = Array(archive)
        guard entries.count == expected else { throw ZIPImportError.incomplete }
        var paths = Set<String>()
        for entry in entries {
            try Task.checkCancellation()
            let path = ZIPImporter.path(for: entry)
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
                  !path.contains("\0"), !parts.contains(".."), !parts.contains("."), entry.type != .symlink,
                  paths.insert(path.lowercased().precomposedStringWithCanonicalMapping).inserted else {
                throw ZIPImportError.unsafePath
            }
        }
        let documents = entries.filter {
            $0.type == .file && !ZIPImporter.path(for: $0).split(separator: "/").contains("__MACOSX") &&
            WorkPresentation.isMetadataDocument(URL(fileURLWithPath: ZIPImporter.path(for: $0)))
        }
        guard documents.count <= 1 else { throw ZIPImportPreviewError.ambiguous }
        var original = WorkOverview()
        if let document = documents.first {
            let limit = 2 * 1024 * 1024
            guard document.uncompressedSize <= UInt64(limit) else { throw ZIPImportPreviewError.large }
            var data = Data()
            let crc = try archive.extract(document, bufferSize: 64 * 1024) { chunk in
                try Task.checkCancellation()
                guard data.count + chunk.count <= limit else { throw ZIPImportPreviewError.large }
                data.append(chunk)
            }
            guard data.count == document.uncompressedSize, crc == document.checksum else { throw ZIPImportError.checksum }
            guard let text = String(data: data, encoding: .utf8) else { throw ZIPImportPreviewError.encoding }
            let root = URL(fileURLWithPath: "/CherryPlayImportPreview", isDirectory: true)
            original = WorkPresentation.parseMetadata(text, root: root, document: root.appendingPathComponent(ZIPImporter.path(for: document)))
        }
        let files = entries.filter { $0.type == .file && !ZIPImporter.path(for: $0).split(separator: "/").contains(where: { $0 == "__MACOSX" || $0.hasPrefix(".") }) }
        let folders = Set(files.flatMap { ZIPImporter.path(for: $0).split(separator: "/").dropLast().map(String.init) })
        // 缺资料时不把明显包含多部作品的包混成一部。
        if original.fields.isEmpty, Set(folders.flatMap { filenameCodes($0) }).count > 1 { throw ZIPImportPreviewError.ambiguous }
        let overview = try resolved(original, sourceName: source.deletingPathExtension().lastPathComponent, folderNames: Array(folders))
        let title = overview.importFallbackTitle ?? (overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let code = (overview.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(title: title, code: code,
                    identity: WorkSalesIdentity.resolve(fields: overview.fields, platform: nil), overview: overview,
                    audioFileCount: files.filter { WorkFiles.playableExtensions.contains(URL(fileURLWithPath: ZIPImporter.path(for: $0)).pathExtension.lowercased()) }.count)
    }
}

nonisolated enum ZIPImportPreviewError: LocalizedError {
    case ambiguous, large, encoding, changed, missingMetadata, incompleteMetadata, noPlayableAudio
    var errorDescription: String? {
        switch self {
        case .missingMetadata: "未找到作品信息 MD/TXT，请补齐作品信息后再导入。"
        case .incompleteMetadata: "作品信息未填写标题或车牌，请补齐后再导入。不会从 ZIP 文件名推测资料。"
        case .ambiguous: "压缩包包含多份作品信息或多个作品编码，请分别选择单部作品的 ZIP。"
        case .noPlayableAudio: "包内没有可读取的音频。可开启「这次只建档，不导入媒体」保存档案，原压缩包保留。"
        case .large: "作品信息文件超过 2 MB，无法预览。媒体文件不受这个文字大小限制影响。"
        case .encoding: "作品信息文件不是 UTF-8 文本，无法识别车牌。"
        case .changed: "导入资料与预览不一致，请重新选择文件。"
        }
    }
}
