import Foundation

/// 跨详情入口复用已准备的只读页面值；版本变化才重读文件，相同在途请求合并。
actor WorkPresentationCache {
    static let shared = WorkPresentationCache()
    struct Input: Equatable, Sendable {
        let workID: UUID
        let path: String
        let records: [StoredTrack]
        let archive: Data?
        let coalescing: Bool
        let revision: UInt64
    }
    private struct Entry { let input: Input; let value: WorkPresentation; var used: UInt64 }
    private struct Flight { let id: UUID; let input: Input; let task: Task<WorkPresentation, Error> }
    private var entries: [String: Entry] = [:]
    private var flights: [String: Flight] = [:]
    private var clock: UInt64 = 0
    private(set) var loadCount = 0
    func clear() {
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll(); entries.removeAll()
    }
    func load(_ input: Input) async throws -> WorkPresentation {
        try Task.checkCancellation()
        clock &+= 1
        let key = input.workID.uuidString + ":" + input.path + (input.coalescing ? ":visible" : ":all")
        if let entry = entries[key], entry.input == input {
            let check = Task.detached(priority: .userInitiated) {
                try WorkPresentation.checkingAvailability(entry.value, directory: input.path)
            }
            let value = try await withTaskCancellationHandler { try await check.value } onCancel: { check.cancel() }
            if entries[key]?.input == input { entries[key] = Entry(input: input, value: value, used: clock) }
            return value
        }
        let flight: Flight
        if let existing = flights[key], existing.input == input { flight = existing }
        else {
            flight = Flight(id: UUID(), input: input, task: Task.detached(priority: .userInitiated) {
                try await WorkPresentation.load(relativePath: input.path, storedTracks: input.records,
                    archivedData: input.archive, coalescingFileAliases: input.coalescing)
            })
            flights[key] = flight; loadCount += 1
        }
        do {
            let value = try await flight.task.value
            // 旧请求不得覆盖同作品的新版本。
            if flights[key]?.id == flight.id {
                flights[key] = nil
                entries[key] = Entry(input: input, value: value, used: clock)
                while entries.count > 24 || entries.values.reduce(0, { $0 + ($1.input.archive?.count ?? 0) }) > 16 * 1024 * 1024 {
                    guard let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key else { break }
                    entries[oldest] = nil
                }
            }
            try Task.checkCancellation()
            return value
        } catch {
            if flights[key]?.id == flight.id { flights[key] = nil }
            throw error
        }
    }
}
