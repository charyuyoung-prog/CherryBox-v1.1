import Foundation

/// 网页原文按顺序存档；译文是独立字段，不参与角色身份或CV配对。
nonisolated struct DLsiteDescription: Codable, Sendable, Equatable {
    let code: String
    let sourceURL: URL
    let fetchedAt: Date
    var sections: [Section]
    var translationTarget: String?
    var translationEngine: String?
    var omittedImageCount: Int? = nil
    var sharedIntroductionCode: String? = nil
    /// 用户在采集预览中补选的图片，独立于网页原文；旧档案缺字段时为nil。
    var localImages: [LocalImage]? = nil

    struct LocalImage: Codable, Sendable, Equatable, Identifiable {
        let id: String
        var localImagePath: String?
    }

    struct Section: Codable, Sendable, Equatable, Identifiable {
        enum Destination: String, Codable, Sendable { case synopsis, character }
        let id: String
        let title: String
        var translatedTitle: String?
        var elements: [Element]
        var destination: Destination? = nil
        var characterName: String? = nil
        var editedText: String? = nil
        var useOriginal: Bool? = nil
        var createCharacter: Bool? = nil
        var characterCV: String? = nil

        var originalText: String { elements.filter { $0.kind == .text }.map(\.text).joined(separator: "\n\n") }
        var moduleText: String { ([title] + [originalText]).filter { !$0.isEmpty }.joined(separator: "\n\n") }
        var archiveText: String {
            if useOriginal == true { return moduleText }
            if let editedText { return editedText }
            let text = elements.filter { $0.kind == .text }.map { $0.translatedText ?? $0.text }.joined(separator: "\n\n")
            return [translatedTitle ?? title, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }
    struct Element: Codable, Sendable, Equatable, Identifiable {
        enum Kind: String, Codable, Sendable { case text, image }
        let id: String
        let kind: Kind
        let text: String
        let imageURL: URL?
        var localImagePath: String?
        var translatedText: String?
    }

    var imageElements: [Element] { sections.flatMap(\.elements).filter { $0.kind == .image } }
    /// 图片文件单独进入文档索引；作品资料只保留已采纳的文字原文／译文。
    var textOnly: DLsiteDescription {
        var copy = self
        copy.localImages = nil; copy.omittedImageCount = nil
        for index in copy.sections.indices { copy.sections[index].elements.removeAll { $0.kind == .image } }
        copy.sections.removeAll { $0.originalText.isEmpty && ($0.editedText?.isEmpty ?? true) }
        return copy
    }
    var imageReferences: [(id: String, path: String?)] {
        imageElements.map { ($0.id, $0.localImagePath) } + (localImages ?? []).map { ($0.id, $0.localImagePath) }
    }
    var valid: Bool {
        guard WorkSalesIdentity.resolve(fields: ["车牌": code], platform: nil)?.code == code,
              sourceURL.scheme == "https", sourceURL.user == nil, sourceURL.password == nil,
              ["www.dlsite.com", "dlsite.com"].contains(sourceURL.host?.lowercased() ?? ""),
              let position = sourceURL.pathComponents.firstIndex(of: "product_id"), sourceURL.pathComponents.indices.contains(position + 1),
              (sourceURL.pathComponents[position + 1] as NSString).deletingPathExtension == code,
              sections.count <= 64, (0...256).contains(omittedImageCount ?? 0), Set(sections.map(\.id)).count == sections.count else { return false }
        if let sharedIntroductionCode,
           sharedIntroductionCode == code || WorkSalesIdentity.resolve(fields: ["车牌": sharedIntroductionCode], platform: nil)?.code != sharedIntroductionCode {
            return false
        }
        let elements = sections.flatMap(\.elements)
        let additions = localImages ?? []
        let allIDs = sections.map(\.id) + elements.map(\.id) + additions.map(\.id)
        guard additions.count <= 8, Set(allIDs).count == allIDs.count,
              additions.allSatisfy({ !$0.id.isEmpty && $0.id.count <= 128 && ($0.localImagePath.map(Self.validLocalPath) ?? true) }) else { return false }
        guard elements.count <= 256, Set(elements.map(\.id)).count == elements.count,
              Set(sections.map(\.id)).isDisjoint(with: Set(elements.map(\.id))) else { return false }
        return sections.allSatisfy { !$0.id.isEmpty && $0.id.count <= 128 && ($0.characterName?.utf8.count ?? 0) <= 1024 } && elements.allSatisfy { element in
            guard !element.id.isEmpty, element.id.count <= 128 else { return false }
            if let path = element.localImagePath {
                guard Self.validLocalPath(path) else { return false }
            }
            if element.kind == .image { return element.imageURL.map { Self.imageURL($0.absoluteString, relativeTo: sourceURL) == $0 } == true }
            return element.imageURL == nil && element.localImagePath == nil
        } && sections.reduce(0, { $0 + $1.title.utf8.count + ($1.translatedTitle?.utf8.count ?? 0) + ($1.editedText?.utf8.count ?? 0) + ($1.characterName?.utf8.count ?? 0) }) + elements.reduce(0, { $0 + $1.text.utf8.count + ($1.translatedText?.utf8.count ?? 0) }) <= 2 * 1_024 * 1_024
    }
    private static func validLocalPath(_ path: String) -> Bool {
        path.hasPrefix("_CherryPlayImages/") && !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) && !path.contains("\\")
    }
    var translationInputs: [(id: String, text: String)] { translationInputs(in: nil) }

    /// nil 表示全部段落；空集合表示不翻译。单项请求与采纳选择取交集。
    func translationInputs(in sectionIDs: Set<String>?, requestedIDs: Set<String>? = nil) -> [(id: String, text: String)] {
        var result: [(id: String, text: String)] = []
        for section in sections {
            guard sectionIDs?.contains(section.id) ?? true else { continue }
            if !section.title.isEmpty,
               section.translatedTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
               requestedIDs?.contains(section.id) ?? true {
                result.append((section.id, section.title))
            }
            for element in section.elements {
                if element.kind == .text, !element.text.isEmpty,
                   element.translatedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
                   requestedIDs?.contains(element.id) ?? true {
                    result.append((element.id, element.text))
                }
            }
        }
        return result
    }

    mutating func applyTranslations(_ values: [String: String]) {
        for index in sections.indices {
            if let text = values[sections[index].id] { sections[index].translatedTitle = text }
            for item in sections[index].elements.indices {
                let element = sections[index].elements[item]
                if element.kind == .text, let text = values[element.id] { sections[index].elements[item].translatedText = text }
            }
        }
        translationTarget = "zh-Hans"; translationEngine = "Apple Translation"
    }

    static func imageURL(_ raw: String, relativeTo base: URL) -> URL? {
        guard let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              url.scheme == "https", ["img.dlsite.jp", "img.dlsite.com"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

nonisolated enum DLsiteDescriptionError: LocalizedError {
    case format, empty, tooLarge, unrecognizedPage
    var errorDescription: String? {
        switch self {
        case .format: "未能识别网页介绍，请查看原页面或稍后重试。"
        case .empty: "已识别作品编号，但这次返回的网页里没有找到可读取的介绍或图片。"
        case .tooLarge: "介绍内容超过本次采集范围，请先查看原页面。"
        case .unrecognizedPage: "DLsite 返回的网页缺少作品编号，无法读取该作品的介绍和图片。"
        }
    }
}
