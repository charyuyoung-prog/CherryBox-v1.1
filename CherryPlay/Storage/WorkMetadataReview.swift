import Foundation

nonisolated struct WorkMetadataChange: Identifiable, Sendable {
    var id: String { label }
    let label: String
    let previous: String
    let proposed: String
}

/// 只读比较新版源资料与当前资料；不写文件、模型或角色关联。
nonisolated struct WorkMetadataReview: Sendable {
    let filename: String
    let workID: UUID
    let changes: [WorkMetadataChange]
    let oldRoles: [PickEntry]
    let newRoles: [PickEntry]
    let oldCVs: [String]
    let newCVs: [String]
    let oldSourceCVs: [String]
    let newSourceCVs: [String]
    let warnings: [String]
    let current: WorkOverview
    let proposed: WorkOverview

    static func read(_ url: URL, current: WorkOverview, workID: UUID,
                     customCV: String?, aliases: Data?, roleCVs: Data? = nil, trackPaths: [String] = []) throws -> Self {
        guard ["md", "txt"].contains(url.pathExtension.lowercased()) else { throw WorkMetadataReviewError.unsupported }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw WorkMetadataReviewError.unsupported }
        guard let size = values.fileSize, size <= 2 * 1024 * 1024 else { throw WorkMetadataReviewError.tooLarge }
        // 有界读取，避免文件在检查大小后被替换成超大文件。
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 2 * 1024 * 1024 + 1) ?? Data()
        guard data.count <= 2 * 1024 * 1024 else { throw WorkMetadataReviewError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw WorkMetadataReviewError.encoding }
        let proposed = WorkPresentation.parseMetadata(text, root: url.deletingLastPathComponent(), document: url)
        guard !proposed.fields.isEmpty || !proposed.synopsis.isEmpty || !proposed.characters.isEmpty else {
            throw WorkMetadataReviewError.empty
        }
        return compare(current: current, proposed: proposed, filename: url.lastPathComponent,
                       workID: workID, customCV: customCV, aliases: aliases, roleCVs: roleCVs, trackPaths: trackPaths)
    }

    static func compare(current: WorkOverview, proposed: WorkOverview, filename: String,
                        workID: UUID, customCV: String?, aliases: Data?, roleCVs: Data? = nil, trackPaths: [String] = []) -> Self {
        var proposed = proposed
        // 模板省略旧系列字段。保留旧值供现有角色档案查找。
        proposed.fields = proposed.fields.filter { !WorkInfoEditing.isLegacySeriesField($0.key) }
            .merging(current.fields.filter { WorkInfoEditing.isLegacySeriesField($0.key) }) { _, existing in existing }
        proposed.roleAliases = current.roleAliases
        proposed.sourceNameAliases = current.sourceNameAliases
        proposed.imagePaths = current.imagePaths
        // 外部文字文件的根目录不同，先取安全相对路径，再映射到当前作品目录。
        let incomingTags = WorkMetadataArchive(proposed).trackTags ?? [:]
        let originalTags = WorkMetadataArchive(current).trackTags ?? [:]
        let knownPaths = Set((trackPaths + (current.mediaFiles ?? []) + Array(originalTags.keys))
            .filter { BackupManifest.safePath($0) && WorkFiles.playableExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .map { $0.precomposedStringWithCanonicalMapping })
        var unmatched: [String] = []
        proposed.trackTags = current.trackTags
        if let root = current.mediaRoot {
            for (path, tags) in incomingTags.sorted(by: { $0.key < $1.key }) where !tags.isEmpty {
                let normalized = path.precomposedStringWithCanonicalMapping
                guard BackupManifest.safePath(path), knownPaths.contains(normalized) else {
                    unmatched.append(path); continue
                }
                let key = root.appendingPathComponent(path).path.precomposedStringWithCanonicalMapping
                proposed.trackTags[key] = tags
            }
        }
        proposed.trackEdits = current.trackEdits
        proposed.mediaRoot = current.mediaRoot
        proposed.mediaFiles = current.mediaFiles
        proposed.mediaAudioDurations = current.mediaAudioDurations
        var changes = Set(current.fields.keys).union(proposed.fields.keys).sorted().compactMap { key -> WorkMetadataChange? in
            let old = current.fields[key] ?? "", new = proposed.fields[key] ?? ""
            return old == new ? nil : WorkMetadataChange(label: "基本信息 · " + key, previous: old, proposed: new)
        }
        for (label, old, new) in [("剧情简介", current.synopsis, proposed.synopsis), ("角色介绍", current.characters, proposed.characters)] where old != new {
            changes.append(WorkMetadataChange(label: label, previous: old, proposed: new))
        }
        let updatedTags = WorkMetadataArchive(proposed).trackTags ?? [:]
        for path in updatedTags.keys.sorted() {
            let old = originalTags[path] ?? [], new = updatedTags[path] ?? []
            if old != new {
                changes.append(WorkMetadataChange(label: "音轨内容要素 · " + path,
                                                  previous: old.joined(separator: "／"), proposed: new.joined(separator: "／")))
            }
        }
        let oldRoles = PickCatalog.build([PickSource(id: workID, overview: current, customCV: customCV, customCVAliases: aliases, customRoleCVs: roleCVs)])
        let newRoles = PickCatalog.build([PickSource(id: workID, overview: proposed, customCV: customCV, customCVAliases: aliases, customRoleCVs: roleCVs)])
        var warnings: [String] = []
        if !unmatched.isEmpty {
            warnings.append("以下音轨路径未匹配当前作品，内容要素不会更新：" + unmatched.joined(separator: "、"))
        }
        if !incomingTags.isEmpty && current.trackEdits.values.contains(where: { $0.tags != nil }) {
            warnings.append("音轨已有手动整理，更新只补充源内容要素；手动内容要素（包括明确留空）继续优先显示。")
        }
        let oldCode = current.fields["车牌"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let newCode = proposed.fields["车牌"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if newCode.isEmpty { warnings.append("新版资料未填写车牌，无法确认属于同一部作品。") }
        else if !oldCode.isEmpty && oldCode.caseInsensitiveCompare(newCode) != .orderedSame {
            warnings.append("车牌不同：\(oldCode) → \(newCode)。请检查是否选错作品。")
        }
        if !Set(current.fields.keys).subtracting(proposed.fields.keys).isEmpty || (!current.characters.isEmpty && proposed.characters.isEmpty) || (!current.synopsis.isEmpty && proposed.synopsis.isEmpty) {
            warnings.append("新版有缺失字段或章节。这里展示缺失情况，不自动把原资料清空。")
        }
        if Set(oldRoles.map(\.id)) != Set(newRoles.map(\.id)) {
            warnings.append("自动识别的角色身份有变化。保存前需要对应旧档案。")
        }
        let lostCV = oldRoles.filter { old in
            !old.actor.isEmpty && newRoles.contains { $0.name == old.name && $0.actor.isEmpty }
        }
        if !lostCV.isEmpty { warnings.append("新版中有角色无法沿用现有 CV 对应：\(lostCV.map(\.name).joined(separator: "、"))。") }
        if customCV != nil { warnings.append("作品已有自定义 CV。预览继续使用你的整理写法；新版原始 CV 变化需要核对对应表。") }
        return Self(filename: filename, workID: workID, changes: changes, oldRoles: oldRoles, newRoles: newRoles,
                    oldCVs: WorkCV.names(overview: current, customCV: customCV),
                    newCVs: WorkCV.names(overview: proposed, customCV: customCV),
                    oldSourceCVs: WorkCV.names(overview: current, customCV: nil),
                    newSourceCVs: WorkCV.names(overview: proposed, customCV: nil), warnings: warnings,
                    current: current, proposed: proposed)
    }
}

nonisolated enum WorkMetadataReviewError: LocalizedError {
    case unsupported, tooLarge, encoding, empty
    var errorDescription: String? {
        switch self {
        case .unsupported: "请选择作品信息的 Markdown（.md）或文字（.txt）文件。"
        case .tooLarge: "作品信息文件超过 2 MB，请选择文字资料文件。"
        case .encoding: "未能按 UTF-8 读取，请先将文字文件保存为 UTF-8。"
        case .empty: "未识别到作品资料。请使用含「基本信息」「剧情简介」或「角色介绍」章节的作品信息文件。"
        }
    }
}
