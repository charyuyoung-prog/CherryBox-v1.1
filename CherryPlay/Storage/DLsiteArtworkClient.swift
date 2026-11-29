import Foundation

extension DLsiteMetadataClient {
    /// 仅在用户主动获取资料后调用；图片验证复用本地封面流程，失败不阻止文字建档。
    func fetchCover(for draft: DLsiteMetadataDraft) async throws -> PreparedWorkArtwork? {
        guard let url = draft.coverURL else { return nil }
        return try await fetchArtwork(url)
    }

    func fetchArtwork(_ url: URL) async throws -> PreparedWorkArtwork {
        guard url.scheme == "https", ["img.dlsite.jp", "img.dlsite.com"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { throw WorkArtworkUpdateError.format }
        var request = URLRequest(url: url)
        request.setValue("https://www.dlsite.com/", forHTTPHeaderField: "Referer")
        let (download, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: download) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme == "https", ["img.dlsite.jp", "img.dlsite.com"].contains(http.url?.host?.lowercased() ?? "") else {
            throw WorkArtworkUpdateError.format
        }
        guard (200...299).contains(http.statusCode) else { throw DLsiteMetadataError.httpStatus(http.statusCode) }
        let extensions = ["image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/heic": "heic"]
        guard let ext = extensions[response.mimeType?.lowercased() ?? ""] else { throw WorkArtworkUpdateError.format }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CherryDLsite-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("cover").appendingPathExtension(ext)
        try FileManager.default.moveItem(at: download, to: file)
        let worker = Task.detached(priority: .userInitiated) { try WorkArtworkUpdateStore.prepare(file) }
        let prepared = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        if Task.isCancelled { WorkArtworkUpdateStore.discard(prepared); throw CancellationError() }
        return prepared
    }
}
