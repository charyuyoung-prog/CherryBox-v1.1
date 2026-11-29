import Foundation

/// 仅临时保存小资料与图片；音频、字幕正文和压缩包不在建档时下载。
nonisolated struct OpenListImportMetadata: Sendable {
    let container: URL
    let directory: URL
    var overview: WorkOverview
    var archive: Data { get throws { try WorkMetadataArchive(overview).encoded() } }
    var identity: WorkSalesIdentity? { WorkSalesIdentity.resolve(fields: overview.fields, platform: nil) }
    func cleanup() { try? FileManager.default.removeItem(at: container) }

    static func read(client: OpenListClient, source: OpenListSource, files: [OpenListEntry]) async throws -> Self {
        let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let container = cache.appendingPathComponent("OpenListMetadata-" + UUID().uuidString, isDirectory: true)
        let directory = container.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let documents = files.filter { WorkPresentation.isMetadataDocument(URL(fileURLWithPath: $0.name)) }
                .sorted { left, right in
                    if left.path.count != right.path.count { return left.path.count < right.path.count }
                    let lhs = left.name.hasPrefix("作品信息."); let rhs = right.name.hasPrefix("作品信息.")
                    return lhs != rhs ? lhs : left.id < right.id
                }
            if let document = documents.first {
                guard document.size <= 2 * 1024 * 1024 else { throw OpenListError.responseTooLarge }
                let destination = try target(document, source: source, directory: directory)
                try await client.readSmallFile(document, to: destination, limit: 2 * 1024 * 1024)
            }
            let overview = try await parse(directory: directory, source: source)
            return Self(container: container, directory: directory, overview: overview)
        } catch { try? FileManager.default.removeItem(at: container); throw error }
    }

    /// 图片失败不阻断音轨建档；返回未同步的相对路径和原因供结束页统一核对。
    @discardableResult
    mutating func addImages(client: OpenListClient, source: OpenListSource, files: [OpenListEntry]) async throws -> [String] {
        let images = files.filter { ["png", "jpg", "jpeg", "heic", "webp"].contains(($0.name as NSString).pathExtension.lowercased()) }
            .sorted {
                let names = ["cover", "folder", "封面"]
                let left = names.contains(($0.name as NSString).deletingPathExtension.lowercased())
                let right = names.contains(($1.name as NSString).deletingPathExtension.lowercased())
                return left != right ? left : $0.id < $1.id
            }
        var issues: [String] = []
        var accepted: [OpenListEntry] = []
        var bytes: Int64 = 0
        for image in images {
            try Task.checkCancellation()
            let name = image.path.dropFirst(source.folder.count).joined(separator: "/")
            if image.size > 32 * 1024 * 1024 {
                issues.append(name + " · 单张超过32MB")
            } else if image.size > 64 * 1024 * 1024 - bytes {
                issues.append(name + " · 本次图片合计超过64MB")
            } else {
                bytes += image.size
                accepted.append(image)
            }
        }
        var cursor = 0
        while cursor < accepted.count {
            try Task.checkCancellation()
            var batch = [accepted[cursor]]
            cursor += 1
            // 两张较大的图不同时驻留内存，普通小图仍最多并发2张。
            if cursor < accepted.count, batch[0].size + accepted[cursor].size <= 32 * 1024 * 1024 {
                batch.append(accepted[cursor]); cursor += 1
            }
            let directory = self.directory
            let failures = try await withThrowingTaskGroup(of: String?.self) { group in
                for image in batch {
                    group.addTask {
                        let name = image.path.dropFirst(source.folder.count).joined(separator: "/")
                        do {
                            let destination = try Self.target(image, source: source, directory: directory)
                            try await client.readSmallFile(image, to: destination, limit: 32 * 1024 * 1024)
                            return nil
                        } catch {
                            try Task.checkCancellation()
                            if error is CancellationError { throw error }
                            return name + " · " + error.localizedDescription
                        }
                    }
                }
                var failures: [String] = []
                for try await failure in group { if let failure { failures.append(failure) } }
                return failures
            }
            issues += failures
        }
        overview = try await Self.parse(directory: directory, source: source)
        return issues.sorted()
    }

    private static func target(_ entry: OpenListEntry, source: OpenListSource, directory: URL) throws -> URL {
        guard !entry.isDirectory, entry.path.starts(with: source.folder), entry.path.count > source.folder.count,
              entry.path.allSatisfy(OpenListConnection.validName) else { throw OpenListError.invalidResponse }
        return entry.path.dropFirst(source.folder.count).reduce(directory) { $0.appendingPathComponent($1) }
    }
    private static func parse(directory: URL, source: OpenListSource) async throws -> WorkOverview {
        let job = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let overview = try WorkPresentation.overview(directory: directory)
            return try ZIPImportPreview.resolved(overview, sourceName: source.folder.last ?? "在线作品")
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
}

nonisolated enum OpenListImportError: LocalizedError {
    case ambiguous, changed, noCandidates
    var errorDescription: String? {
        switch self {
        case .ambiguous: "发现多个同车牌档案或重复来源，请单独选择对应档案。"
        case .changed: "扫描后对应档案已变化，请重新扫描。"
        case .noCandidates: "未找到可关联的作品目录。"
        }
    }
}
