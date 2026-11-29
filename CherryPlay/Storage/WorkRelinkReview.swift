import Foundation
import AVFoundation

nonisolated struct WorkRelinkReview: Sendable {
    struct Row: Identifiable, Sendable {
        let id: UUID
        let path: String
        let duration: Double?
        let candidateDuration: Double?
        let status: String
        let isCandidate: Bool
        let wasAvailable: Bool
        let files: [WorkRelinkFile]
    }
    struct Extra: Identifiable, Sendable {
        var id: String { audio.path }
        let audio: WorkMediaUsage.File
        let duration: Double?
        let subtitle: WorkMediaUsage.File?
        let canAdd: Bool
        let status: String
    }
    let folder: String
    let sourceCode: String
    let currentCode: String
    let sameWork: Bool
    let rows: [Row]
    let extraFiles: [String]
    var extraTracks: [Extra] = []
    var sourceAudioPaths: [String] = []
    var requiresSourceConfirmation = false
    var sourceArchive: Data? = nil
    var sourcePreview: ZIPImportPreview? = nil
    var candidates: Int { rows.filter { $0.isCandidate && !$0.wasAvailable }.count }

    static func sourceOverview(_ source: URL, preview: ZIPImportPreview? = nil) throws -> WorkOverview {
        let scan = try PendingWorkScan.scan(source, singleWork: true)
        guard scan.issues.isEmpty, scan.entries.count == 1, let entry = scan.entries.first,
              entry.id.isEmpty, let overview = entry.overview else { throw WorkRelinkReviewError.folder }
        if let preview { return try preview.validatedOverview(WorkPresentation.overview(directory: source)) }
        return overview
    }

    static func read(source: URL, directory: String, overview: WorkOverview, tracks: [StoredTrack],
                     allowMissingIdentity: Bool = false, sourcePreview: ZIPImportPreview? = nil) async throws -> Self {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let usage = try WorkMediaUsage.scan(root: source)
        guard !usage.directoryMissing, usage.skippedLinks == 0 else { throw WorkRelinkReviewError.folder }
        let original = try sourceOverview(source, preview: sourcePreview)
        let sourceCode = code(original.fields["车牌"] ?? "")
        let currentCode = code(overview.effectiveFields["车牌"] ?? "")
        let sourceIdentity = WorkSalesIdentity.resolve(fields: original.fields, platform: nil)
        let currentIdentity = WorkSalesIdentity.resolve(fields: overview.effectiveFields, platform: nil)
        let sourcePlatform = (original.fields["销售平台"] ?? original.fields["平台"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let currentPlatform = (overview.effectiveFields["销售平台"] ?? overview.effectiveFields["平台"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawSourceCode = (original.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCurrentCode = (overview.effectiveFields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let conflicts = (!rawSourceCode.isEmpty && !rawCurrentCode.isEmpty && rawSourceCode.uppercased() != rawCurrentCode.uppercased() && sourceIdentity != currentIdentity)
            || (!sourcePlatform.isEmpty && !currentPlatform.isEmpty && sourcePlatform != currentPlatform)
            || (sourceIdentity != nil && !currentPlatform.isEmpty && currentPlatform != "dlsite")
            || (currentIdentity != nil && !sourcePlatform.isEmpty && sourcePlatform != "dlsite")
        let manual = allowMissingIdentity && !conflicts && (sourceIdentity == nil || currentIdentity == nil)
        let sameWork = !conflicts && ((sourceIdentity != nil && sourceIdentity == currentIdentity) || manual)
        let audio = usage.files.filter(\.isPlayableTrack)
        let files = Dictionary(grouping: audio, by: { key($0.path) })
        let stored = Dictionary(grouping: tracks, by: { key($0.relativePath) })
        let currentRoot = directory.isEmpty ? nil : try WorkFiles.url(for: directory)
        var rows: [Row] = []
        for track in tracks.sorted(by: { $0.defaultOrder < $1.defaultOrder }) {
            try Task.checkCancellation()
            let candidates = files[key(track.relativePath)] ?? []
            let available = currentRoot.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(track.relativePath).path) } ?? false
            var candidateDuration: Double?
            var match = false
            var restoring: [WorkRelinkFile] = []
            let status: String
            if !sameWork { status = "车牌不同或未填写，不能确认同一作品" }
            else if stored[key(track.relativePath)]?.count != 1 || candidates.count > 1 { status = "路径有歧义，需要核对" }
            else if let file = candidates.first {
                let url = source.appendingPathComponent(file.path)
                let time = try? await AVURLAsset(url: url).load(.duration)
                let value = time.map(CMTimeGetSeconds)
                candidateDuration = value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                if let old = track.duration, old.isFinite, old > 0, let new = candidateDuration {
                    match = abs(old - new) <= 0.25
                    status = match ? (available ? "原媒体仍在，无需恢复" : "路径与时长一致，待核对候选") : "音轨时长不同，不能直接对应"
                    if match && !available {
                        restoring.append(try WorkRelinkFile.read(file, target: track.relativePath, root: source))
                        let all = Dictionary(grouping: usage.files, by: { key($0.path) })
                        subtitle: for ext in ["srt", "vtt", "lrc"] {
                            for includesAudioExtension in [false, true] {
                                let srcBase = includesAudioExtension ? file.path : (file.path as NSString).deletingPathExtension
                                let dstBase = includesAudioExtension ? track.relativePath : (track.relativePath as NSString).deletingPathExtension
                                let target = dstBase + "." + ext
                                if let options = all[key(srcBase + "." + ext)], options.count == 1 {
                                    if currentRoot.map({ FileManager.default.fileExists(atPath: $0.appendingPathComponent(target).path) }) != true {
                                        restoring.append(try WorkRelinkFile.read(options[0], target: target, root: source))
                                    }
                                    break subtitle
                                }
                            }
                        }
                    }
                } else { status = "缺少可核对的时长，不能直接对应" }
            } else { status = "原目录缺少此相对路径" }
            rows.append(Row(id: track.id, path: track.relativePath, duration: track.duration,
                            candidateDuration: candidateDuration, status: status, isCandidate: match, wasAvailable: available, files: restoring))
        }
        try Task.checkCancellation()
        let extras = audio.filter { stored[key($0.path)] == nil }
        let targetUsage = try currentRoot.map { try WorkMediaUsage.scan(root: $0) }
        let targetPaths = Set((targetUsage?.files.map(\.path) ?? []) + tracks.map(\.relativePath))
        let all = Dictionary(grouping: usage.files, by: { key($0.path).lowercased() })
        var extraTracks: [Extra] = []
        for file in extras {
            try Task.checkCancellation()
            let collision = targetPaths.contains { key($0).lowercased() == key(file.path).lowercased() }
            let recorded = tracks.contains { key($0.relativePath).lowercased() == key(file.path).lowercased() }
            let unique = all[key(file.path).lowercased()]?.count == 1
            let destinationReady = directory.isEmpty ? tracks.isEmpty : (targetUsage?.directoryMissing == false && targetUsage?.skippedLinks == 0)
            var canAdd = sameWork && destinationReady && !collision && unique
            let time = canAdd ? try? await AVURLAsset(url: source.appendingPathComponent(file.path)).load(.duration) : nil
            let value = time.map(CMTimeGetSeconds)
            let duration = value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            canAdd = canAdd && duration != nil
            var subtitle: WorkMediaUsage.File?
            subtitle: for ext in ["srt", "vtt", "lrc"] {
                for base in [(file.path as NSString).deletingPathExtension, file.path] {
                    if let matches = all[key(base + "." + ext).lowercased()], matches.count == 1 {
                        let candidate = matches[0]
                        if !targetPaths.contains(where: { key($0).lowercased() == key(candidate.path).lowercased() }) { subtitle = candidate }
                        break subtitle
                    }
                }
            }
            extraTracks.append(Extra(audio: file, duration: duration,
                subtitle: subtitle, canAdd: canAdd,
                status: canAdd ? "可作为新音轨追加" : (collision && !recorded
                    ? "作品目录已有此文件，请通过更新库存建立或核对音轨"
                    : (duration == nil && destinationReady && sameWork ? "音频无法读取或时长无效，暂不接入" : "路径冲突、来源有歧义或作品目录不可用，暂不接入"))))
        }
        return Self(folder: source.lastPathComponent, sourceCode: sourceCode, currentCode: currentCode,
                    sameWork: sameWork, rows: rows,
                    extraFiles: extras.map(\.path), extraTracks: extraTracks, sourceAudioPaths: audio.map(\.path),
                    requiresSourceConfirmation: manual || original.codeFromFilename == true,
                    sourceArchive: try WorkMetadataArchive(original).encoded(), sourcePreview: sourcePreview)
    }

    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }
    private static func code(_ text: String) -> String {
        WorkSalesIdentity.resolve(fields: ["车牌": text], platform: nil)?.code ?? ""
    }
}

nonisolated enum WorkRelinkReviewError: LocalizedError {
    case folder
    var errorDescription: String? { "原作品目录不存在或含符号链接。请直接选择包含作品信息和音频文件夹的完整原目录。" }
}
