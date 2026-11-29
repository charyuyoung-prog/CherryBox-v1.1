import Foundation

nonisolated struct WorkCharacter: Identifiable, Sendable {
    let id: Int
    let name: String
    let fields: [(label: String, value: String)]
    let description: String
}

/// 只整理本地文字的展示结构，不改原文，不保存角色图片或音轨简介。
nonisolated enum WorkIntroduction {
    static func withoutTrackNotes(_ text: String) -> String {
        var lines: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = clean.trimmingCharacters(in: CharacterSet(charactersIn: "# *【】"))
            if ["完整音轨简介", "完整音轨介绍", "音轨简介", "音轨介绍"].contains(title) { break }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func characters(from text: String) -> [WorkCharacter] {
        var blocks: [(heading: String, lines: [String])] = []
        var heading = ""
        var lines: [String] = []
        func append() {
            if !heading.isEmpty || !lines.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append((heading, lines))
            }
        }
        for raw in withoutTrackNotes(text).components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("### ") {
                append(); heading = String(line.dropFirst(4)); lines = []
            } else { lines.append(raw) }
        }
        append()
        return blocks.enumerated().map { index, block in
            var name = block.heading.isEmpty || block.heading == "角色" ? "角色 \(index + 1)" : block.heading
            var fields: [(label: String, value: String)] = []
            var description: [String] = []
            for raw in block.lines {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("- ") || line.hasPrefix("* "),
                   let separator = line.firstIndex(where: { $0 == "：" || $0 == ":" }) {
                    let key = String(line.dropFirst(2).prefix(upTo: separator)).trimmingCharacters(in: .whitespaces)
                    let value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
                    if key == "姓名" || key == "名字" { name = value.isEmpty ? name : value }
                    else { fields.append((key, value)) }
                } else if line == "介绍：" || line == "介绍:" { continue }
                else { description.append(raw) }
            }
            return WorkCharacter(id: index, name: name, fields: fields,
                description: description.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
