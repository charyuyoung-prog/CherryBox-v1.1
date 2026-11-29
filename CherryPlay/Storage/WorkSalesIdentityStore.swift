import Foundation
import SwiftData

@MainActor enum WorkSalesIdentityStore {
    static func identity(for work: Work) -> WorkSalesIdentity? {
        guard let fields = WorkSalesIdentity.archivedFields(work.overviewArchive) else { return nil }
        return WorkSalesIdentity.resolve(fields: fields, platform: work.salesPlatform)
    }

    static func candidates(for identity: WorkSalesIdentity, in context: ModelContext) throws -> [Work] {
        try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt == nil }))
            .filter { !$0.isDeleted && self.identity(for: $0) == identity }
            .sorted { $0.importedAt == $1.importedAt ? $0.id.uuidString < $1.id.uuidString : $0.importedAt < $1.importedAt }
    }

}
