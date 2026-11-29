import Foundation

/// 与本地一致：只匹配同目录，SRT、VTT、LRC依次优先；兼容音轨.srt和音轨.wav.srt。
nonisolated struct OpenListSubtitleIndex {
    private let entries: [String: [OpenListEntry]]
    init(files: [OpenListEntry]) {
        entries = Dictionary(grouping: files.filter { !$0.isDirectory && ["srt", "vtt", "lrc"].contains(($0.name as NSString).pathExtension.lowercased()) }, by: Self.key)
    }
    func match(_ audio: OpenListEntry) -> OpenListEntry? {
        let directory = Array(audio.path.dropLast())
        for type in ["srt", "vtt", "lrc"] {
            for base in [(audio.name as NSString).deletingPathExtension, audio.name] {
                let path = directory + [base + "." + type]
                if let candidates = entries[Self.key(path)], candidates.count == 1 { return candidates[0] }
            }
        }
        return nil
    }
    static func valid(_ subtitle: OpenListEntry, for audio: OpenListEntry) -> Bool {
        !subtitle.isDirectory && subtitle.size >= 0 && subtitle.path.last == subtitle.name
            && subtitle.path.allSatisfy(OpenListConnection.validName)
            && subtitle.path.dropLast() == audio.path.dropLast()
            && OpenListSubtitleIndex(files: [subtitle]).match(audio) != nil
    }
    private static func key(_ entry: OpenListEntry) -> String { key(entry.path) }
    private static func key(_ path: [String]) -> String {
        guard let name = path.last else { return "" }
        let ext = (name as NSString).pathExtension
        let normalizedName = (name as NSString).deletingPathExtension + "." + ext.lowercased()
        return (Array(path.dropLast()) + [normalizedName]).joined(separator: "/").precomposedStringWithCanonicalMapping
    }
}
