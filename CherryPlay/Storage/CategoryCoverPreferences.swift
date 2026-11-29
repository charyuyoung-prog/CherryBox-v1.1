import Foundation
import SwiftData

nonisolated enum CategoryCoverPreferences {
    static let key = "library.categoryCovers"
    static func identity(_ category: LibraryCategory, _ name: String) -> String {
        category.rawValue + ":" + name.precomposedStringWithCanonicalMapping
    }
    static func read(_ encoded: String) -> [String: UUID] {
        guard let data = encoded.data(using: .utf8), data.count <= 2 * 1024 * 1024,
              let values = try? JSONDecoder().decode([String: UUID].self, from: data),
              values.count <= 5000, values.keys.allSatisfy({ ($0.hasPrefix("actors:") || $0.hasPrefix("circles:")) && $0.count <= 1000 }) else { return [:] }
        return values
    }
    static func valid(_ encoded: String) -> Bool {
        if encoded.isEmpty || encoded == "{}" { return true }
        return !read(encoded).isEmpty
    }
    static func selected(_ category: LibraryCategory, name: String, defaults: UserDefaults = .standard) -> UUID? {
        read(defaults.string(forKey: key) ?? "")[identity(category, name)]
    }
    static func save(_ selected: UUID?, category: LibraryCategory, name: String, relatedIDs: Set<UUID>, defaults: UserDefaults = .standard) throws {
        guard category == .actors || category == .circles, selected == nil || relatedIDs.contains(selected!) else { throw BackupError.conflict }
        var values = read(defaults.string(forKey: key) ?? "")
        values[identity(category, name)] = selected
        let encoded = String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
        guard valid(encoded) else { throw BackupError.invalid }
        defaults.set(encoded, forKey: key)
    }
    @MainActor static func cover(category: LibraryCategory, name: String, works: [Work], information: [UUID: LibraryWorkInfo], defaults: UserDefaults = .standard) -> URL? {
        let available = works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }
        if let id = selected(category, name: name, defaults: defaults), let work = available.first(where: { $0.id == id }),
           let cover = information[work.id]?.cover { return cover }
        return available.compactMap { information[$0.id]?.cover }.first
    }
}
