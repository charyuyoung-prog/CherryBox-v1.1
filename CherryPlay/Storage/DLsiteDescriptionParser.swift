import Foundation
import CoreFoundation
import libxml2.HTMLparser

/// 使用系统 HTML 解析器离线读取介绍区，不创建网页或加载页面资源。
nonisolated enum DLsiteDescriptionParser {
    @concurrent static func parse(_ html: String, code: String, sourceURL: URL, parentCode: String? = nil,
                                  linkedParentCode: String? = nil) async throws -> DLsiteDescription {
        let byteCount = html.utf8.count
        guard byteCount <= 2 * 1_024 * 1_024 else { throw DLsiteDescriptionError.tooLarge }
        try Task.checkCancellation()
        guard let document = readHTML(html) else {
            throw DLsiteDescriptionError.format
        }
        defer { xmlFreeDoc(document) }
        let root = xmlDocGetRootElement(document)
        let canonical = try firstElement(at: root) { name($0) == "link" && attribute("rel", of: $0) == "canonical" }
        let canonicalURL = canonical.flatMap { attribute("href", of: $0) }
        let identity = try canonicalURL.flatMap { $0.isEmpty ? nil : $0 }
            ?? firstElement(at: root, where: { name($0) == "meta" && attribute("property", of: $0) == "og:url" })
                .flatMap { attribute("content", of: $0) }
        let pageCode = identity.flatMap { value -> String? in
            guard let url = URL(string: value),
                  ["www.dlsite.com", "dlsite.com"].contains(url.host?.lowercased() ?? "") else { return nil }
            return DLsiteMetadataClient.code(from: value)
        }
        if let pageCode, pageCode != code && pageCode != parentCode && pageCode != linkedParentCode {
            throw DLsiteMetadataError.mismatchedCode
        }

        var introduction: Introduction?
        var sharedIntroductionCode: String?
        if let payload = try firstElement(at: root, includingScripts: true, where: {
            name($0) == "script" && attribute("id", of: $0) == "__NUXT_DATA__"
        }) {
            let json = content(of: payload)
            if let values = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] {
                let page = PagePayload(values: values)
                introduction = try readEmbeddedIntroduction(page, code: code, sourceURL: sourceURL)
                if introduction == nil, let parentCode, parentCode != code, pageCode == nil || pageCode == parentCode {
                    introduction = try readEmbeddedIntroduction(page, code: parentCode, sourceURL: sourceURL)
                    if introduction != nil { sharedIntroductionCode = parentCode }
                }
            }
        }
        if introduction == nil {
            guard let pageCode else { throw DLsiteDescriptionError.unrecognizedPage }
            if pageCode == code || pageCode == parentCode,
               let body = try firstElement(at: root, where: { name($0) == "body" }) {
                introduction = try findIntroduction(in: body, sourceURL: sourceURL)
            }
        }
        guard let result = introduction else { throw DLsiteDescriptionError.empty }
        try Task.checkCancellation()
        return DLsiteDescription(code: code, sourceURL: sourceURL, fetchedAt: Date(), sections: result.sections,
                                 omittedImageCount: result.omittedImages == 0 ? nil : result.omittedImages,
                                 sharedIntroductionCode: sharedIntroductionCode)
    }

    private typealias Introduction = (sections: [DLsiteDescription.Section], omittedImages: Int)

    /// Nuxt 的数组由索引连接。只查当前作品并读取 introductions，避免展开推荐作品和整份页面状态。
    private struct PagePayload {
        let values: [Any]
        private static let wrappers: Set<String> = ["Reactive", "ShallowReactive", "Ref", "ShallowRef", "Raw"]

        func index(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let index = Int(exactly: number.doubleValue), values.indices.contains(index) else { return nil }
            return index
        }

        func resolve(_ reference: Any?) -> Any? {
            var reference = reference
            for _ in 0..<16 {
                guard let index = index(reference) else { return nil }
                let value = values[index]
                guard let array = value as? [Any], array.count == 2, let type = array.first as? String,
                      Self.wrappers.contains(type) else { return value }
                reference = array[1]
            }
            return nil
        }

        func introductions(for code: String) throws -> [Any]? {
            var pending = [0]
            var visited: Set<Int> = []
            while let index = pending.popLast() {
                try Task.checkCancellation()
                guard values.indices.contains(index), visited.insert(index).inserted else { continue }
                if let object = values[index] as? [String: Any] {
                    if resolve(object["product_id"]) as? String == code,
                       resolve(object["work_name"]) is String,
                       let sections = resolve(object["introductions"]) as? [Any], !sections.isEmpty {
                        return sections
                    }
                    pending.append(contentsOf: object.values.compactMap(self.index))
                } else if let array = values[index] as? [Any] {
                    pending.append(contentsOf: array.compactMap(self.index))
                }
            }
            return nil
        }
    }

    private static func readEmbeddedIntroduction(_ payload: PagePayload, code: String, sourceURL: URL) throws -> Introduction? {
        guard let entries = try payload.introductions(for: code) else { return nil }
        guard entries.count <= 64 else { throw DLsiteDescriptionError.tooLarge }

        var sections: [DLsiteDescription.Section] = []
        var itemCount = 0, textCount = 0, omittedImages = 0
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            guard let section = payload.resolve(entry) as? [String: Any],
                  let blocks = payload.resolve(section["body"]) as? [Any] else { continue }
            guard blocks.count <= 256 else { throw DLsiteDescriptionError.tooLarge }
            let id = "part-\(index)"
            let title = clean(payload.resolve(section["title"]) as? String ?? "")
            textCount += title.utf16.count
            guard textCount <= 200_000 else { throw DLsiteDescriptionError.tooLarge }
            var collector = PartContent(id: id, heading: nil, sourceURL: sourceURL, skipNestedParts: false)
            for block in blocks {
                guard let item = payload.resolve(block) as? [String: Any] else { continue }
                if let html = payload.resolve(item["intro"]) as? String, !html.isEmpty,
                   let fragment = readHTML("<html><body>\(html)</body></html>") {
                    defer { xmlFreeDoc(fragment) }
                    let body = try firstElement(at: xmlDocGetRootElement(fragment), where: { name($0) == "body" })
                    try collector.walk(body?.pointee.children)
                    collector.flush()
                }
                if let image = payload.resolve(item["image_info"]) as? [String: Any],
                   let url = payload.resolve(image["url"]) as? String {
                    collector.addImage(url, alt: payload.resolve(image["alt"]) as? String ?? "")
                }
                guard itemCount + collector.itemCount <= 256,
                      textCount + collector.textCount <= 200_000 else {
                    throw DLsiteDescriptionError.tooLarge
                }
            }
            itemCount += collector.itemCount
            textCount += collector.textCount
            omittedImages += collector.omittedImages
            if !collector.elements.isEmpty {
                sections.append(.init(id: id, title: title, elements: collector.elements))
            }
        }
        return sections.isEmpty ? nil : (sections, omittedImages)
    }

    private static func readHTML(_ html: String) -> htmlDocPtr? {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NODEFDTD.rawValue
            | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        return html.withCString { htmlReadMemory($0, Int32(html.utf8.count), nil, "UTF-8", Int32(options)) }
    }

    private static func findIntroduction(in body: Node, sourceURL: URL) throws -> Introduction? {
        // 保留分节版优先，再查正文标记。只读可见的页面区域，不用 meta 描述填充。
        let selectors: [(Node) -> Bool] = [
            { hasClass("work_parts_container", $0) },
            { hasClass("work_story", $0) },
            { ["div", "section", "article"].contains(name($0)) && attribute("itemprop", of: $0) == "description" }
        ]
        for matches in selectors {
            var result: Introduction?
            try visitElements(at: body.pointee.children) { node in
                guard !isHidden(node) else { return false }
                guard matches(node) else { return true }
                let candidate = try readIntroduction(node, sourceURL: sourceURL)
                if !candidate.sections.isEmpty { result = candidate }
                return false
            } stop: { result != nil }
            if let result { return result }
        }
        return nil
    }

    private static func readIntroduction(_ container: Node, sourceURL: URL) throws -> Introduction {
        var sections: [DLsiteDescription.Section] = []
        var partCount = 0, elementCount = 0, textCount = 0, omittedImages = 0
        func readPart(_ part: Node, skipNestedParts: Bool = false) throws {
            let id = "part-\(partCount)"
            partCount += 1
            guard partCount <= 64 else { throw DLsiteDescriptionError.tooLarge }
            guard !isHidden(part) else { return }

            let heading = skipNestedParts ? nil
                : try firstElement(at: part.pointee.children, where: { hasClass("work_parts_heading", $0) })
            let title = heading.map { clean(content(of: $0)) } ?? ""
            var collector = PartContent(id: id, heading: heading, sourceURL: sourceURL, skipNestedParts: skipNestedParts)
            try collector.walk(part.pointee.children)
            collector.flush()
            elementCount += collector.itemCount
            textCount += title.utf16.count + collector.textCount
            guard elementCount <= 256, textCount <= 200_000 else { throw DLsiteDescriptionError.tooLarge }
            omittedImages += collector.omittedImages
            if !collector.elements.isEmpty {
                sections.append(.init(id: id, title: title, elements: collector.elements))
            }
        }
        try visitElements(at: container.pointee.children) { part in
            guard hasClass("work_parts", part) else { return !isHidden(part) }
            try readPart(part)
            return false
        }
        if sections.isEmpty {
            let hasParts = partCount > 0
            partCount = 0
            try readPart(container, skipNestedParts: hasParts)
        }
        return (sections, omittedImages)
    }

    private typealias Node = UnsafeMutablePointer<xmlNode>
    private static let excludedTags: Set<String> = ["script", "style", "noscript", "iframe", "object", "svg", "template"]
    private static let blockTags: Set<String> = ["p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "section", "ul", "ol", "table", "tr"]

    private static func firstElement(at start: Node?, includingScripts: Bool = false, where matches: (Node) -> Bool) throws -> Node? {
        var result: Node?
        try visitElements(at: start, includingScripts: includingScripts) { node in
            if matches(node) { result = node }
            return true
        } stop: { result != nil }
        return result
    }

    /// 回调返回 false 时跳过该节点的子树，避免嵌套介绍重复出现在候选列表。
    private static func visitElements(at start: Node?, includingScripts: Bool = false,
                                      _ visit: (Node) throws -> Bool, stop: () -> Bool = { false }) throws {
        guard let start else { return }
        for node in sequence(first: start, next: { $0.pointee.next }) {
            try Task.checkCancellation()
            guard !stop() else { return }
            guard node.pointee.type == XML_ELEMENT_NODE else { continue }
            let tag = name(node)
            if includingScripts && tag == "script" {
                _ = try visit(node)
                continue
            }
            guard !excludedTags.contains(tag) else { continue }
            if try visit(node), !stop() {
                try visitElements(at: node.pointee.children, includingScripts: includingScripts, visit, stop: stop)
            }
        }
    }

    private static func name(_ node: Node) -> String {
        node.pointee.name.map { String(cString: $0) } ?? ""
    }

    private static func attribute(_ key: String, of node: Node) -> String? {
        guard let value = xmlGetProp(node, key) else { return nil }
        defer { xmlFree(value) }
        return String(cString: value)
    }

    private static func hasClass(_ value: String, _ node: Node) -> Bool {
        attribute("class", of: node)?.split(whereSeparator: \.isWhitespace).contains(Substring(value)) == true
    }

    private static func isHidden(_ node: Node) -> Bool {
        if attribute("hidden", of: node) != nil || attribute("aria-hidden", of: node) == "true" { return true }
        guard let style = attribute("style", of: node) else { return false }
        return style.range(of: #"display\s*:\s*none|visibility\s*:\s*hidden"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func content(of node: Node) -> String {
        guard let value = xmlNodeGetContent(node) else { return "" }
        defer { xmlFree(value) }
        return String(cString: value)
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{a0}", with: " ")
            .replacingOccurrences(of: #"[\t ]*\n[\t ]*"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct PartContent {
        let id: String
        let heading: Node?
        let sourceURL: URL
        let skipNestedParts: Bool
        var elements: [DLsiteDescription.Element] = []
        var omittedImages = 0
        var itemCount = 0
        var textCount = 0
        var buffer = ""

        mutating func walk(_ start: Node?) throws {
            guard let start else { return }
            for node in sequence(first: start, next: { $0.pointee.next }) {
                try Task.checkCancellation()
                if node.pointee.type == XML_TEXT_NODE {
                    let text = node.pointee.content.map { String(cString: $0) } ?? ""
                    buffer += text.replacingOccurrences(of: #"[\t\r\n ]+"#, with: " ", options: .regularExpression)
                    continue
                }
                guard node.pointee.type == XML_ELEMENT_NODE, node != heading else { continue }
                let tag = name(node)
                guard !excludedTags.contains(tag), !isHidden(node),
                      !skipNestedParts || !hasClass("work_parts", node) else { continue }
                if tag == "img" {
                    flush()
                    let lazyURL = attribute("data-src", of: node)
                    let url = lazyURL.flatMap { $0.isEmpty ? nil : $0 } ?? attribute("src", of: node)
                    if let url { addImage(url, alt: attribute("alt", of: node) ?? "") }
                    continue
                }
                if tag == "br" { buffer += "\n"; continue }

                let isBlock = blockTags.contains(tag)
                if isBlock { addBlockBreak() }
                try walk(node.pointee.children)
                if isBlock { addBlockBreak() }
            }
        }

        mutating func flush() {
            let text = clean(buffer)
            buffer = ""
            if !text.isEmpty { append(text) }
        }

        mutating func addImage(_ url: String, alt: String) {
            guard !url.isEmpty else { return }
            if let image = DLsiteDescription.imageURL(url, relativeTo: sourceURL) {
                append(alt, image: image)
            } else {
                itemCount += 1
                textCount += alt.utf16.count
                omittedImages += 1
            }
        }

        private mutating func addBlockBreak() {
            if !buffer.isEmpty, !buffer.hasSuffix("\n") { buffer += "\n" }
        }

        private mutating func append(_ text: String, image: URL? = nil) {
            elements.append(.init(id: "\(id)-item-\(itemCount)", kind: image == nil ? .text : .image, text: text, imageURL: image))
            itemCount += 1
            textCount += text.utf16.count
        }
    }
}
