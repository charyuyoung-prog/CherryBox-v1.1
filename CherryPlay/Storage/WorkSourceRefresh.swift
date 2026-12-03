import Foundation

/// 用户重新关联或主动同步时更新源资料；重新采用当前来源图片，保留用户文字覆盖及音轨身份。
nonisolated enum WorkSourceRefresh {
    struct Prepared: Sendable {
        var archive: WorkMetadataArchive
        var created: [ArchivedWorkImage]
        func discard() {
            for image in created { if let url = try? image.url() { try? FileManager.default.removeItem(at: url) } }
        }
    }

    static func prepare(owner: UUID, directory: String, archive original: WorkMetadataArchive,
                        source: WorkOverview, files: [String]) throws -> Prepared {
        try Task.checkCancellation()
        let previous = WorkSalesIdentity.resolve(fields: original.fields.merging(original.userFields ?? [:]) { _, edited in edited }, platform: nil)
        let current = WorkSalesIdentity.resolve(fields: source.fields, platform: nil)
        if let previous, let current, previous != current { throw WorkFolderAssociation.Failure.conflict }
        var archive = original
        archive.fields.merge(source.fields.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { _, fresh in fresh }
        // 缺少源资料不清空原档案；存在的新正文则更新源快照，用户覆盖仍独立保存。
        if !source.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { archive.synopsis = source.synopsis }
        if !source.characters.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { archive.characters = source.characters }
        if source.fields["标题"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { archive.importFallbackTitle = nil }
        if source.fields["车牌"]?.isEmpty == false { archive.codeFromFilename = source.codeFromFilename }
        archive.mediaFiles = files.filter(BackupManifest.safePath).sorted()
        let incoming = WorkMetadataArchive(source)
        archive.trackTags = incoming.trackTags
        archive.isUserUpdate = true
        // 重新关联／主动重读明确采用新来源图片；个人名片的自定义照片不在此处修改。
        archive.coverImage = nil
        archive.roleImages = nil
        archive.imagePaths = nil
        archive.defaultCoverPath = nil
        archive.coverSelectionFrozen = nil
        archive.coverFollowingRoleIDs = nil
        archive.legacyImageDirectory = nil
        let images = try WorkCoverArchiveStore.prepareImport(owner: owner, directory: directory, archive: archive, usesBuiltinFallback: true)
        do {
            try Task.checkCancellation()
            return Prepared(archive: images.archive, created: images.createdRoles + [images.created].compactMap { $0 })
        } catch { images.discard(); throw error }
    }
}
