import Foundation

nonisolated enum ReviewExclusions {
    static let purchaseKey = "statistics.review.hiddenPurchases"
    static let listeningKey = "statistics.review.hiddenListening"

    static func decode(_ value: String) -> Set<UUID> {
        Set(value.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    static func encode(_ ids: Set<UUID>) -> String {
        ids.map(\.uuidString).sorted().joined(separator: ",")
    }
}
