import SwiftUI
import SwiftData

@main struct ContributorMembershipQA: App {
    @State private var navigation = LibraryNavigation()
    @State private var player = PlaybackStore()
    @State private var checked = false
    let container: ModelContainer
    let memberIDs: Set<UUID>
    var batch: Bool { ProcessInfo.processInfo.arguments.contains("-Batch") }
    init() {
        container = try! MembershipCheck.container()
        var members: Set<UUID> = []
        for index in 0..<3 {
            let work = Work(customTitle: ["已有成员作品", "可以新加入的作品", "另外一部作品"][index])
            var overview = WorkOverview()
            overview.fields = ["声优": index == 0 ? "测试声优名称与较长的名字" : "其他CV"]
            work.overviewArchive = try! WorkMetadataArchive(overview).encoded()
            container.mainContext.insert(work)
            if index == 0 { members.insert(work.id) }
        }
        try! container.mainContext.save()
        memberIDs = members
    }
    var body: some Scene {
        WindowGroup {
            LibraryNavigationStack(navigation: navigation) {
                if batch {
                    WorkStatisticsBatchEditor(contributorKind: .cv, membershipName: "测试声优名称与较长的名字", memberIDs: memberIDs)
                } else {
                    Text("测试目录").task {
                        if navigation.path.isEmpty {
                            navigation.path.append(.category(LibraryCategoryFilter(category: .actors, name: "测试声优名称与较长的名字")))
                        }
                    }
                }
            }.modelContainer(container).environment(player)
                .task {
                    guard !checked, !batch else { return }; checked = true
                    do { try await MembershipCheck.run(); MembershipCheck.write("COMPLETE failures=0") }
                    catch { MembershipCheck.write("FAIL \(error)\nCOMPLETE failures=1") }
                }
        }
    }
}

@MainActor enum MembershipCheck {
    static func container() throws -> ModelContainer {
        let schema = Schema([Work.self, Track.self, WorkList.self, WorkListItem.self, TrackCollection.self, TrackCollectionItem.self, PickProfile.self, PickTagLibraryRecord.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }
    static func write(_ text: String) {
        let path = URL.documentsDirectory.appendingPathComponent("membership.txt")
        let previous = (try? String(contentsOf: path, encoding: .utf8)) ?? ""
        try? (previous + text + "\n").write(to: path, atomically: true, encoding: .utf8)
    }
    static func check(_ value: Bool, _ label: String) throws {
        guard value else { throw NSError(domain: label, code: 1) }
        write("PASS " + label)
    }
    static func run() async throws {
        let store = try container(), context = store.mainContext
        let a = Work(customTitle: "原成员及其他名单"), b = Work(customTitle: "新成员"), c = Work(customTitle: "仅当前成员")
        let works = [a,b,c]
        for (index, work) in works.enumerated() {
            var overview = WorkOverview()
            overview.fields = ["声优": ["目标CV、其他CV", "其他CV", "目标CV"][index],
                               "社团": ["目标社团、其他社团", "其他社团", "目标社团"][index], "翻译": "保留"]
            work.overviewArchive = try WorkMetadataArchive(overview).encoded()
            work.customSynopsis = "保留简介"; work.favorite = true
            context.insert(work)
        }
        a.customCVAliases = try JSONEncoder().encode(["旧CV": "目标CV"])
        a.customRoleCVs = try JSONEncoder().encode(["role": WorkRoleCV.Assignment.original("旧CV")])
        let aliases = a.customCVAliases, roles = a.customRoleCVs
        let track = Track(work: a, relativePath: "01.wav", duration: 20, defaultOrder: 0)
        track.playbackSeconds = 37; track.listeningPosition = 9; context.insert(track)
        try context.save()
        let archives = works.map(\.overviewArchive)
        let cv = try await ContributorRenameStore.prepareMembership(kind: .cv, inputs: works.map(ContributorRenameStore.Input.init), name: "目标CV", selectedIDs: [b.id])
        try check(cv.changes.count == 3, "membership plan stages both additions and removals across the full library")
        try check(works.allSatisfy { $0.customCV == nil } && works.map(\.overviewArchive) == archives, "staging and cancelling without applying leave all works unchanged")
        try ContributorRenameStore.applyBatch(cv, context: context)
        try check(a.customCV == "其他CV" && b.customCV == "其他CV、目标CV", "CV membership removes only the target and appends without replacing other names")
        try check(c.customCV == "" && WorkCV.names(overview: WorkSummaryArchive.read(c.overviewArchive)!.overview, customCV: c.customCV).isEmpty, "unchecking the last CV explicitly suppresses the original source membership")
        try check(a.customCVAliases == aliases && a.customRoleCVs == roles, "membership edits retain existing CV aliases and role assignments")
        try check(works.map(\.overviewArchive) == archives && track.playbackSeconds == 37 && track.listeningPosition == 9, "CV membership leaves source snapshots and media listening records intact")
        let repeatCV = try await ContributorRenameStore.prepareMembership(kind: .cv, inputs: works.map(ContributorRenameStore.Input.init), name: "目标CV", selectedIDs: [b.id])
        try check(repeatCV.changes.isEmpty, "repeated identical CV selection is a no-op")
        let circles = try await ContributorRenameStore.prepareMembership(kind: .circle, inputs: works.map(ContributorRenameStore.Input.init), name: "目标社团", selectedIDs: [b.id])
        try ContributorRenameStore.applyBatch(circles, context: context)
        func names(_ work: Work) -> String { WorkSummaryArchive.read(work.overviewArchive)!.overview.effectiveFields["社团"] ?? "" }
        try check(names(a) == "其他社团" && names(b) == "其他社团、目标社团", "circle membership can add and remove while retaining other circles")
        try check(names(c).isEmpty, "unchecking the last circle does not restore the original source circle")
        try check(works.allSatisfy { WorkMetadataArchive.read($0.overviewArchive)?.fields["翻译"] == "保留" && $0.customSynopsis == "保留简介" && $0.favorite }, "circle edits retain unrelated archive fields and user metadata")
        let before = a.customCV
        let stale = try await ContributorRenameStore.prepareMembership(kind: .cv, inputs: [a,b].map(ContributorRenameStore.Input.init), name: "目标CV", selectedIDs: [a.id])
        b.customCV = "外部更新"
        do { try ContributorRenameStore.applyBatch(stale, context: context); throw NSError(domain: "accepted stale", code: 1) }
        catch ContributorRenameStore.RenameError.stale { }
        try check(a.customCV == before, "stale work rejects the whole save before any partial membership writes")
        let hidden = try await ContributorRenameStore.prepareMembership(kind: .cv, inputs: [.init(b)], name: "目标CV", selectedIDs: [b.id])
        b.isHidden = true
        do { try ContributorRenameStore.applyBatch(hidden, context: context); throw NSError(domain: "accepted hidden", code: 1) }
        catch ContributorRenameStore.RenameError.stale { }
        try check(b.customCV == "外部更新", "hidden work cannot be modified by an outdated selection")
        let operation = Task { try await ContributorRenameStore.prepareMembership(kind: .cv, inputs: [.init(a)], name: "目标CV", selectedIDs: [a.id]) }
        operation.cancel()
        do { _ = try await operation.value; throw NSError(domain: "accepted cancelled", code: 1) } catch is CancellationError { }
        try check(a.customCV == before, "cancelled membership preparation never writes")
        try check(LibraryCategoryFilter(category: .actors, name: "目标CV").batchContributorName == "目标CV" && LibraryCategoryFilter(category: .actors, name: "无 CV", isUnassigned: true).batchContributorName.isEmpty, "real detail names are prefilled while unassigned placeholders stay empty")
    }
}
