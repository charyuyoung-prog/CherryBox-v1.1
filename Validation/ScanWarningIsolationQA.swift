import SwiftUI
import SwiftData
import UIKit
import ImageIO

@main struct ScanWarningIsolationQA: App {
    @State private var ran = false
    var body: some Scene { WindowGroup { Text("扫描与独立统计验证").task {
        guard !ran else { return }; ran = true
        do { try await ScanWarningCheck.run(); ScanWarningCheck.write("COMPLETE failures=0") }
        catch { ScanWarningCheck.write("FAIL \(error)\nCOMPLETE failures=1") }
    } } }
}
@MainActor enum ScanWarningCheck {
    static let manager = FileManager.default
    static func write(_ text: String) {
        let url = URL.documentsDirectory.appendingPathComponent("scan-warnings.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + text + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
    static func check(_ value: Bool, _ label: String) throws {
        guard value else { throw NSError(domain: label, code: 1) }; write("PASS " + label)
    }
    static func wav() -> Data {
        var data = Data()
        func ascii(_ value: String) { data.append(contentsOf: value.utf8) }
        func u16(_ value: UInt16) { var n = value.littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var n = value.littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        ascii("RIFF"); u32(320036); ascii("WAVEfmt "); u32(16); u16(1); u16(1)
        u32(8000); u32(16000); u16(2); u16(16); ascii("data"); u32(320000); data.append(Data(count: 320000)); return data
    }
    static func put(_ data: Data, _ path: String, root: URL) throws {
        let file = root.appendingPathComponent(path)
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }
    static func store() throws -> ModelContainer {
        let db = try WorkFiles.privateLibraryURL().appendingPathComponent("Database")
        try manager.createDirectory(at: db, withIntermediateDirectories: true)
        let schema = Schema([Work.self, Track.self, WorkList.self, WorkListItem.self, TrackCollection.self, TrackCollectionItem.self, PickProfile.self, PickTagLibraryRecord.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration("ScanWarningIsolation", schema: schema, url: db.appendingPathComponent("ScanWarningIsolation.store"), cloudKitDatabase: .none)])
    }

    static func run() async throws {
        guard Bundle.main.bundleIdentifier == "com.sophie.ScanWarningIsolationQA" else { throw CocoaError(.userCancelled) }
        let container = try store(), context = ModelContext(container)
        context.autosaveEnabled = false
        let root = try WorkFiles.libraryURL()
        let outer = "RJ910001_外层", inner = "RJ910002_内层"
        try put(wav(), outer + "/" + inner + "/01.wav", root: root)
        var scanned = try PendingWorkScan.scan(root)
        let entry = try require(scanned.entries.first { $0.id == outer })
        try check(entry.code == "RJ910001", "outer code wins over nested code")
        try check(entry.audioFileCount == 1 && entry.codeWarning != nil, "conflicting codes preserve all audio and produce a warning")
        try check(scanned.issues.isEmpty, "multiple codes are not blocking issues")
        let single = try PendingWorkScan.scan(root.appendingPathComponent(outer), singleWork: true)
        try check(single.entries.count == 1 && single.entries.first?.code == entry.code && single.issues.isEmpty,
                  "archive revalidation accepts the same warned source")
        // 重命名必须重新读取目录，旧提示不能延续。
        try manager.moveItem(at: root.appendingPathComponent(outer + "/" + inner), to: root.appendingPathComponent(outer + "/音频"))
        scanned = try PendingWorkScan.scan(root)
        let renamed = try require(scanned.entries.first { $0.id == outer })
        try check(renamed.codeWarning == nil && renamed.code == "RJ910001", "rename removes obsolete multiple-code warning")
        let renamedOuter = "RJ910003_改名"
        try manager.moveItem(at: root.appendingPathComponent(outer), to: root.appendingPathComponent(renamedOuter))
        scanned = try PendingWorkScan.scan(root)
        try check(!scanned.entries.contains { $0.id == outer } && scanned.entries.first { $0.id == renamedOuter }?.code == "RJ910003",
                  "rescan replaces old folder path and code")
        // 本批重复和已有编号重复均由明确继续创建两套UUID，而不是按RJ继承。
        try put(wav(), "RJ920001_甲/01.wav", root: root)
        try put(wav(), "RJ920001_乙/01.wav", root: root)
        scanned = try PendingWorkScan.scan(root)
        let duplicates = scanned.entries.filter { $0.code == "RJ920001" }.sorted { $0.id < $1.id }
        try check(duplicates.count == 2, "same-code folders remain two scan entries")
        for item in duplicates { try await PendingWorkImport.run(item, context: context, allowDuplicate: true, inPlace: true) }
        let works = try context.fetch(FetchDescriptor<Work>()).filter { WorkSalesIdentityStore.identity(for: $0)?.code == "RJ920001" }
        try check(works.count == 2 && Set(works.map(\.id)).count == 2, "confirmed duplicates create independent work IDs")
        try check(Set(works.map(\.mediaDirectory)).count == 2, "duplicate works keep independent source bindings")
        let first = works[0], second = works[1]
        let a = try require(first.localTracks.first), b = try require(second.localTracks.first)
        try check(a.id != b.id && a.work?.id == first.id && b.work?.id == second.id, "same-name tracks have independent IDs and owners")
        a.listeningPosition = 3; a.playbackSeconds = 7
        b.listeningPosition = 11; b.playbackSeconds = 19
        a.listeningDays = try JSONEncoder().encode([ListeningDay(day: "2026-12-02", seconds: 7)])
        b.listeningDays = try JSONEncoder().encode([ListeningDay(day: "2026-12-02", seconds: 19)])
        try context.save()
        try check(WorkListeningStore.history(first).seconds == 7 && WorkListeningStore.history(second).seconds == 19,
                  "same-code works have independent cumulative listening")
        try check(WorkListeningStore.history(first).days["2026-12-02"] == 7
                  && WorkListeningStore.history(second).days["2026-12-02"] == 19, "same-code daily statistics stay separate")
        let ranks = ListeningStatistics.ranking(works, information: [:], kind: .works)
        try check(ranks.count == 2 && Set(ranks.map(\.seconds)) == Set([7.0, 19.0]), "ranking keeps both same-code works separate")
        try check(ListeningStatistics.summary(works).seconds == 26, "global total counts each isolated work once")
        let reopened = ModelContext(container)
        let savedA = try require(reopened.fetch(FetchDescriptor<Track>()).first { $0.id == a.id })
        let savedB = try require(reopened.fetch(FetchDescriptor<Track>()).first { $0.id == b.id })
        try check(savedA.listeningPosition == 3 && savedB.listeningPosition == 11, "independent progress survives a fresh context")
        let paths = Set(works.map(\.mediaDirectory))
        let next = try LibraryFolderScan.scan(linkedPaths: paths)
        try check(!next.entries.contains { $0.code == "RJ920001" }, "rescan does not re-import already-bound duplicate folders")
        try check(manager.fileExists(atPath: root.appendingPathComponent("RJ920001_甲/01.wav").path)
                  && manager.fileExists(atPath: root.appendingPathComponent("RJ920001_乙/01.wav").path), "both source audio files remain in place")
        // 多编号与仅建档组合也能继续。
        let multi = "BJ930001_商抓"
        try put(Data("text".utf8), multi + "/RJ930002_附录/说明.txt", root: root)
        let archiveEntry = try require(PendingWorkScan.scan(root).entries.first { $0.id == multi })
        try check(archiveEntry.code == "BJ930001" && archiveEntry.codeWarning != nil, "BJ outer code also supports warning and continue")
        try await PendingWorkImport.archive(archiveEntry, context: context, allowDuplicate: true, inPlace: true)
        try check(try context.fetch(FetchDescriptor<Work>()).contains { WorkSalesIdentityStore.identity(for: $0)?.code == "BJ930001" }, "archive-only saves multiple-code entry")
        // 一个外层名称本身含多个编号时，使用名称内第一个，并明确提示。
        try put(wav(), "RJ950002_RJ950001/01.wav", root: root)
        let named = try require(PendingWorkScan.scan(root).entries.first { $0.id == "RJ950002_RJ950001" })
        try check(named.code == "RJ950002" && named.codeWarning != nil, "multiple codes in one name use the first displayed code with warning")
        // 明确正文的编号优先规则继续保留。
        try put(wav(), "RJ960001_资料/RJ960002_子目录/01.wav", root: root)
        try put(Data("## 基本信息\n- 标题：正文标题\n- 车牌：RJ960003\n".utf8), "RJ960001_资料/作品信息.md", root: root)
        let declared = try require(PendingWorkScan.scan(root).entries.first { $0.id == "RJ960001_资料" })
        try check(declared.code == "RJ960003" && declared.codeWarning != nil, "explicit metadata code remains authoritative and folder conflict still warns")
        // 其他条件尚待用户审核，继续保留。
        try manager.createDirectory(at: root.appendingPathComponent("RJ970001_空/RJ970002"), withIntermediateDirectories: true)
        let empty = try PendingWorkScan.scan(root)
        try check(!empty.entries.contains { $0.id.hasPrefix("RJ970001_空") }
                  && empty.issues.contains { $0.id == "RJ970001_空" && $0.message.contains("空文件夹") }, "empty-folder condition stays unchanged")
        // 封面损坏不再阻断媒体：新建时采用内置图。
        try put(wav(), "RJ980001_坏封面/01.wav", root: root)
        try put(Data("broken cover".utf8), "RJ980001_坏封面/cover.png", root: root)
        let badCoverEntry = try require(PendingWorkScan.scan(root).entries.first { $0.id == "RJ980001_坏封面" })
        try await PendingWorkImport.run(badCoverEntry, context: context, inPlace: true)
        let badCoverWork = try require(context.fetch(FetchDescriptor<Work>()).first { $0.libraryScanPath == badCoverEntry.boundPath })
        let builtin = try require(WorkMetadataArchive.read(badCoverWork.overviewArchive)?.coverImage)
        try check(badCoverWork.localTracks.count == 1, "broken cover does not block playable audio import")
        try check(CGImageSourceCreateWithURL(try builtin.url() as CFURL, nil) != nil, "broken cover falls back to a valid archived builtin image")
        try check(try Data(contentsOf: root.appendingPathComponent("RJ980001_坏封面/cover.png")) == Data("broken cover".utf8), "fallback leaves original cover untouched")
        // 仅建档也不要求封面成功。
        try put(Data("broken cover".utf8), "RJ980002_仅建档/cover.png", root: root)
        let badArchiveEntry = try require(PendingWorkScan.scan(root).entries.first { $0.id == "RJ980002_仅建档" })
        try await PendingWorkImport.archive(badArchiveEntry, context: context, inPlace: true)
        try check(try context.fetch(FetchDescriptor<Work>()).contains { $0.libraryScanPath == badArchiveEntry.boundPath }, "archive-only creation also accepts a broken cover")
        // 测试专用目录制造封面写入失败，不影响数据库；恢复旧测试图片目录。
        let images = ArchiveAssets.root().appendingPathComponent("Works")
        let savedImages = ArchiveAssets.root().appendingPathComponent("Works-saved-for-test")
        try manager.moveItem(at: images, to: savedImages)
        do {
            try Data("test-only write obstruction".utf8).write(to: images)
            try put(wav(), "RJ980003_封面无法保存/01.wav", root: root)
            let noImageEntry = try require(PendingWorkScan.scan(root).entries.first { $0.id == "RJ980003_封面无法保存" })
            try await PendingWorkImport.run(noImageEntry, context: context, inPlace: true)
            let noImageWork = try require(context.fetch(FetchDescriptor<Work>()).first { $0.libraryScanPath == noImageEntry.boundPath })
            try check(noImageWork.localTracks.count == 1 && WorkMetadataArchive.read(noImageWork.overviewArchive)?.coverImage == nil,
                      "builtin image write failure still saves work and playable tracks")
            var bare = WorkOverview(); bare.fields = ["标题": "无图文字档案", "车牌": "RJ980004"]
            let bareWork = try PendingWorkImport.saveArchive(bare, context: context)
            try check(WorkMetadataArchive.read(bareWork.overviewArchive)?.coverImage == nil, "archive database save remains usable when image writes fail")
            try manager.removeItem(at: images)
            try manager.moveItem(at: savedImages, to: images)
        } catch {
            try? manager.removeItem(at: images)
            try? manager.moveItem(at: savedImages, to: images)
            throw error
        }
        try check(try builtin.url().checkResourceIsReachable(), "existing adopted image references remain intact after fallback tests")
        // 用户主动取消仍应终止，不能被封面容错吞掉。
        let cancelled = Task.detached { () throws -> WorkCoverArchiveStore.Prepared in
            try Task.checkCancellation()
            return try WorkCoverArchiveStore.prepareImport(owner: UUID(), directory: badCoverEntry.boundPath,
                archive: WorkMetadataArchive(WorkOverview()), usesBuiltinFallback: true)
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; throw NSError(domain: "cancellation swallowed", code: 1) }
        catch is CancellationError { write("PASS cover fallback preserves cancellation") }
        // 无编号容器继续按子目录分开，不改变其他识别规则。
        try put(wav(), "容器/RJ940001/01.wav", root: root)
        try put(wav(), "容器/RJ940002/01.wav", root: root)
        let grouped = try PendingWorkScan.scan(root)
        try check(grouped.entries.filter { $0.id.hasPrefix("容器/") }.count == 2, "uncoded containers still discover separate child works")
        try check(!grouped.entries.contains { $0.id == "容器" }, "uncoded container does not merge independent works")
        try await verifySourceRefresh(context)
        try await verifyInheritanceModes(context)
        try await verifyMediaRecordBoundary(context)
        try await verifySameStemFormats(context)
    }
    static func picture(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).pngData { c in color.setFill(); c.fill(CGRect(x: 0, y: 0, width: 24, height: 24)) }
    }
    static func sourceInfo(_ title: String, roles: [String], code: String = "RJ991001", audioPath: String? = nil) -> Data {
        var text = "## 基本信息\n- 标题：" + title + "\n- 车牌：" + code + "\n\n## 剧情简介\n" + title + "简介\n\n## 角色介绍\n"
            + roles.map { "### " + $0 + "\n- CV：演员甲\n" + title + "人物介绍\n" }.joined(separator: "\n")
        if let audioPath { text += "\n## 音轨信息\n### 曲目\n- 音频文件：" + audioPath + "\n- 内容要素：" + title + "要素\n" }
        return Data(text.utf8)
    }
    static func verifySourceRefresh(_ context: ModelContext) async throws {
        let root = try WorkFiles.libraryURL()
        let oldName = "RJ991001_原来源", firstName = "RJ991001_新来源"
        let oldRoot = root.appendingPathComponent(oldName), firstRoot = root.appendingPathComponent(firstName)
        let red = picture(.red), blue = picture(.blue), green = picture(.green)
        try put(wav(), "旧目录/01.wav", root: oldRoot)
        try put(sourceInfo("第一版", roles: ["阿甲"], audioPath: "旧目录/01.wav"), "作品信息.md", root: oldRoot)
        try put(red, "cover.png", root: oldRoot); try put(red, "character_阿甲.png", root: oldRoot)
        try put(Data("old document".utf8), "旧附件.pdf", root: oldRoot)
        let initial = try require(PendingWorkScan.scan(root).entries.first { $0.id == oldName })
        try await PendingWorkImport.run(initial, context: context, inPlace: true)
        let work = try require(context.fetch(FetchDescriptor<Work>()).first { $0.libraryScanPath == oldName })
        let track = try require(work.localTracks.first)
        let id = track.id
        work.customTitle = "用户标题"; work.favorite = true; work.customSynopsis = "用户简介"
        track.listeningPosition = 3; track.playbackSeconds = 7
        var archive = try require(WorkMetadataArchive.read(work.overviewArchive))
        archive.userFields = ["购入价": "88"]
        archive.trackEdits = [id.uuidString: TrackMetadataEdit(title: "用户音轨名", tags: ["用户要素"])]
        work.overviewArchive = try archive.encoded(); try context.save()
        try put(wav(), "新目录/02.wav", root: firstRoot)
        try put(sourceInfo("第二版", roles: ["阿甲", "阿乙"], audioPath: "新目录/02.wav"), "作品信息.md", root: firstRoot)
        try put(blue, "cover.png", root: firstRoot); try put(blue, "character_阿甲.png", root: firstRoot)
        try put(green, "character_阿乙.png", root: firstRoot)
        try put(Data("new document".utf8), "新附件.pdf", root: firstRoot)
        let input = try WorkFolderAssociation.input(work, context: context)
        let preview = try WorkFolderAssociation.read(source: firstRoot, input: input)
        let checked = try await WorkFolderAssociation.checkFolder(preview)
        _ = try await WorkFolderAssociation.apply(checked, work: work, context: context)
        archive = try require(WorkMetadataArchive.read(work.overviewArchive))
        try check(work.officialTitle == "第二版" && archive.synopsis.contains("第二版"), "whole reassociation reads current work metadata and synopsis")
        try check(work.customTitle == "用户标题" && work.customSynopsis == "用户简介" && archive.userFields?["购入价"] == "88" && work.favorite,
                  "source reload preserves custom fields and favorites")
        let cover = try require(archive.coverImage)
        try check(try Data(contentsOf: cover.url()) == blue, "whole reassociation archives the new source cover")
        let roles = PickCatalog.build([PickSource(id: work.id, overview: archive.applying(to: WorkOverview()))])
        let addedRole = try require(roles.first { $0.name == "阿乙" })
        try check(roles.count == 2 && addedRole.sources.first?.id == work.id, "new source characters become persisted story-backed entries")
        let portrait = try require(archive.roleImages?[addedRole.id])
        try check(try Data(contentsOf: portrait.url()) == green, "new character artwork is independently archived")
        var content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.documents.contains { $0.lastPathComponent == "新附件.pdf" }
                  && !content.documents.contains { $0.lastPathComponent == "旧附件.pdf" }, "documents follow the replacement source index")
        try check(track.id == id && track.playbackSeconds == 7 && track.listeningPosition == 3, "old audio records survive whole reassociation before matching")
        let current = try require(work.localTracks.first { $0.id != id })
        try check(current.playbackSeconds == 0 && current.listeningPosition == 0 && WorkListeningStore.history(work).seconds == 7,
                  "unmatched replacement source starts individual tracks fresh while retaining the whole story history")
        try check(content.trackCount == 1 && content.duration == 20,
                  "unmatched old history never becomes additional current media")
        current.playbackSeconds = 5; current.listeningPosition = 2; try context.save()
        var match = try WorkFolderAssociation.read(source: firstRoot, input: WorkFolderAssociation.input(work, context: context),
            rematching: .init(id: id, path: ""), allowsExistingTracks: true)
        var matched = try await WorkFolderAssociation.check(match, choices: [id: "新目录/02.wav"], confirmed: true)
        _ = try await WorkFolderAssociation.apply(matched, work: work, context: context)
        try check(work.localTracks.count == 1 && track.playbackSeconds == 12 && track.listeningPosition == 3, "manual matching inherits old records and counts new listening once")
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.groups.count == 1 && content.groups.first?.path == "新目录", "matched audio groups use the new physical folder")
        try check(content.groups.first?.tracks.first?.relativePath == "旧目录/01.wav"
                  && content.groups.first?.tracks.first?.title == "用户音轨名", "folder migration preserves logical identity and custom track title")
        // 再次重新关联：基线必须是上一次匹配成功的当前对应。
        let secondRoot = URL.documentsDirectory.appendingPathComponent("下一次来源/RJ991001_第三版")
        try put(wav(), "再次新目录/03.wav", root: secondRoot)
        try put(sourceInfo("第三版", roles: ["阿甲", "阿丙"], audioPath: "再次新目录/03.wav"), "作品信息.md", root: secondRoot)
        try put(green, "cover.png", root: secondRoot)
        try put(Data("third document".utf8), "第三版附件.pdf", root: secondRoot)
        let nextPreview = try WorkFolderAssociation.read(source: secondRoot, input: WorkFolderAssociation.input(work, context: context))
        try check(nextPreview.rows.first?.currentPath == "新目录/02.wav", "next reassociation starts from the last saved mapping")
        let nextChecked = try await WorkFolderAssociation.checkFolder(nextPreview)
        _ = try await WorkFolderAssociation.apply(nextChecked, work: work, context: context)
        let nextCurrent = try require(work.localTracks.first { $0.id != id })
        nextCurrent.playbackSeconds = 4; try context.save()
        match = try WorkFolderAssociation.read(source: secondRoot, input: WorkFolderAssociation.input(work, context: context),
            rematching: .init(id: id, path: ""), allowsExistingTracks: true)
        matched = try await WorkFolderAssociation.check(match, choices: [id: "再次新目录/03.wav"], confirmed: true)
        _ = try await WorkFolderAssociation.apply(matched, work: work, context: context)
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(work.localTracks.count == 1 && track.id == id && track.playbackSeconds == 16, "second matching carries forward the last inherited counters without duplication")
        try check(content.groups.first?.path == "再次新目录" && work.officialTitle == "第三版", "second reassociation replaces folders and source metadata again")
        archive = try require(WorkMetadataArchive.read(work.overviewArchive))
        try check(try Data(contentsOf: require(archive.coverImage).url()) == green, "second reassociation replaces the last adopted cover")
        // 当前来源的主动刷新也重新读取文字、文档、角色和封面。
        try put(sourceInfo("第四版", roles: ["阿甲", "阿丁"], audioPath: "再次新目录/03.wav"), "作品信息.md", root: secondRoot)
        try put(blue, "cover.png", root: secondRoot)
        try put(red, "character_阿丁.png", root: secondRoot)
        try manager.removeItem(at: secondRoot.appendingPathComponent("第三版附件.pdf"))
        try put(Data("fourth document".utf8), "第四版附件.pdf", root: secondRoot)
        _ = try await LibraryInventoryScan.update(work, mode: .all, context: context,
            requiringLocalSelection: true, separatesRecords: true, refreshesSourceMetadata: true)
        content = try await TrackStore.loadPresentation(for: work, context: context)
        archive = try require(WorkMetadataArchive.read(work.overviewArchive))
        try check(work.officialTitle == "第四版" && archive.characters.contains("阿丁"), "explicit refresh reloads current metadata and characters")
        try check(content.documents.contains { $0.lastPathComponent == "第四版附件.pdf" }
                  && !content.documents.contains { $0.lastPathComponent == "第三版附件.pdf" }, "explicit refresh replaces stale document paths")
        try check(try Data(contentsOf: require(archive.coverImage).url()) == blue, "explicit refresh adopts the current source cover")
        try check(track.id == id && track.playbackSeconds == 16 && track.listeningPosition == 3, "source refresh leaves inherited progress and statistics intact")
        let savedArchive = work.overviewArchive
        var defaultNames = archive
        defaultNames.trackEdits?[id.uuidString]?.title = nil
        defaultNames.trackEdits?[id.uuidString]?.tags = nil
        let defaultContent = try await WorkPresentation.load(relativePath: work.mediaDirectory,
            storedTracks: [StoredTrack(id: id, relativePath: track.relativePath, duration: track.duration, defaultOrder: track.defaultOrder)],
            archivedData: defaultNames.encoded())
        try check(defaultContent.groups.first?.tracks.first?.title == "03", "unmodified audio names follow the current mapped source filename")
        try check(defaultContent.groups.first?.tracks.first?.tags == ["第四版要素"], "unmodified audio elements follow refreshed source metadata")
        try check(content.groups.first?.tracks.first?.tags == ["用户要素"], "source reread preserves explicitly edited track elements")
        try put(sourceInfo("错作品", roles: ["其他人"], code: "RJ991002"), "作品信息.md", root: secondRoot)
        do {
            _ = try await LibraryInventoryScan.update(work, mode: .all, context: context, refreshesSourceMetadata: true)
            throw NSError(domain: "conflicting source accepted", code: 1)
        } catch WorkFolderAssociation.Failure.conflict { write("PASS refresh rejects a different work identity") }
        try check(work.overviewArchive == savedArchive && work.officialTitle == "第四版", "failed source refresh preserves the last complete archive")
        let freshContext = ModelContext(try require(work.modelContext).container)
        let savedTrack = try require(freshContext.fetch(FetchDescriptor<Track>()).first { $0.id == id })
        try check(savedTrack.playbackSeconds == 16 && savedTrack.listeningPosition == 3, "consecutive inheritance survives reopening the database context")
    }
    static func verifyInheritanceModes(_ context: ModelContext) async throws {
        for restored in [false, true] {
            for mode in TrackRecordInheritance.allCases {
                let name = "RJ992001_" + mode.rawValue + (restored ? "_含迁回历史" : "_普通")
                let root = try WorkFiles.libraryURL().appendingPathComponent(name)
                try put(wav(), "新目录/01.wav", root: root)
                let work = Work(customTitle: name)
                work.mediaDirectory = name; work.libraryScanPath = name; work.trackRecordsVersion = 1
                let old = Track(work: work, relativePath: "旧目录/旧01.wav", duration: 20, defaultOrder: 0)
                let current = Track(work: work, relativePath: "新目录/01.wav", duration: 20, defaultOrder: 1)
                old.playbackSeconds = 100; old.listeningPosition = 5; old.laterPosition = 7
                current.playbackSeconds = 25; current.listeningPosition = 12; current.laterPosition = 3
                old.lastListenedAt = Date(timeIntervalSince1970: 100)
                current.lastListenedAt = Date(timeIntervalSince1970: 200)
                old.listeningDays = try JSONEncoder().encode([ListeningDay(day: "2026-12-02", seconds: 100)])
                current.listeningDays = try JSONEncoder().encode([ListeningDay(day: "2026-12-02", seconds: 25)])
                var info = WorkOverview(); info.fields = ["标题": name, "车牌": "RJ992001"]
                var archive = WorkMetadataArchive(info)
                archive.mediaFiles = ["新目录/01.wav"]
                archive.audioFilePaths = [old.relativePath: ""]
                work.overviewArchive = try archive.encoded()
                work.excludedAudioPaths = try JSONEncoder().encode([old.relativePath])
                context.insert(work); context.insert(old); context.insert(current)
                let collection = TrackCollection(name: name, position: 0)
                context.insert(collection)
                context.insert(TrackCollectionItem(collection: collection, track: current, position: 4))
                let originalList = TrackCollection(name: name + "旧列表", position: 1)
                context.insert(originalList)
                context.insert(TrackCollectionItem(collection: originalList, track: old, position: 9))
                if restored {
                    work.restoredListening = try WorkListeningStore.recovering(WorkListeningHistory(seconds: 80, days: ["2026-12-02": 80]), for: work)
                    old.playbackSeconds += 10; current.playbackSeconds += 5
                    old.listeningDays = try JSONEncoder().encode([ListeningDay(day: "2026-12-02", seconds: 110)])
                    current.listeningDays = try JSONEncoder().encode([ListeningDay(day: "2026-12-02", seconds: 30)])
                }
                try context.save()
                let oldID = old.id
                let expectedSeconds = old.playbackSeconds + (mode == .add ? current.playbackSeconds : 0)
                let expectedHistory: Double = restored ? (mode == .add ? 95 : 90) : expectedSeconds
                let preview = try WorkFolderAssociation.read(source: root, input: WorkFolderAssociation.input(work, context: context),
                    rematching: .init(id: oldID, path: ""), allowsExistingTracks: true)
                let checked = try await WorkFolderAssociation.check(preview, choices: [oldID: "新目录/01.wav"], confirmed: true)
                _ = try await WorkFolderAssociation.apply(checked, work: work, context: context, recordMode: mode)
                let label = mode.rawValue + (restored ? " restored" : " ordinary")
                try check(!WorkAudioManagementStore.excludedPaths(for: work).contains(old.relativePath),
                          label + " record inheritance does not hide currently visible source media")
                try check(old.defaultOrder == 1 && old.duration == 20, label + " inherits statistics without replacing current media order or duration")
                try check(work.localTracks.count == 1 && old.id == oldID && old.playbackSeconds == expectedSeconds,
                          label + " selects the correct cumulative records and retains identity")
                let days = ListeningHistory.decode(old.listeningDays)
                try check(days.first?.seconds == expectedSeconds && old.listeningPosition == 5,
                          label + " applies the same rule to daily records and inherits old playback position")
                try check(WorkListeningStore.history(work).seconds == expectedHistory,
                          label + " preserves restored-history baselines without double counting")
                try check(old.lastListenedAt == Date(timeIntervalSince1970: mode == .add ? 200 : 100)
                          && old.laterPosition == (mode == .add ? 3 : 7), label + " respects last-played and later-listening mode")
                try check(originalList.items.first?.track?.id == oldID && originalList.items.first?.position == 9,
                          label + " preserves the inherited old playlist membership and position")
                try check(collection.items.count == 1 && collection.items.first?.track?.id == oldID
                          && collection.items.first?.position == 4, label + " keeps collection membership after the matched record is absorbed")
            }
        }
    }
    static func verifyMediaRecordBoundary(_ context: ModelContext) async throws {
        let name = "RJ993001_媒体记录边界"
        let root = try WorkFiles.libraryURL().appendingPathComponent(name)
        try put(wav(), "当前/实际.wav", root: root)
        let work = Work(customTitle: name)
        work.mediaDirectory = name; work.libraryScanPath = name; work.trackRecordsVersion = 1
        let oldA = Track(work: work, relativePath: "旧A.wav", duration: 900, defaultOrder: 0)
        let oldB = Track(work: work, relativePath: "旧B.wav", duration: 600, defaultOrder: 1)
        let actual = Track(work: work, relativePath: "当前/实际.wav", duration: 888, defaultOrder: 2)
        oldA.playbackSeconds = 100; oldB.playbackSeconds = 200; actual.playbackSeconds = 5
        var info = WorkOverview(); info.fields = ["标题": name, "车牌": "RJ993001"]
        var archive = WorkMetadataArchive(info)
        archive.audioFilePaths = [oldA.relativePath: "", oldB.relativePath: ""]
        work.overviewArchive = try archive.encoded()
        context.insert(work); context.insert(oldA); context.insert(oldB); context.insert(actual); try context.save()
        let scanned = try await LibraryInventoryScan.update(work, mode: .all, context: context, separatesRecords: true)
        var content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 1 && abs(content.duration - 20) < 0.01 && work.audioCount == 1,
                  "one actual file stays one track and twenty seconds despite three historical record rows")
        let queue = PlaybackQueueItem.items(for: work, presentation: content)
        try check(queue.count == 1 && queue.first?.track.id == actual.id, "playback queue cannot reinsert historical records absent from current media")
        try check(actual.duration == 20 && content.missingTrackCount == 0,
                  "media scan replaces stale file duration and does not report unbound history as missing media")
        try check(scanned.missingFileCount == 0 && scanned.missing.filter(\.isUnbound).count == 2,
                  "all unmatched records remain actionable without becoming missing files")
        let editorItems = content.groups.flatMap(\.tracks)
        _ = try WorkAudioManagementStore.saveDraft(editorItems, visiblePaths: Set(editorItems.map(\.relativePath)), to: work,
            expectedPaths: Set(editorItems.map(\.relativePath)), context: context)
        try check(work.localTracks.count == 3, "editing the current media list preserves unrelated historical records")
        let alias = Track(work: work, relativePath: "Alias.wav", duration: 20, defaultOrder: actual.defaultOrder)
        context.insert(alias)
        var aliased = try require(WorkMetadataArchive.read(work.overviewArchive))
        if aliased.audioFilePaths == nil { aliased.audioFilePaths = [:] }
        aliased.audioFilePaths?[alias.relativePath] = "当前/实际.wav"
        work.overviewArchive = try aliased.encoded(); try context.save()
        let aliasContent = try await TrackStore.loadPresentation(for: work, context: context, includingRemoved: true)
        let aliasItems = aliasContent.groups.flatMap(\.tracks)
        try check(aliasItems.count == 1, "media editor coalesces two logical identities for the same actual file")
        _ = try WorkAudioManagementStore.saveDraft(aliasItems, visiblePaths: Set(aliasItems.map(\.relativePath)), to: work,
            expectedPaths: Set(aliasItems.map(\.relativePath)), context: context)
        try check(work.localTracks.count == 4, "saving a current media sort does not mistake historical or alias records for a stale list")
        try LibraryInventoryScan.removeRecord(alias.id, from: work, context: context, beforeRemoving: {})
        let total = WorkListeningStore.history(work).seconds
        _ = try await LibraryInventoryScan.update(work, mode: .all, context: context, confirmingMissing: .init(id: oldA.id, path: ""), separatesRecords: true, recordsOnly: true)
        try check(WorkListeningStore.history(work).seconds == total && work.localTracks.contains { $0.id == oldA.id },
                  "retaining an unmatched record leaves the work listening total unchanged")
        try LibraryInventoryScan.removeRecord(oldB.id, from: work, context: context, beforeRemoving: {})
        try check(WorkListeningStore.history(work).seconds == 105 && !work.localTracks.contains { $0.id == oldB.id },
                  "deleting an unmatched record removes its statistics from the work total")
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 1 && content.duration == 20, "record deletion does not change actual media count or duration")
        let actualID = actual.id
        var mediaEdits = try require(WorkMetadataArchive.read(work.overviewArchive))
        if mediaEdits.trackEdits == nil { mediaEdits.trackEdits = [:] }
        mediaEdits.trackEdits?[actualID.uuidString] = TrackMetadataEdit(title: "当前自定义名", tags: ["当前要素"])
        work.overviewArchive = try mediaEdits.encoded()
        let mediaList = TrackCollection(name: "当前媒体列表", position: 0)
        context.insert(mediaList); context.insert(TrackCollectionItem(collection: mediaList, track: actual, position: 6))
        try context.save()
        try LibraryInventoryScan.removeRecord(actualID, from: work, context: context, beforeRemoving: {})
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(!work.localTracks.contains { $0.id == actualID } && WorkListeningStore.history(work).seconds == 100,
                  "deleting a matched record removes its inherited listening counters")
        try check(content.trackCount == 1 && content.duration == 20 && content.groups.first?.tracks.first?.id != actualID,
                  "the actual file remains a single playable track with fresh zero records after record deletion")
        let freshMediaID = try require(content.groups.first?.tracks.first?.id)
        let freshMediaEdit = WorkMetadataArchive.read(work.overviewArchive)?.trackEdits?[freshMediaID.uuidString]
        try check(freshMediaEdit?.title == "当前自定义名" && freshMediaEdit?.tags == ["当前要素"], "deleting listening records preserves current media custom metadata")
        try check(mediaList.items.first?.track?.id == freshMediaID && mediaList.items.first?.position == 6,
                  "deleting listening records preserves current media playlist membership and position")
        try check(try Data(contentsOf: root.appendingPathComponent("当前/实际.wav")) == wav(), "deleting records does not alter source audio bytes")
        let moved = URL.documentsDirectory.appendingPathComponent("MovedForMissingTest.wav")
        try manager.moveItem(at: root.appendingPathComponent("当前/实际.wav"), to: moved)
        var loaded = try await TrackStore.loadPresentation(for: work, context: context)
        try check(loaded.missingTrackCount == 1, "a file disappearing after the last confirmed scan is a genuine missing-media warning")
        _ = try await LibraryInventoryScan.update(work, mode: .all, context: context, separatesRecords: true)
        loaded = try await TrackStore.loadPresentation(for: work, context: context)
        try check(loaded.trackCount == 0 && loaded.missingTrackCount == 0 && work.audioCount == 0,
                  "successful rescan adopts the new empty inventory and clears obsolete missing-media warnings")
        try check(WorkListeningStore.history(work).seconds == 100, "rescan never removes retained historical listening totals")
        try manager.moveItem(at: moved, to: root.appendingPathComponent("当前/实际.wav"))
        _ = try await LibraryInventoryScan.update(work, mode: .all, context: context, separatesRecords: true)
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 1 && content.duration == 20, "restored actual media reappears once without stacking historical rows")
        // 当前来源文件时长变动后，媒体刷新更新真实时长，不继承旧时长。
        var short = wav(); short.removeSubrange(160044..<short.count)
        var riff: UInt32 = 160036; var size: UInt32 = 160000
        withUnsafeBytes(of: &riff) { short.replaceSubrange(4..<8, with: $0) }
        withUnsafeBytes(of: &size) { short.replaceSubrange(40..<44, with: $0) }
        try short.write(to: root.appendingPathComponent("当前/实际.wav"))
        _ = try await LibraryInventoryScan.update(work, mode: .all, context: context, separatesRecords: true)
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 1 && abs(content.duration - 10) < 0.01, "same-path source replacement updates actual duration instead of adding old and new durations")
        let row = try require(content.groups.first?.tracks.first)
        let currentTrack = try require(work.localTracks.first { $0.id == row.id })
        let label = TrackRecordDisplay(id: currentTrack.id, recordedPath: currentTrack.relativePath,
            archive: WorkMetadataArchive.read(work.overviewArchive))
        try check(label.currentPath == "当前/实际.wav" && label.title == "当前自定义名" && label.defaultTitle == "实际", "record page labels use the latest saved current source")
        var index = try require(WorkMetadataArchive.read(work.overviewArchive))
        index.updateMediaIndex(files: ["新的.wav"], durations: ["新的.wav": 30])
        try check(index.mediaAudioDurations == ["新的.wav": 30], "explicit file changes replace media index paths and durations without stacking removed files")
        let proposed = WorkMetadataReview.compare(current: content.overview, proposed: info, filename: "作品信息.md", workID: work.id, customCV: nil, aliases: nil)
        try check(WorkMetadataArchive(proposed.proposed).mediaAudioDurations == content.overview.mediaAudioDurations,
                  "metadata-only review preserves the current media inventory")
        oldA.lastListenedAt = Date(timeIntervalSince1970: 4_000_000_000)
        try context.save()
        let player = PlaybackStore()
        await player.restoreLastTrack(context: context)
        try check(player.currentTrack == nil && player.error == nil && player.restorationMessage == nil && !player.offersInventoryCheck,
                  "unavailable startup restoration stays empty without alerts inventory actions or retry state")
    }
    static func verifySameStemFormats(_ context: ModelContext) async throws {
        let name = "RJ996001_同名多格式"
        let root = try WorkFiles.libraryURL().appendingPathComponent(name)
        try put(wav(), "01.wav", root: root)
        var frame = Data([0xff, 0xfb, 0x90, 0x64]); frame.append(Data(count: 413))
        var mp3 = Data(); for _ in 0..<100 { mp3.append(frame) }
        try put(mp3, "01.mp3", root: root)
        let scanned = try PendingWorkScan.scan(root, singleWork: true)
        let entry = try require(scanned.entries.first)
        try check(entry.audioFileCount == 2, "same-stem wav and mp3 are discovered as two files")
        let bound = PendingWorkScan.Entry(id: name, title: entry.title, code: entry.code, identity: entry.identity,
            overview: entry.overview, audioFileCount: entry.audioFileCount)
        try await PendingWorkImport.run(bound, context: context, inPlace: true)
        let work = try require(context.fetch(FetchDescriptor<Work>()).first { $0.mediaDirectory == name })
        let wavTrack = try require(work.localTracks.first { $0.relativePath == "01.wav" })
        let mp3Track = try require(work.localTracks.first { $0.relativePath == "01.mp3" })
        try check(work.localTracks.count == 2 && wavTrack.id != mp3Track.id, "different formats have independent persistent track identities")
        var archive = try require(WorkMetadataArchive.read(work.overviewArchive))
        let wavLabel = TrackRecordDisplay(id: wavTrack.id, recordedPath: wavTrack.relativePath, archive: archive)
        let mp3Label = TrackRecordDisplay(id: mp3Track.id, recordedPath: mp3Track.relativePath, archive: archive)
        try check(wavLabel.filename == "01.wav" && mp3Label.filename == "01.mp3", "record filenames visibly retain their distinguishing format extensions")
        try check(archive.mediaAudioDurations?.count == 2 && (mp3Track.duration ?? 0) > 0 && abs((wavTrack.duration ?? 0) - 20) < 0.01,
                  "real wav and generated valid mp3 both decode and retain distinct media durations")
        wavTrack.playbackSeconds = 10; wavTrack.listeningPosition = 1
        mp3Track.playbackSeconds = 25; mp3Track.listeningPosition = 2
        try context.save()
        var content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 2 && PlaybackQueueItem.items(for: work, presentation: content).count == 2,
                  "media presentation and playback queue never coalesce different extensions")
        let preview = try WorkFolderAssociation.read(source: root, input: WorkFolderAssociation.input(work, context: context))
        try check(preview.rows.first { $0.id == wavTrack.id }?.suggested == "01.wav"
                  && preview.rows.first { $0.id == mp3Track.id }?.suggested == "01.mp3", "exact automatic correspondence includes the full filename extension")
        let checked = try await WorkFolderAssociation.checkFolder(preview)
        _ = try await WorkFolderAssociation.apply(checked, work: work, context: context)
        try check(wavTrack.playbackSeconds == 10 && mp3Track.playbackSeconds == 25
                  && wavTrack.listeningPosition == 1 && mp3Track.listeningPosition == 2, "same-stem formats keep independent statistics and positions after exact reassociation")
        let moved = URL.documentsDirectory.appendingPathComponent("FormatIdentityRemoved.wav")
        try manager.moveItem(at: root.appendingPathComponent("01.wav"), to: moved)
        let missingWav = try WorkFolderAssociation.read(source: root, input: WorkFolderAssociation.input(work, context: context))
        try check(missingWav.rows.first { $0.id == wavTrack.id }?.suggested == nil
                  && missingWav.rows.first { $0.id == mp3Track.id }?.suggested == "01.mp3", "missing wav never automatically inherits a same-stem mp3")
        let updated = try await WorkFolderAssociation.checkFolder(missingWav)
        _ = try await WorkFolderAssociation.apply(updated, work: work, context: context)
        archive = try require(WorkMetadataArchive.read(work.overviewArchive))
        let historical = TrackRecordDisplay(id: wavTrack.id, recordedPath: wavTrack.relativePath, archive: archive)
        try check(historical.currentPath == nil && historical.filename == "01.wav", "unmatched historical records also display their original format extension")
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 1 && content.groups.first?.tracks.first?.id == mp3Track.id
                  && WorkListeningStore.history(work).seconds == 35, "only the actual remaining format plays while both histories remain counted")
        // 只有明确选择跨格式匹配时才按用户选择承接统计。
        let manual = try WorkFolderAssociation.read(source: root, input: WorkFolderAssociation.input(work, context: context),
            rematching: .init(id: wavTrack.id, path: ""), allowsExistingTracks: true)
        let chosen = try await WorkFolderAssociation.check(manual, choices: [wavTrack.id: "01.mp3"], confirmed: true)
        _ = try await WorkFolderAssociation.apply(chosen, work: work, context: context, recordMode: .add)
        content = try await TrackStore.loadPresentation(for: work, context: context)
        try check(content.trackCount == 1 && wavTrack.playbackSeconds == 35 && WorkListeningStore.history(work).seconds == 35,
                  "statistics cross formats only after explicit confirmed matching")
    }
    static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw NSError(domain: "missing fixture result", code: 1) }; return value
    }
}
