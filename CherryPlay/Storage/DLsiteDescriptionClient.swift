import Foundation

extension DLsiteMetadataClient {
    @MainActor func fetchDescription(for draft: DLsiteMetadataDraft) async throws -> DLsiteDescription {
        guard Self.code(from: draft.code) == draft.code,
              var components = URLComponents(url: draft.productURL, resolvingAgainstBaseURL: false),
              components.host == "www.dlsite.com", components.scheme == "https",
              components.user == nil, components.password == nil else { throw DLsiteMetadataError.invalidCode }
        let locale = URLQueryItem(name: "locale", value: "ja_JP")
        components.queryItems = (components.queryItems ?? []).filter { $0.name != "locale" } + [locale]
        guard let sourceURL = components.url else { throw DLsiteMetadataError.invalidCode }
        var linkedParentCode: String?
        // 译本网页通过父作品路径加 translation 参数定位。档案来源仍保留所选版本的编号。
        if let linkedURL = draft.linkedDescriptionURL,
           let linked = URLComponents(url: linkedURL, resolvingAgainstBaseURL: false),
           let page = linkedURL.pathComponents.last,
           let parent = Self.code(from: (page as NSString).deletingPathExtension),
           draft.descriptionParentCode == nil || draft.descriptionParentCode == parent {
            components = linked
            components.queryItems = (linked.queryItems ?? []) + [locale]
            linkedParentCode = parent
        } else if let parent = draft.descriptionParentCode {
            let selectedSuffix = "/product_id/\(draft.code).html/"
            guard Self.code(from: parent) == parent, components.path.hasSuffix(selectedSuffix) else {
                throw DLsiteMetadataError.invalidCode
            }
            components.path = String(components.path.dropLast(selectedSuffix.count)) + "/product_id/\(parent).html/"
            components.queryItems = [URLQueryItem(name: "translation", value: draft.code), locale]
        }
        guard let url = components.url else { throw DLsiteMetadataError.invalidCode }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("ja", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url?.host == url.host,
              http.url?.scheme == "https" else { throw DLsiteDescriptionError.format }
        guard (200...299).contains(http.statusCode) else { throw DLsiteMetadataError.httpStatus(http.statusCode) }
        guard data.count <= 2 * 1_024 * 1_024 else { throw DLsiteDescriptionError.tooLarge }
        guard let html = String(data: data, encoding: .utf8) else { throw DLsiteDescriptionError.format }
        // canonical 可为 API 明确确认的译者版本父页面；档案 RJ 仍保留所选版本。
        return try await DLsiteDescriptionParser.parse(html, code: draft.code, sourceURL: sourceURL,
            parentCode: draft.descriptionParentCode, linkedParentCode: linkedParentCode)
    }
}
