import Foundation
import SwiftData

/// PICK 是本地角色资料的索引，引用原作品，不建立第二份媒体或数据库关系。
nonisolated struct PickEntry: Identifiable, Sendable, Equatable {
    var id: String
    var name: String
    var actor: String
    let circle: String
    var cover: URL?
    var workIDs: [UUID]
    var fields: [PickProfileField] = []
    var introduction = ""
    var detailLayout = PickProfileLayout()
    var sourceWorkID: UUID?
    var sources: [PickCharacterSource] = []
    var silhouette: String?
    var tags: [PickTag] = []
    var photo: PickPhoto?
    var photoURL: URL?
    var builtinAdjustment: ArtworkAdjustment? = nil
    var isFavorite = false
    /// 本次识别规则纠正前的身份，仅用于唯一匹配旧用户整理资料。
    var legacyIDs: [String] = []

    /// 人物跨作品的已明确出演 CV；不把某部作品的整串作者名单当成人物 CV。
    var creditedActors: [String] {
        WorkCV.split((sources.isEmpty ? [actor] : sources.map(\.actor)).joined(separator: "、"))
    }

    func actor(in workID: UUID) -> String? {
        sources.first { $0.id == workID }?.actor
    }

    func usingSource(_ id: UUID?) -> Self {
        var result = self
        if let source = sources.first(where: { $0.id == id }) ?? sources.first {
            result.name = source.name; result.actor = source.actor
            result.fields = source.fields; result.introduction = source.introduction
            result.cover = source.cover ?? sources.compactMap(\.cover).first
            result.sourceWorkID = source.id
        }
        return result
    }

    @MainActor func applying(_ profile: PickProfile?) -> Self {
        var result = usingSource(profile?.sourceWorkID)
        guard let profile else { return result }
        result.isFavorite = profile.isFavorite
        result.name = profile.customName ?? result.name
        if let data = profile.customFields, let fields = try? JSONDecoder().decode([PickProfileField].self, from: data) {
            result.fields = fields
        }
        result.introduction = profile.customIntroduction ?? result.introduction
        result.detailLayout = PickProfileLayout.read(profile.detailLayout) ?? PickProfileLayout()
        result.silhouette = profile.silhouette
        result.tags = PickTags.read(profile.customTags)
        result.builtinAdjustment = PickBuiltinPhoto.read(profile.customPhoto).flatMap { $0.builtinPortrait == profile.silhouette ? $0.adjustment : nil }
        result.photo = PickPhoto.read(profile.customPhoto)
        result.photoURL = result.photo?.url(in: profile.modelContext)
        return result
    }
}
nonisolated struct PickCharacterSource: Identifiable, Sendable, Equatable {
    let id: UUID
    let name: String
    let actor: String
    let cover: URL?
    let fields: [PickProfileField]
    let introduction: String
}
nonisolated struct PickSource: Sendable {
    let id: UUID
    let overview: WorkOverview
    var importedAt: Date = .distantPast
    var customCV: String? = nil
    var customCVAliases: Data? = nil
    var customRoleCVs: Data? = nil
}
nonisolated enum PickCatalog {
    static func matchesSourceName(_ entry: PickEntry, anchor: String, overview: WorkOverview) -> Bool {
        let key = normalized(anchor)
        return normalized(entry.name) == (overview.sourceNameAliases[key] ?? key)
    }
    /// 只用于图片对应；不参与角色身份、CV 或统计归类。
    private static func artworkName(_ text: String) -> String {
        normalized(text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text)
    }

    static func portrait(for roleName: String, overview: WorkOverview) -> URL? {
        PortraitIndex(overview: overview, characters: WorkIntroduction.characters(from: overview.characters)).portrait(for: roleName)
    }

    /// 一部作品内只解析一次姓名与图片键；保留繁简同名和多图片的歧义回退。
    private struct PortraitIndex {
        let overview: WorkOverview
        let names: [String: Set<String>]
        let pictures: [String: [URL]]
        init(overview: WorkOverview, characters: [WorkCharacter]) {
            self.overview = overview
            var names: [String: Set<String>] = [:]
            for character in characters {
                if let name = PickCatalog.name(character.name) {
                    names[artworkName(name), default: []].insert(normalized(name))
                }
            }
            self.names = names
            var pictures: [String: [URL]] = [:]
            for url in Set(overview.artwork + [overview.cover].compactMap { $0 }) {
                let filename = url.deletingPathExtension().lastPathComponent
                if filename.lowercased().hasPrefix("character_") {
                    pictures[artworkName(String(filename.dropFirst("character_".count))), default: []].append(url)
                }
            }
            self.pictures = pictures
        }
        func portrait(for roleName: String) -> URL? {
            let key = artworkName(roleName)
            guard !key.isEmpty, (names[key]?.count ?? 0) <= 1 else { return overview.cover }
            var matches = pictures[key] ?? []
            if matches.isEmpty {
                let previousNames = Set(overview.sourceNameAliases.filter { $0.value == normalized(roleName) }.map { artworkName($0.key) })
                matches = previousNames.flatMap { pictures[$0] ?? [] }
            }
            let simplified = matches.filter { url in
                let filename = String(url.deletingPathExtension().lastPathComponent.dropFirst("character_".count))
                return normalized(filename) == artworkName(filename)
            }
            let preferred = simplified.isEmpty ? matches : simplified
            return preferred.count == 1 ? preferred.first : overview.cover
        }
    }

    static func normalized(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined()
    }
    private static func value(_ fields: [String: String], keys: [String]) -> String {
        for key in keys {
            if let value = (fields[key] ?? fields.keys.sorted().first(where: { normalized($0) == normalized(key) }).flatMap { fields[$0] })?
                .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, !["未填写", "未知", "不明", "暂无", "n/a", "-", "—"].contains(normalized(value)) { return value }
        }
        return ""
    }
    private static func name(_ raw: String) -> String? {
        let name = raw.replacingOccurrences(of: #"[（(]\s*(?:CV|声优|聲優)\s*[:：].*?[)）]"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = normalized(name)
        guard !key.isEmpty, !["角色", "男主", "男主角", "女主", "女主角", "主人公", "ヒロイン", "あなた", "你", "未填写", "不明", "未知", "姓名", "角色介绍", "男主介绍", "男主角介绍", "女主角介绍", "介绍"].contains(key),
              key.range(of: #"^角色\d+$"#, options: .regularExpression) == nil else { return nil }
        return name
    }
    static func actor(for character: WorkCharacter) -> String {
        let fields = Dictionary(character.fields.map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
        let explicit = value(fields, keys: ["声优", "聲優", "CV"])
        if !explicit.isEmpty { return explicit }
        guard let expression = try? NSRegularExpression(pattern: #"[（(]\s*(?:CV|声优|聲優)\s*[:：]\s*([^）)]+)[)）]"#, options: .caseInsensitive),
              let match = expression.firstMatch(in: character.name, range: NSRange(character.name.startIndex..., in: character.name)),
              let range = Range(match.range(at: 1), in: character.name) else { return "" }
        return String(character.name[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 与作者索引相同：只识别明确分隔符，不按空格猜姓名或配对。
    private static func names(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "、,，;；\n／"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    static func build(_ sources: [PickSource]) -> [PickEntry] {
        var result: [PickEntry] = [], indices: [String: Int] = [:]
        // 缺发售日期时以导入日期参与排序；相同日期稳定按导入日期和UUID排序。
        let ordered = orderedSources(sources)
        for source in ordered {
            let info = source.overview
            let roleAssignments = WorkRoleCV.read(source.customRoleCVs)
            let circle = value(info.fields, keys: ["社团", "サークル"])
            let displayedCircle = info.userFields?["社团"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? circle
            // 仅用于查找旧人物档案和旧的选图／CV 键。
            let legacySeries = normalized(value(info.fields, keys: ["系列", "系列名", "シリーズ"]))
            let commonActor = value(info.fields, keys: ["声优", "聲優", "CV"])
            let explicit = value(info.fields, keys: ["男主角", "男主", "角色姓名", "角色名", "角色"])
            let characters = WorkIntroduction.characters(from: info.characters)
            let portraits = PortraitIndex(overview: info, characters: characters)
            var people: [(String, String, WorkCharacter?)] = []
            for raw in names(explicit) {
                guard let name = name(raw), !people.contains(where: { normalized($0.0) == normalized(name) }) else { continue }
                let match = characters.first { self.name($0.name).map(normalized) == normalized(name) }
                people.append((name, match.map { self.actor(for: $0) } ?? "", match))
            }
            // 基本信息里的主角不是排他名单；介绍中每个明确姓名都参与索引。
            for character in characters {
                guard let name = name(character.name), !people.contains(where: { $0.2?.id == character.id }) else { continue }
                people.append((name, actor(for: character), character))
            }
            // 只有单角色、单 CV 的作品才可沿用作品 CV；其他情形保持未知，不猜配对。
            let actors = Array(Set(names(commonActor)))
            if people.count == 1, actors.count == 1, people[0].1.isEmpty {
                people[0].1 = actors[0]
            }
            for (name, actor, character) in people {
                func identity(actor: String, legacySeries: String = "") -> String {
                    let fields = [normalized(name), normalized(actor), normalized(circle), legacySeries,
                                  actor.isEmpty && circle.isEmpty && legacySeries.isEmpty ? source.id.uuidString : ""]
                    return fields.map { "\($0.utf8.count):\($0)" }.joined()
                }
                let rawID = identity(actor: actor)
                let legacyRawID = legacySeries.isEmpty ? rawID : identity(actor: actor, legacySeries: legacySeries)
                let id = info.roleAliases[rawID] ?? info.roleAliases[legacyRawID] ?? rawID
                var legacyIDs = legacyRawID == id ? [] : [legacyRawID]
                let oldMain = self.name(explicit)
                let oldFields = Dictionary((character?.fields ?? []).map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
                let oldEligible = !["女", "女性", "female"].contains(normalized(value(oldFields, keys: ["性别", "性別"])))
                    && !["女主", "女主角", "ヒロイン"].contains(normalized(value(oldFields, keys: ["身份", "角色定位"])))
                let wasOldMain = oldMain.map { normalized($0) == normalized(name) } ?? false
                if wasOldMain || (oldMain == nil && oldEligible) {
                    let explicitActor = character.map { self.actor(for: $0) } ?? ""
                    let oldActor = explicitActor.isEmpty && (wasOldMain || characters.count == 1) ? commonActor : explicitActor
                    let oldID = identity(actor: oldActor, legacySeries: legacySeries)
                    if oldID != id && !legacyIDs.contains(oldID) { legacyIDs.append(oldID) }
                }
                let assigned = roleAssignments[id] ?? roleAssignments[legacyRawID]
                let effectiveActor = assigned.map { WorkRoleCV.actor($0, overview: info, customCV: source.customCV, aliases: source.customCVAliases) }
                    ?? WorkCV.roleActor(actor, overview: info, customCV: source.customCV, singleRole: people.count == 1, customCVAliases: source.customCVAliases)
                // 明确选择的图即使不可用也不改用另一张；未选择时才沿用默认姓名匹配。
                let artworkID = [id, legacyRawID].first {
                    info.coverFollowingRoleIDs.contains($0) || info.roleImages[$0] != nil
                        || info.imagePaths[$0] != nil || info.roleArtwork[$0] != nil
                } ?? id
                let portrait = info.coverFollowingRoleIDs.contains(artworkID) ? info.cover :
                    (info.roleImages[artworkID] != nil || info.imagePaths[artworkID] != nil
                    ? info.roleArtwork[artworkID] : (info.roleArtwork[artworkID] ?? portraits.portrait(for: name)))
                let detail = PickCharacterSource(id: source.id, name: name, actor: effectiveActor, cover: portrait,
                    fields: (character?.fields ?? []).filter { !["声优", "聲優", "cv"].contains(normalized($0.label)) && !WorkRoleAppearance.isClassificationField(label: $0.label, value: $0.value) }
                        .map { PickProfileField(label: $0.label, value: $0.value) },
                    introduction: character?.description ?? "")
                if let index = indices[id] {
                    result[index].legacyIDs = Array(Set(result[index].legacyIDs + legacyIDs)).sorted()
                    if !result[index].workIDs.contains(source.id) { result[index].workIDs.append(source.id) }
                    if !result[index].sources.contains(where: { $0.id == source.id }) { result[index].sources.append(detail) }
                    if result[index].cover == nil { result[index].cover = detail.cover }
                } else {
                    indices[id] = result.count
                    result.append(PickEntry(id: id, name: name, actor: detail.actor, circle: displayedCircle, cover: detail.cover,
                        workIDs: [source.id], fields: detail.fields, introduction: detail.introduction,
                        sourceWorkID: source.id, sources: [detail], legacyIDs: legacyIDs))
                }
            }
        }
        return result
    }

    static func orderedSources(_ sources: [PickSource]) -> [PickSource] {
        guard sources.count > 1 else { return sources }
        let dated = sources.map { source in
            (source: source, date: LibraryWorkInfo.releaseDate(in: source.overview) ?? source.importedAt)
        }
        return dated.sorted { left, right in
            if left.date != right.date { return left.date > right.date }
            if left.source.importedAt != right.source.importedAt { return left.source.importedAt > right.source.importedAt }
            return left.source.id.uuidString < right.source.id.uuidString
        }.map(\.source)
    }
}
