import Foundation

/// 公开资料草稿；获取本身不创建作品、不写入用户覆盖，也不下载媒体。
nonisolated struct DLsiteMetadataDraft: Sendable {
    let code: String
    let title: String?
    let circle: String?
    let voiceActors: [String]
    let releaseDate: String?
    let coverURL: URL?
    let productURL: URL
    let metadataURL: URL
    let fetchedAt: Date
    var description: DLsiteDescription? = nil
    /// 只接受本次公开 API 明确给出的译者版本父页面，不从任意网页链接推断。
    var descriptionParentCode: String? = nil
    var linkedDescriptionURL: URL? = nil
    var scenarioWriters: [String] = []
    var illustrators: [String] = []
    var circleMetadataURL: URL? = nil
    var officialPriceJPY: Int? = nil
    static let officialPriceLabel = "DLsite原价"
    static let officialPriceField = "DLsite原价（日元）"

    /// 写入官方资料区；用户在草稿里的改名／CV另存为覆盖值。
    var sourceFields: [String: String] {
        var fields = ["车牌": code, "销售平台": "DLsite", "资料来源": productURL.absoluteString,
                      "采集时间": ISO8601DateFormatter().string(from: fetchedAt)]
        fields["标题"] = title
        fields["社团"] = circle
        fields["社团资料来源"] = circleMetadataURL?.absoluteString
        if !voiceActors.isEmpty { fields["声优"] = voiceActors.joined(separator: "、") }
        fields["发售日"] = releaseDate
        fields[Self.officialPriceField] = officialPriceJPY.map { String($0) }
        fields["来源封面地址"] = coverURL?.absoluteString
        fields["翻译版本主页面RJ"] = descriptionParentCode
        if !scenarioWriters.isEmpty { fields["编剧"] = scenarioWriters.joined(separator: "、") }
        if !illustrators.isEmpty { fields["插画"] = illustrators.joined(separator: "、") }
        return fields
    }

    var missingFields: [String] {
        var result: [String] = []
        if title == nil { result.append("标题") }
        if circle == nil { result.append("社团") }
        if voiceActors.isEmpty { result.append("CV") }
        if releaseDate == nil { result.append("发售日") }
        if coverURL == nil { result.append("封面") }
        return result
    }
}

/// 仅供用户主动获取资料时调用；本阶段只采基础字段，完整简介另行解析。
nonisolated struct DLsiteMetadataClient: Sendable {
    let session: URLSession

    init(session: URLSession? = nil) {
        if let session { self.session = session }
        else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: configuration)
        }
    }

    static func code(from input: String) -> String? {
        var candidate = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.contains("://") {
            guard let url = URL(string: candidate),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  ["www.dlsite.com", "dlsite.com"].contains(url.host?.lowercased() ?? ""),
                  let index = url.pathComponents.firstIndex(of: "product_id"),
                  url.pathComponents.indices.contains(index + 1) else { return nil }
            candidate = (url.pathComponents[index + 1] as NSString).deletingPathExtension
            guard WorkSalesIdentity.resolve(fields: ["车牌": candidate], platform: nil) != nil else { return nil }
            let translations = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "translation" } ?? []
            guard translations.count <= 1 else { return nil }
            if let translation = translations.first {
                guard let value = translation.value else { return nil }
                candidate = value
            }
        }
        return WorkSalesIdentity.resolve(fields: ["车牌": candidate], platform: nil)?.code
    }

    func fetch(_ input: String) async throws -> DLsiteMetadataDraft {
        try Task.checkCancellation()
        guard let code = Self.code(from: input) else { throw DLsiteMetadataError.invalidCode }
        let (product, metadataURL) = try await fetchProduct(code)
        let site = ["home", "maniax", "girls", "bl"].contains(product.site_id ?? "") ? product.site_id! : "maniax"
        async let officialPrice = fetchOfficialPrice(code: code, site: site)
        let info = product.translation_info
        let originalCode = info?.original_workno.flatMap { Self.code(from: $0) }
        let translated = info?.is_original == false || info?.parent_workno != nil || (info?.original_workno != nil && originalCode != code)
        var circle = translated ? nil : Self.clean(product.maker_name)
        var circleURL: URL? = circle == nil ? nil : metadataURL
        if translated, let originalCode, originalCode != code {
            do {
                let (original, source) = try await fetchProduct(originalCode)
                // 仅使用已确认原作本身的社团，不沿不明关系继续追踪或拿译者补空。
                if original.translation_info?.is_original != false,
                   original.translation_info?.parent_workno == nil,
                   original.translation_info?.original_workno == nil || original.translation_info?.original_workno == originalCode {
                    circle = Self.clean(original.maker_name)
                    if circle != nil { circleURL = source }
                }
            } catch {
                try Task.checkCancellation()
                // 原作不可用时仅缺社团，其余所选版本资料仍可预览。
            }
        }
        let parent = product.translation_info?.parent_workno.flatMap { Self.code(from: $0) }
        let linkedPage = Self.linkedTranslationPage(from: input, code: code)
        let suffix = parent == nil && linkedPage == nil ? "" : "/?translation=\(code)"
        let officialPriceJPY = await officialPrice
        try Task.checkCancellation()
        return DLsiteMetadataDraft(
            code: code, title: Self.clean(product.work_name), circle: circle,
            voiceActors: Self.names(product.creaters?.voice_by ?? []),
            releaseDate: Self.date(product.regist_date), coverURL: Self.cover(product.image_main?.url),
            productURL: URL(string: "https://www.dlsite.com/\(site)/work/=/product_id/\(code).html\(suffix)")!,
            metadataURL: metadataURL, fetchedAt: Date(), descriptionParentCode: parent, linkedDescriptionURL: linkedPage,
            scenarioWriters: Self.names(product.creaters?.scenario_by ?? []),
            illustrators: Self.names(product.creaters?.illust_by ?? []), circleMetadataURL: circleURL,
            officialPriceJPY: officialPriceJPY
        )
    }

    private static func linkedTranslationPage(from input: String, code: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.contains(where: { $0.name == "translation" }),
              url.user == nil, url.password == nil else { return nil }
        let path = url.path.split(separator: "/")
        guard path.count == 5, ["home", "maniax", "girls", "bl"].contains(path[0]),
              path[1] == "work", path[2] == "=", path[3] == "product_id",
              path[4].hasSuffix(".html"), let parent = Self.code(from: String(path[4].dropLast(5))),
              parent != code else { return nil }
        return URL(string: "https://www.dlsite.com/\(path[0])/work/=/product_id/\(parent).html/?translation=\(code)")
    }

    private func fetchProduct(_ code: String) async throws -> (DLsiteProductResponse, URL) {
        var components = URLComponents(string: "https://www.dlsite.com/maniax/api/=/product.json")!
        components.queryItems = [URLQueryItem(name: "workno", value: code)]
        let metadataURL = components.url!
        var request = URLRequest(url: metadataURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse,
              response.url?.host?.lowercased() == "www.dlsite.com" else {
            throw DLsiteMetadataError.invalidResponse
        }
        guard (200...299).contains(response.statusCode) else {
            throw DLsiteMetadataError.httpStatus(response.statusCode)
        }
        guard data.count <= 2 * 1_024 * 1_024 else { throw DLsiteMetadataError.invalidResponse }
        let products: [DLsiteProductResponse]
        do { products = try JSONDecoder().decode([DLsiteProductResponse].self, from: data) }
        catch { throw DLsiteMetadataError.invalidResponse }
        guard !products.isEmpty else { throw DLsiteMetadataError.noMetadata }
        // 不能将另一作品或多条不明结果自动填入当前草稿。
        guard products.count == 1, let product = products.first,
              [product.workno, product.product_id].compactMap({ $0 }).allSatisfy({ $0 == code }),
              product.workno != nil || product.product_id != nil else {
            throw DLsiteMetadataError.mismatchedCode
        }
        return (product, metadataURL)
    }

    private func fetchOfficialPrice(code: String, site: String) async -> Int? {
        var components = URLComponents(string: "https://www.dlsite.com/\(site)/product/info/ajax")!
        components.queryItems = [URLQueryItem(name: "product_id", value: code)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.url?.scheme == "https", http.url?.host == "www.dlsite.com",
              (200...299).contains(http.statusCode), data.count <= 2 * 1_024 * 1_024 else { return nil }
        return Self.officialPrice(in: data, code: code)
    }

    static func officialPrice(in data: Data, code: String) -> Int? {
        struct Pricing: Decodable {
            let official_price: Int?
        }
        guard let price = (try? JSONDecoder().decode([String: Pricing].self, from: data))?[code]?.official_price,
              price >= 0 else { return nil }
        return price
    }

    private static func clean(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func names(_ creators: [DLsiteCreator]) -> [String] {
        var seen = Set<String>()
        return creators.compactMap { clean($0.name) }.filter { seen.insert($0).inserted }
    }

    private static func date(_ value: String?) -> String? {
        guard let text = clean(value)?.split(separator: " ").first.map(String.init), text.count == 10 else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: text), formatter.string(from: date) == text else { return nil }
        return text
    }

    private static func cover(_ value: String?) -> URL? {
        guard let text = clean(value),
              let url = URL(string: text.hasPrefix("//") ? "https:" + text : text),
              url.scheme == "https", ["img.dlsite.jp", "img.dlsite.com"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

nonisolated enum DLsiteMetadataError: LocalizedError {
    case invalidCode, invalidResponse, noMetadata, mismatchedCode
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidCode: "请输入有效的 RJ／BJ 编号或 DLsite 商品链接。"
        case .invalidResponse: "返回内容不是可识别的作品资料，请稍后重试。"
        case .noMetadata: "暂未取得该作品的公开资料，可稍后重试或继续手动填写。"
        case .mismatchedCode: "返回资料与输入的作品编号不符，未自动填入。"
        case .httpStatus(let status): "DLsite 暂时无法提供资料（HTTP \(status)），请稍后重试。"
        }
    }
}

private nonisolated struct DLsiteProductResponse: Decodable {
    let workno: String?
    let product_id: String?
    let work_name: String?
    let maker_name: String?
    let regist_date: String?
    let creaters: DLsiteCreators?
    let image_main: DLsiteImage?
    let site_id: String?
    let translation_info: DLsiteTranslationInfo?
}
private nonisolated struct DLsiteTranslationInfo: Decodable {
    let parent_workno: String?
    let original_workno: String?
    let is_original: Bool?
}
private nonisolated struct DLsiteCreators: Decodable {
    let voice_by: [DLsiteCreator]?
    let scenario_by: [DLsiteCreator]?
    let illust_by: [DLsiteCreator]?
}
private nonisolated struct DLsiteCreator: Decodable { let name: String? }
private nonisolated struct DLsiteImage: Decodable { let url: String? }
