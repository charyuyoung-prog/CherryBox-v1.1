import Foundation
import SwiftData

nonisolated struct WorkInfoRow: Identifiable {
    var id = UUID()
    var name: String
    var value: String
}

nonisolated enum WorkInfoEditing {
    static let defaults = ["销售平台", "车牌", "发售日", "更新日", "编剧", "插画", DLsiteMetadataDraft.officialPriceField, "购入价", "购入时间", "翻译"]
    static func key(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch clean {
        case DLsiteMetadataDraft.officialPriceLabel: return DLsiteMetadataDraft.officialPriceField
        case "发售日期": return "发售日"
        case "购入日期": return "购入时间"
        case "CV", "聲優": return "声优"
        case "系列名", "シリーズ": return "系列"
        default: return clean
        }
    }
    static func fields(_ overview: WorkOverview) -> [String: String] {
        var result = overview.effectiveFields
        for (alias, canonical) in [("发售日期", "发售日"), ("购入日期", "购入时间"), ("系列名", "系列"), ("シリーズ", "系列")] {
            if result[canonical] == nil { result[canonical] = result[alias] }
            result.removeValue(forKey: alias)
        }
        return result
    }
    static func isLegacySeriesField(_ name: String) -> Bool { key(name) == "系列" }

    // 旧系列资料依旧留在档案中，恢复来源和编辑其他字段时同样保留。
    private static let reserved: Set<String> = ["标题", "名称", "声优", "社团", "系列"]
    static func rows(_ overview: WorkOverview) -> [WorkInfoRow] {
        let values = fields(overview)
        let keys = defaults.filter { values[$0]?.isEmpty == false }
            + values.keys.filter { !defaults.contains($0) && !reserved.contains(key($0)) && values[$0]?.isEmpty == false }.sorted()
        // 没有基本资料、仅从目录识别编号时，为首次手填预放常用项目。
        // 已保存的用户整理沿用现有项目，不重新补回用户移除的空项。
        let hasBasicInfo = overview.fields.contains {
            !["车牌", "销售平台", "平台"].contains($0.key) && !isLegacySeriesField($0.key)
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let initial = !hasBasicInfo && overview.userFields?.isEmpty != false
            ? ["车牌", DLsiteMetadataDraft.officialPriceField, "购入价", "购入时间", "发售日", "翻译"] : []
        let names = initial + keys.filter { !initial.contains($0) }
        return names.map { WorkInfoRow(name: $0 == DLsiteMetadataDraft.officialPriceField ? DLsiteMetadataDraft.officialPriceLabel : $0, value: values[$0] ?? "") }
    }
    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for format in ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd"] {
            formatter.dateFormat = format
            if let value = formatter.date(from: clean), formatter.string(from: value) == clean { return value }
        }
        return nil
    }
    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    enum EditError: LocalizedError {
        case name, duplicate, date, price, officialPrice, changed, legacySeries
        var errorDescription: String? {
            switch self {
            case .name: "项目名称不能留空。作品名称、社团和 CV 请使用各自的编辑入口。"
            case .legacySeries: "系列字段已停用。请移除这项后再保存。"
            case .duplicate: "项目名称重复，请合并同一项目。"
            case .date: "日期请填写真实的年月日，例如 2026-10-09。"
            case .price: "购入价请填写大于或等于 0 的数字。"
            case .officialPrice: "DLsite原价请填写大于或等于 0 的整数。"
            case .changed: "作品资料已变化，请重新打开编辑页。"
            }
        }
    }
    @MainActor static func save(_ rows: [WorkInfoRow], work: Work, overview: WorkOverview,
                               expectedArchive: Data?, restoring: Bool = false, in context: ModelContext) throws {
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive else { throw EditError.changed }
        let previous = fields(overview)
        var values: [String: String] = [:]
        for row in rows {
            let name = key(row.name), value = row.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !isLegacySeriesField(name) else { throw EditError.legacySeries }
            guard !name.isEmpty, !reserved.contains(name) else { throw EditError.name }
            guard values[name] == nil else { throw EditError.duplicate }
            if !restoring, value != previous[name], ["发售日", "更新日", "购入时间"].contains(name), !value.isEmpty, date(value) == nil { throw EditError.date }
            if !restoring, value != previous[name], name == "购入价", !value.isEmpty, PurchaseStatistics.price(value) == nil { throw EditError.price }
            if !restoring, value != previous[name], name == DLsiteMetadataDraft.officialPriceField,
               !value.isEmpty { try validateOfficialPrice(value) }
            values[name] = value
        }
        var archive = WorkMetadataArchive.read(work.overviewArchive) ?? WorkMetadataArchive(overview)
        var edits = archive.userFields ?? [:]
        if restoring {
            edits = edits.filter { reserved.contains(key($0.key)) }
        } else {
            for name in Set(previous.keys.map(key)).union(values.keys) where !reserved.contains(name) {
                let keys = Set(archive.fields.keys.filter { key($0) == name })
                    .union(edits.keys.filter { key($0) == name })
                if let new = values[name], !new.isEmpty {
                    if new != previous[name] {
                        for alias in keys where alias != name { edits.removeValue(forKey: alias) }
                        edits[name] = new
                    }
                } else {
                    for key in keys {
                        archive.fields.removeValue(forKey: key)
                        edits.removeValue(forKey: key)
                    }
                }
            }
        }
        archive.userFields = edits.isEmpty ? nil : edits
        let old = (work.overviewArchive, work.salesPlatform)
        work.overviewArchive = try archive.encoded()
        let effective = archive.fields.merging(archive.userFields ?? [:]) { _, new in new }
        if let declared = effective["销售平台"] ?? effective["平台"] {
            let platform = declared.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            work.salesPlatform = platform.isEmpty ? nil : platform
        } else if previous["销售平台"] != nil || previous["平台"] != nil {
            work.salesPlatform = nil
        }
        do { try context.save() } catch { (work.overviewArchive, work.salesPlatform) = old; throw error }
    }
    private static func validateOfficialPrice(_ value: String) throws {
        guard let amount = Int(value), amount >= 0 else { throw EditError.officialPrice }
    }

    @MainActor static func saveStatisticsBatch(key: String, value: String, replaceExisting: Bool,
                                               inputs: [ContributorRenameStore.Input], in context: ModelContext) async throws -> Int {
        if key == "购入价" {
            guard PurchaseStatistics.price(value) != nil else { throw EditError.price }
        } else if key == DLsiteMetadataDraft.officialPriceField {
            try validateOfficialPrice(value)
        } else {
            guard ["发售日", "购入时间"].contains(key), date(value) != nil else { throw EditError.date }
        }
        let worker = Task.detached(priority: .userInitiated) {
            try inputs.compactMap { input -> (ContributorRenameStore.Input, Data)? in
                try Task.checkCancellation()
                let decoded = WorkMetadataArchive.read(input.archive)
                guard input.archive == nil || decoded != nil else { throw EditError.changed }
                var archive = decoded ?? WorkMetadataArchive(WorkOverview())
                let alias = key == "发售日" ? "发售日期" : key == "购入时间" ? "购入日期" : key
                let current = archive.userFields?[key] ?? archive.fields[key]
                    ?? archive.userFields?[alias] ?? archive.fields[alias]
                guard current != value,
                      replaceExisting || current?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false else { return nil }
                var edits = archive.userFields ?? [:]
                edits[key] = value
                archive.userFields = edits
                return (input, try archive.encoded())
            }
        }
        let changes = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        guard !changes.isEmpty else { return 0 }

        let ids = changes.map { $0.0.id }
        let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { ids.contains($0.id) }))
        let byID = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let updates = try changes.map { input, archive in
            guard let work = byID[input.id], !work.isDeleted, !work.isHidden, work.trashedAt == nil,
                  work.overviewArchive == input.archive else { throw EditError.changed }
            return (work, input.archive, archive)
        }
        for (work, _, archive) in updates { work.overviewArchive = archive }
        do { try context.save() }
        catch {
            for (work, previous, _) in updates { work.overviewArchive = previous }
            throw error
        }
        return updates.count
    }

    @MainActor static func saveAppreciation(_ text: String, work: Work, expectedArchive: Data?,
                                          overview: WorkOverview, in context: ModelContext) throws {
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive else { throw EditError.changed }
        var archive = WorkMetadataArchive.read(expectedArchive) ?? WorkMetadataArchive(overview)
        archive.appreciation = text.trimmingCharacters(in: .whitespacesAndNewlines)
        work.overviewArchive = try archive.encoded()
        do { try context.save() }
        catch { work.overviewArchive = expectedArchive; throw error }
    }

    @MainActor static func saveIntroduction(_ text: String?, characters: Bool, work: Work,
                                           expected: String?, expectedArchive: Data?, overview: WorkOverview,
                                           origins: [String: String] = [:], in context: ModelContext) throws {
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive,
              (characters ? work.customCharacters : work.customSynopsis) == expected else { throw EditError.changed }
        if characters {
            let origins = text == nil ? [:] : origins
            if origins != overview.characterIntroductionOrigins {
                var archive = WorkMetadataArchive.read(expectedArchive) ?? WorkMetadataArchive(overview)
                archive.characterIntroductionOrigins = origins.isEmpty ? nil : origins
                work.overviewArchive = try archive.encoded()
            }
            work.customCharacters = text
        } else {
            work.customSynopsis = text
        }
        do { try context.save() }
        catch {
            work.overviewArchive = expectedArchive
            if characters { work.customCharacters = expected } else { work.customSynopsis = expected }
            throw error
        }
    }
}
