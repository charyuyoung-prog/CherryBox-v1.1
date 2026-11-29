import Foundation

/// 采集项目写入剧情与介绍；快速建档的角色同时进入作品的角色索引。
extension DLsiteDescription {
    nonisolated func appendingIntroduction(synopsis: String, characters: String) throws -> (synopsis: String, characters: String) {
        let routed = try routedIntroduction()
        let plot = Self.appending(routed.synopsis, to: synopsis)
        var blocks: [String] = [], lines: [String] = []
        for line in characters.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("### "), !lines.isEmpty {
                blocks.append(lines.joined(separator: "\n")); lines = []
            }
            lines.append(line)
        }
        if !lines.joined().isEmpty { blocks.append(lines.joined(separator: "\n")) }
        for person in WorkIntroduction.characters(from: routed.characters) {
            if let index = blocks.firstIndex(where: { WorkIntroduction.characters(from: $0).first?.name == person.name }) {
                blocks[index] = Self.appending(person.description, to: blocks[index])
            } else {
                let fields = person.fields.map { "- " + $0.label + "：" + $0.value }
                blocks.append((["### " + person.name] + fields + [person.description]).joined(separator: "\n"))
            }
        }
        return (plot, blocks.joined(separator: "\n\n"))
    }

    private nonisolated static func appending(_ incoming: String, to existing: String) -> String {
        guard !incoming.isEmpty else { return existing }
        let old = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        if old == incoming || old.hasSuffix("\n" + incoming) { return existing }
        return old.isEmpty ? incoming : existing + "\n\n" + incoming
    }

    nonisolated func routedIntroduction() throws -> (synopsis: String, characters: String) {
        var plots: [String] = []
        var names: [String] = []
        var people: [String: [String]] = [:]
        var actors: [String: String] = [:]
        for section in sections {
            let body = section.archiveText.trimmingCharacters(in: .whitespacesAndNewlines)
            switch section.destination {
            case .synopsis:
                if !body.isEmpty { plots.append(body) }
            case .character:
                let entered = section.characterName ?? ""
                guard !entered.contains(where: { $0.isNewline }) else { throw DLsiteRoutingError.characterName }
                let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw DLsiteRoutingError.characterName }
                let name = trimmed
                if people[name] == nil { names.append(name); people[name] = [] }
                if section.createCharacter == true, let value = section.characterCV {
                    let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    let names = WorkCV.split(cleaned)
                    guard cleaned.isEmpty || (names.count == 1 && !cleaned.contains(where: \.isNewline) && cleaned.utf8.count <= 1024) else {
                        throw DLsiteRoutingError.characterCV
                    }
                    if let actor = names.first {
                        guard actors[name] == nil || actors[name] == actor else { throw DLsiteRoutingError.characterCV }
                        actors[name] = actor
                    }
                }
                if !body.isEmpty { people[name, default: []].append(body) }
            case nil: break
            }
        }
        let blocks = names.map { name in
            let header = "### " + name
            let actor = actors[name].map { ["- CV：" + $0] } ?? []
            return ([header] + actor + [(people[name] ?? []).joined(separator: "\n\n")]).joined(separator: "\n")
        }
        return (plots.joined(separator: "\n\n"), blocks.joined(separator: "\n\n"))
    }

    nonisolated func indexCollectedCharacters(in archive: inout WorkMetadataArchive, workID: UUID,
                                             customCV: String?, aliases: Data?) throws -> String? {
        var selected = self
        selected.sections = sections.filter { $0.destination == .character && $0.createCharacter == true }
        guard !selected.sections.isEmpty else { return customCV }
        let collected = WorkIntroduction.characters(from: try selected.routedIntroduction().characters)
        let existing = Set(WorkIntroduction.characters(from: archive.characters).map { PickCatalog.normalized($0.name) })
        let names = Set(collected.map { PickCatalog.normalized($0.name) }).subtracting(existing)
        guard !names.isEmpty else { return customCV }
        archive.characters = try selected.appendingIntroduction(synopsis: "", characters: archive.characters).characters
        let actors = collected.filter { names.contains(PickCatalog.normalized($0.name)) }.map { PickCatalog.actor(for: $0) }
        let cv = customCV.map { WorkCV.split(([$0] + actors).joined(separator: "、")).joined(separator: "、") }
        let overview = archive.applying(to: WorkOverview())
        let entries = PickCatalog.build([PickSource(id: workID, overview: overview, customCV: cv, customCVAliases: aliases)])
        let ids = entries.filter { names.contains(PickCatalog.normalized($0.name)) && archive.roleImages?[$0.id] == nil && archive.imagePaths?[$0.id] == nil }.map(\.id)
        if !ids.isEmpty { archive.coverFollowingRoleIDs = Set((archive.coverFollowingRoleIDs ?? []) + ids).sorted() }
        return cv
    }
}

nonisolated enum DLsiteRoutingError: LocalizedError {
    case characterName, characterCV
    var errorDescription: String? {
        switch self {
        case .characterName: "请为归档到角色的段落选择或填写一行角色姓名。"
        case .characterCV: "每位角色请填写一个 CV 名称。"
        }
    }
}
