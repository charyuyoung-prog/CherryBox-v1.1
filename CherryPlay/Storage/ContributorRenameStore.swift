import Foundation
import SwiftData

/// 作者改名写入现有作品覆盖字段；不改官方原文，不复制作品／音轨或建立第二份媒体。
@MainActor enum ContributorRenameStore {
    nonisolated enum Kind: String, Sendable { case cv, circle }
    nonisolated struct Input: Equatable, Sendable {
        let id: UUID
        let archive: Data?
        let cv: String?
        let aliases: Data?
        let roles: Data?
        let title: String
        @MainActor init(_ work: Work) {
            id = work.id; archive = work.overviewArchive; cv = work.customCV
            aliases = work.customCVAliases; roles = work.customRoleCVs
            title = work.customTitle.isEmpty ? work.officialTitle : work.customTitle
        }
        func matches(_ other: Self) -> Bool {
            id == other.id && archive == other.archive && cv == other.cv && aliases == other.aliases && roles == other.roles
        }
    }
    nonisolated struct Change: Sendable {
        let before: Input
        let archive: Data?
        let cv: String?
        let aliases: Data?
        let roles: Data?
        let title: String
    }
    nonisolated struct Plan: Sendable {
        let kind: Kind
        let sourceID: UUID
        let allWorks: Bool
        let inputs: [Input]
        let changes: [Change]
        let renames: [String: String]
        let skipped: Int
        let coversBefore: String
        let coversAfter: String
        var related: [Change] { changes.filter { $0.before.id != sourceID } }
    }
    enum RenameError: LocalizedError {
        case stale, invalid, ambiguous, covers
        var errorDescription: String? {
            switch self {
            case .stale: "资料已变化，请重新核对本次修改范围。"
            case .invalid: "名称或 CV 对应资料无效，请检查后重试。"
            case .ambiguous: "同一旧名对应多个新名，请分次统一改名。"
            case .covers: "分类封面设置已变化或数量达到上限，请核对后重试。"
            }
        }
    }
    static func prepare(kind: Kind, source: Work, expected: Input, rows: [WorkCV.Draft], additions: String,
                        restoring: Bool, allWorks: Bool, context: ModelContext,
                        defaults: UserDefaults = .standard, sourceOverview: WorkOverview? = nil,
                        renamedAdditions: [String: String]? = nil) async throws -> Plan {
        guard !source.isDeleted, expected.matches(Input(source)) else { throw RenameError.stale }
        let works = allWorks && !restoring ? try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted } : [source]
        let sourceID = source.id
        var inputs: [Input] = []
        for (index, work) in works.enumerated() where !work.isDeleted {
            try Task.checkCancellation()
            inputs.append(Input(work))
            if index % 64 == 63 { try await Task.sleep(for: .milliseconds(1)) }
        }
        guard let captured = inputs.first(where: { $0.id == sourceID }), expected.matches(captured) else { throw RenameError.stale }
        let snapshots = inputs
        let covers = defaults.string(forKey: CategoryCoverPreferences.key) ?? ""
        let worker = Task.detached(priority: .userInitiated) {
            try build(kind: kind, sourceID: sourceID, inputs: snapshots, rows: rows, additions: additions,
                      restoring: restoring, allWorks: allWorks && !restoring, covers: covers, sourceOverview: sourceOverview, renamedAdditions: renamedAdditions)
        }
        let plan = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        return plan
    }
    nonisolated private static func renamed(_ name: String, _ mapping: [String: String]) -> String { mapping[name] ?? name }
    nonisolated private static func title(_ input: Input, _ overview: WorkOverview) -> String {
        input.title.isEmpty ? overview.fields["标题"] ?? overview.fields["车牌"] ?? "未命名作品" : input.title
    }
    nonisolated private static func build(kind: Kind, sourceID: UUID, inputs: [Input], rows: [WorkCV.Draft], additions: String,
                                         restoring: Bool, allWorks: Bool, covers: String, sourceOverview: WorkOverview?,
                                         renamedAdditions: [String: String]?) throws -> Plan {
        guard rows.allSatisfy({ WorkCV.split($0.name).count <= 1 }), let source = inputs.first(where: { $0.id == sourceID }) else { throw RenameError.invalid }
        let sourceSummary = WorkSummaryArchive.read(source.archive)
        guard source.archive == nil || sourceSummary != nil else { throw RenameError.invalid }
        // 当前详情可能来自尚无档案快照的旧媒体目录；沿用已加载资料，不为批量匹配再读盘。
        let overview = sourceOverview ?? sourceSummary?.overview ?? WorkOverview()
        let initial: WorkCV.EditingDraft
        if kind == .cv { initial = WorkCV.editingDraft(overview: overview, customCV: source.cv, customCVAliases: source.aliases) }
        else { initial = WorkCV.EditingDraft(rows: WorkCV.split(overview.effectiveFields["社团"] ?? "").map { .init(original: $0, name: $0) }, additions: "") }
        if !restoring, (Set(rows.map(\.original)) != Set(initial.rows.map(\.original)) || rows.count != initial.rows.count) { throw RenameError.stale }
        var renames: [String: String] = [:]
        func add(_ old: String, _ new: String) throws {
            guard !old.isEmpty, !new.isEmpty, old != new else { return }
            if let previous = renames[old], previous != new {
                if allWorks { throw RenameError.ambiguous }
                return
            }
            renames[old] = new
        }
        if !restoring {
            for row in rows {
                let old = initial.rows.first { $0.original == row.original }?.name ?? row.original
                try add(old, WorkCV.split(row.name).first ?? "")
            }
            let oldAdded = WorkCV.split(initial.additions), newAdded = WorkCV.split(additions)
            if let renamedAdditions {
                for (old, new) in renamedAdditions {
                    guard oldAdded.contains(old), newAdded.contains(new) else { throw RenameError.invalid }
                    try add(old, new)
                }
            } else if oldAdded.count == 1, newAdded.count == 1 {
                try add(oldAdded[0], newAdded[0])
            }
        }
        var changes: [Change] = [], skipped = 0
        for input in inputs {
            try Task.checkCancellation()
            let summary = WorkSummaryArchive.read(input.archive)
            if input.archive != nil && summary == nil {
                if input.id == sourceID { throw RenameError.invalid }
                skipped += 1; continue
            }
            let isSource = input.id == sourceID
            let info = isSource ? overview : summary?.overview ?? WorkOverview()
            let names = kind == .cv ? WorkCV.names(overview: info, customCV: input.cv, customCVAliases: input.aliases)
                : WorkCV.split(info.effectiveFields["社团"] ?? "")
            let matching = names.filter { renames[$0] != nil }
            guard isSource || allWorks && !matching.isEmpty else { continue }
            var archive = input.archive, cv = input.cv, aliases = input.aliases, roles = input.roles
            if kind == .cv {
                if isSource && restoring { cv = nil; aliases = nil }
                else {
                    if let roles, !WorkRoleCV.valid(roles) { throw RenameError.invalid }
                    if let aliases, (try? JSONDecoder().decode([String: String].self, from: aliases)) == nil { throw RenameError.invalid }
                    let proposed = isSource ? WorkCV.editedNames(rows, additions: additions).names
                        : WorkCV.split(names.map { renamed($0, renames) }.joined(separator: "、")).joined(separator: "、")
                    var mapping = WorkCV.aliases(input.aliases)
                    // 原始锚点与旧别名都一次转换，A→B、B→C 不串行套用两次。
                    let oldMapping = mapping
                    for (key, value) in oldMapping { mapping[key] = renamed(value, renames) }
                    for (old, new) in renames where names.contains(old) { mapping[old] = new }
                    for original in WorkCV.names(overview: info, customCV: nil) {
                        let display = WorkCV.aliasTarget(original, in: oldMapping) ?? original
                        // 旧显示名可能碰巧是另一人的原始名；角色原始锚点优先保留各自对应。
                        mapping[original] = names.contains(display) ? renamed(display, renames) : display
                    }
                    if isSource { mapping.merge(WorkCV.editedNames(rows, additions: additions).aliases) { _, new in new } }
                    cv = proposed; aliases = mapping.isEmpty ? nil : try JSONEncoder().encode(mapping)
                    var assignments = WorkRoleCV.read(input.roles)
                    for (id, assignment) in assignments {
                        if case .added(let old) = assignment, let new = renames[old], names.contains(old) { assignments[id] = .added(new) }
                    }
                    if assignments != WorkRoleCV.read(input.roles) { roles = try JSONEncoder().encode(assignments) }
                }
            } else {
                let previous = WorkMetadataArchive.read(input.archive)
                guard input.archive == nil || previous != nil else { throw RenameError.invalid }
                var saved = previous ?? WorkMetadataArchive(info)
                var fields = saved.userFields ?? [:]
                if isSource && restoring { fields.removeValue(forKey: "社团") }
                else {
                    let proposed = isSource ? WorkCV.split((rows.map(\.name) + [additions]).joined(separator: "、"))
                        : WorkCV.split(names.map { renamed($0, renames) }.joined(separator: "、"))
                    fields["社团"] = proposed.joined(separator: "、")
                }
                saved.userFields = fields.isEmpty ? nil : fields
                archive = try saved.encoded()
            }
            if archive != input.archive || cv != input.cv || aliases != input.aliases || roles != input.roles {
                changes.append(Change(before: input, archive: archive, cv: cv, aliases: aliases, roles: roles, title: title(input, info)))
            }
        }
        let category: LibraryCategory = kind == .cv ? .actors : .circles
        let oldCovers = CategoryCoverPreferences.read(covers)
        var newCovers = oldCovers
        if allWorks {
            for (new, pairs) in Dictionary(grouping: renames, by: { $0.value }) {
                let target = CategoryCoverPreferences.identity(category, new)
                if oldCovers[target] != nil && renames[new] == nil { continue }
                let choices = Set(pairs.compactMap { oldCovers[CategoryCoverPreferences.identity(category, $0.key)] })
                // 多个旧分类合并且封面选择冲突时，交回分类默认回退，不随机选其中一张。
                newCovers[target] = choices.count == 1 ? choices.first : nil
            }
        }
        let encoded = newCovers == oldCovers ? covers : String(decoding: try JSONEncoder().encode(newCovers), as: UTF8.self)
        guard encoded.isEmpty || CategoryCoverPreferences.valid(encoded) else { throw RenameError.covers }
        return Plan(kind: kind, sourceID: sourceID, allWorks: allWorks, inputs: inputs, changes: changes,
                    renames: renames, skipped: skipped, coversBefore: covers, coversAfter: encoded)
    }
    nonisolated struct BatchPlan: Sendable {
        let inputs: [Input]
        let changes: [Change]
        let skipped: Int
    }
    /// 只处理明确选中的快照；沿用单作品编辑规则，后台准备后一次保存。
    static func prepareBatch(kind: Kind, inputs: [Input], additions: String, replaceExisting: Bool = false) async throws -> BatchPlan {
        try Task.checkCancellation()
        guard !inputs.isEmpty, Set(inputs.map(\.id)).count == inputs.count,
              !WorkCV.split(additions).isEmpty else { throw RenameError.invalid }
        let worker = Task.detached(priority: .userInitiated) {
            var changes: [Change] = []; var skipped = 0
            for input in inputs {
                try Task.checkCancellation()
                let summary = WorkSummaryArchive.read(input.archive)
                guard input.archive == nil || summary != nil else { throw RenameError.invalid }
                let overview = summary?.overview ?? WorkOverview()
                let names = kind == .cv ? WorkCV.names(overview: overview, customCV: input.cv, customCVAliases: input.aliases)
                    : WorkCV.split(overview.effectiveFields["社团"] ?? "")
                let incoming = kind == .cv ? WorkCV.canonicalNames(additions, aliases: WorkCV.aliases(input.aliases)) : WorkCV.split(additions)
                let unchanged = replaceExisting ? incoming == names : Set(incoming).isSubset(of: Set(names))
                guard !unchanged else { skipped += 1; continue }
                if replaceExisting && kind == .cv {
                    // 保留原始角色配对；被移出名单的 CV 由现有配对解析规则处理。
                    changes.append(Change(before: input, archive: input.archive, cv: incoming.joined(separator: "、"),
                                          aliases: input.aliases, roles: input.roles, title: title(input, overview)))
                    continue
                }
                let draft = kind == .cv ? WorkCV.editingDraft(overview: overview, customCV: input.cv, customCVAliases: input.aliases)
                    : WorkCV.EditingDraft(rows: names.map { .init(original: $0, name: $0) }, additions: "")
                let combined = WorkCV.split(([draft.additions] + incoming).joined(separator: "、")).joined(separator: "、")
                let rows = replaceExisting ? draft.rows.map { WorkCV.Draft(original: $0.original, name: "") } : draft.rows
                let plan = try build(kind: kind, sourceID: input.id, inputs: [input], rows: rows, additions: combined,
                                     restoring: false, allWorks: false, covers: "", sourceOverview: overview, renamedAdditions: [:])
                changes += plan.changes.map { change in
                    guard kind == .cv else { return change }
                    // 保留当前名单的排列，再追加新名称；不按官方原始行顺序重排。
                    return Change(before: change.before, archive: change.archive,
                                  cv: WorkCV.split((names + incoming).joined(separator: "、")).joined(separator: "、"),
                                  aliases: change.aliases, roles: change.roles, title: change.title)
                }
            }
            return BatchPlan(inputs: inputs, changes: changes, skipped: skipped)
        }
        let plan = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        return plan
    }
    /// 分类详情的勾选表示这个名称的成员关系；只修改明确变化的作品，不覆盖其他名称。
    static func prepareMembership(kind: Kind, inputs: [Input], name: String, selectedIDs: Set<UUID>) async throws -> BatchPlan {
        try Task.checkCancellation()
        guard WorkCV.split(name) == [name], Set(inputs.map(\.id)).count == inputs.count else { throw RenameError.invalid }
        let worker = Task.detached(priority: .userInitiated) {
            var changes: [Change] = [], skipped = 0
            for input in inputs {
                try Task.checkCancellation()
                let summary = WorkSummaryArchive.read(input.archive)
                guard input.archive == nil || summary != nil else { throw RenameError.invalid }
                let overview = summary?.overview ?? WorkOverview()
                let names = kind == .cv ? WorkCV.names(overview: overview, customCV: input.cv, customCVAliases: input.aliases)
                    : WorkCV.split(overview.effectiveFields["社团"] ?? "")
                let included = selectedIDs.contains(input.id)
                guard names.contains(name) != included else { skipped += 1; continue }
                let proposed = included ? names + [name] : names.filter { $0 != name }
                var archive = input.archive, cv = input.cv, aliases = input.aliases
                if kind == .cv {
                    if let roles = input.roles, !WorkRoleCV.valid(roles) { throw RenameError.invalid }
                    if let aliases, (try? JSONDecoder().decode([String: String].self, from: aliases)) == nil { throw RenameError.invalid }
                    var mapping = WorkCV.aliases(aliases)
                    // 明确选中的显示名不能被本作品旧别名悄悄换成另一位CV。
                    if included, WorkCV.canonicalNames(name, aliases: mapping) != [name] {
                        mapping[name] = name
                        aliases = try JSONEncoder().encode(mapping)
                    }
                    cv = proposed.joined(separator: "、")
                } else {
                    let previous = WorkMetadataArchive.read(input.archive)
                    guard input.archive == nil || previous != nil else { throw RenameError.invalid }
                    var saved = previous ?? WorkMetadataArchive(overview)
                    var fields = saved.userFields ?? [:]
                    fields["社团"] = proposed.joined(separator: "、")
                    saved.userFields = fields
                    archive = try saved.encoded()
                }
                changes.append(Change(before: input, archive: archive, cv: cv, aliases: aliases,
                                      roles: input.roles, title: title(input, overview)))
            }
            return BatchPlan(inputs: inputs, changes: changes, skipped: skipped)
        }
        let plan = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        return plan
    }
    static func applyBatch(_ plan: BatchPlan, context: ModelContext) throws {
        let ids = plan.inputs.map(\.id)
        let records = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { ids.contains($0.id) }))
        let live = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for input in plan.inputs {
            guard let work = live[input.id], !work.isDeleted, !work.isHidden, work.trashedAt == nil,
                  input.matches(Input(work)) else { throw RenameError.stale }
        }
        guard !plan.changes.isEmpty else { return }
        for change in plan.changes {
            guard let work = live[change.before.id] else { throw RenameError.stale }
            work.overviewArchive = change.archive; work.customCV = change.cv
            work.customCVAliases = change.aliases; work.customRoleCVs = change.roles
        }
        do { try context.save() }
        catch {
            for change in plan.changes {
                guard let work = live[change.before.id] else { continue }
                work.overviewArchive = change.before.archive; work.customCV = change.before.cv
                work.customCVAliases = change.before.aliases; work.customRoleCVs = change.before.roles
            }
            throw error
        }
    }
    static func apply(_ plan: Plan, context: ModelContext, defaults: UserDefaults = .standard) throws {
        let sourceID = plan.sourceID
        let request = plan.allWorks ? FetchDescriptor<Work>() : FetchDescriptor<Work>(predicate: #Predicate { $0.id == sourceID })
        let works = try context.fetch(request).filter { !$0.isDeleted }
        let live = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if plan.allWorks && Set(plan.inputs.map(\.id)) != Set(live.keys) { throw RenameError.stale }
        for input in plan.inputs {
            guard let work = live[input.id], input.matches(Input(work)) else { throw RenameError.stale }
        }
        guard (defaults.string(forKey: CategoryCoverPreferences.key) ?? "") == plan.coversBefore else { throw RenameError.covers }
        for change in plan.changes {
            guard let work = live[change.before.id] else { throw RenameError.stale }
            work.overviewArchive = change.archive; work.customCV = change.cv
            work.customCVAliases = change.aliases; work.customRoleCVs = change.roles
        }
        do { try context.save() }
        catch {
            for change in plan.changes {
                guard let work = live[change.before.id] else { continue }
                work.overviewArchive = change.before.archive; work.customCV = change.before.cv
                work.customCVAliases = change.before.aliases; work.customRoleCVs = change.before.roles
            }
            throw error
        }
        if plan.coversAfter != plan.coversBefore { defaults.set(plan.coversAfter, forKey: CategoryCoverPreferences.key) }
    }
}
