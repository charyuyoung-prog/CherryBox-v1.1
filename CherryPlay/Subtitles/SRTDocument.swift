import Foundation

nonisolated struct SubtitleCue: Identifiable, Equatable, Sendable {
    let id: Int
    let start: Double
    let end: Double
    let text: String
}

/// 字幕只在内存中解析；时间区间为 [start, end)，空档不沿用上一句。
nonisolated struct SRTDocument: Sendable {
    let cues: [SubtitleCue]
    private let latestEnds: [Double]
    private let indicesByID: [Int: Int]

    init(text: String) {
        let normalized = text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var parsed: [SubtitleCue] = []
        var lines: [String] = []
        func appendBlock() {
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { return }
            let interval = lines[index].components(separatedBy: "-->")
            guard interval.count == 2, let start = Self.timestamp(interval[0]),
                  let end = Self.timestamp(interval[1]), end > start else { return }
            let caption = lines.dropFirst(index + 1).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !caption.isEmpty else { return }
            parsed.append(SubtitleCue(id: parsed.count, start: start, end: end, text: caption))
        }
        for line in normalized.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                appendBlock(); lines.removeAll(keepingCapacity: true)
            } else { lines.append(line) }
        }
        appendBlock()
        cues = parsed.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        indicesByID = Dictionary(uniqueKeysWithValues: cues.enumerated().map { ($0.element.id, $0.offset) })
        var maximum = 0.0
        latestEnds = cues.map { maximum = max(maximum, $0.end); return maximum }
    }

    /// 当前句ID查表；字幕空档使用同一有序起点索引，不让每行各自扫描整段字幕。
    func readingIndex(at seconds: Double, currentCueID: Int?) -> Int? {
        if let currentCueID, let index = indicesByID[currentCueID] { return index }
        guard !cues.isEmpty else { return nil }
        return max(0, precedingIndex(at: seconds))
    }

    private func precedingIndex(at seconds: Double) -> Int {
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= seconds { low = middle + 1 } else { high = middle }
        }
        return low - 1
    }

    func currentCue(at seconds: Double) -> SubtitleCue? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        var index = precedingIndex(at: seconds)
        // 重叠区间选择开始时间最近的有效句；后一句结束后仍可回到未结束的前一句。
        while index >= 0, latestEnds[index] > seconds {
            if cues[index].end > seconds { return cues[index] }
            index -= 1
        }
        return nil
    }

    static func load(url: URL) throws -> SRTDocument {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 10 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        return try SRTDocument(data: Data(contentsOf: url))
    }

    init(data: Data) throws {
        guard data.count <= 10 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else { text = String(data: data, encoding: .utf8) }
        guard let text else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        self.init(text: text)
    }

    private static func timestamp(_ raw: String) -> Double? {
        guard let token = raw.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        var parts = token.replacingOccurrences(of: ".", with: ",").split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2 { parts.insert("0", at: 0) }
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }),
              parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber),
              let hours = Double(parts[0]), let minutes = Double(parts[1]), minutes < 60 else { return nil }
        let last = parts[2].split(separator: ",", omittingEmptySubsequences: false)
        guard last.count == 2, last[0].allSatisfy(\.isNumber), !last[0].isEmpty,
              (1...3).contains(last[1].count), last[1].allSatisfy(\.isNumber),
              let seconds = Double(last[0]), seconds < 60, let fraction = Double("0." + last[1]) else { return nil }
        let time = hours * 3600 + minutes * 60 + seconds + fraction
        return time.isFinite ? time : nil
    }
}
