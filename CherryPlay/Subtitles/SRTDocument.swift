import Foundation

nonisolated struct SubtitleCue: Identifiable, Equatable, Sendable {
    let id: Int
    let start: Double
    let end: Double
    let text: String
}

/// SRT、VTT 和逐行 LRC 只在内存中解析；时间区间为 [start, end)。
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
        // LRC 没有箭头时间区间；保留原有 SRT/VTT 解析与重叠区间行为。
        if parsed.isEmpty { parsed = Self.lrcCues(normalized) }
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

    /// LRC 每句持续到下一时间点；空时间行清屏，最后一句持续到音轨结束。
    /// 同一时间的不同文字合为一段，兼容原文与译文分别占行的文件。
    private static func lrcCues(_ text: String) -> [SubtitleCue] {
        var entries: [(time: Double, text: String, order: Int)] = []
        var offset = 0.0
        for raw in text.components(separatedBy: "\n") {
            var remainder = raw.trimmingCharacters(in: .whitespaces)
            if remainder.lowercased().hasPrefix("[offset:"), let end = remainder.firstIndex(of: "]"),
               let milliseconds = Double(remainder[remainder.index(remainder.startIndex, offsetBy: 8)..<end]),
               milliseconds.isFinite {
                offset = milliseconds / 1000
                continue
            }
            var times: [Double] = []
            while remainder.hasPrefix("["), let end = remainder.firstIndex(of: "]") {
                let token = String(remainder[remainder.index(after: remainder.startIndex)..<end])
                guard let time = lrcTimestamp(token) else { break }
                times.append(time)
                remainder = String(remainder[remainder.index(after: end)...]).trimmingCharacters(in: .whitespaces)
            }
            for time in times { entries.append((time, remainder, entries.count)) }
        }
        // 偏移量作用于整个文件，包括 offset 标签之前的句子；正值提前显示。
        entries = entries.compactMap { entry in
            let time = entry.time - offset
            return time.isFinite ? (time, entry.text, entry.order) : nil
        }.sorted { $0.time == $1.time ? $0.order < $1.order : $0.time < $1.time }
        var groups: [(time: Double, lines: [String])] = []
        for entry in entries {
            if groups.last?.time != entry.time { groups.append((entry.time, [])) }
            if !entry.text.isEmpty, !groups[groups.count - 1].lines.contains(entry.text) {
                groups[groups.count - 1].lines.append(entry.text)
            }
        }
        return groups.enumerated().compactMap { index, group in
            guard !group.lines.isEmpty else { return nil }
            let end = index + 1 < groups.count ? groups[index + 1].time : Double.infinity
            guard end > max(0, group.time) else { return nil }
            return SubtitleCue(id: index, start: max(0, group.time), end: end, text: group.lines.joined(separator: "\n"))
        }
    }

    private static func lrcTimestamp(_ token: String) -> Double? {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].allSatisfy(\.isNumber),
              let minutes = Double(parts[0]) else { return nil }
        let seconds = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(seconds.count), !seconds[0].isEmpty, seconds[0].allSatisfy(\.isNumber),
              let whole = Double(seconds[0]), whole < 60 else { return nil }
        var fraction = 0.0
        if seconds.count == 2 {
            guard (1...3).contains(seconds[1].count), seconds[1].allSatisfy(\.isNumber),
                  let value = Double("0." + seconds[1]) else { return nil }
            fraction = value
        }
        let time = minutes * 60 + whole + fraction
        return time.isFinite ? time : nil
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
