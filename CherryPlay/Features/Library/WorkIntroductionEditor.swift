import SwiftUI
import SwiftData

struct WorkIntroductionEditor: View {
    let work: Work
    let overview: WorkOverview
    enum Kind {
        case synopsis, characters, appreciation

        var title: String {
            switch self {
            case .synopsis: "剧情简介"
            case .characters: "角色介绍"
            case .appreciation: "赏析"
            }
        }
    }
    let kind: Kind
    private var characters: Bool { kind == .characters }
    let onSaved: () -> Void
    private let expected: String?
    private let expectedArchive: Data?
    private let original: String
    private let originals: [PersonDraft]
    @State private var text: String
    @State private var people: [PersonDraft]
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    struct PersonDraft: Identifiable {
        let id = UUID()
        var name: String
        var body: String
        var originalIndex: Int?
    }

    init(work: Work, overview: WorkOverview, kind: Kind, onSaved: @escaping () -> Void) {
        self.work = work
        self.overview = overview
        self.kind = kind
        let characters = kind == .characters
        self.onSaved = onSaved
        let expected = characters ? work.customCharacters : work.customSynopsis
        let original = kind == .appreciation ? (overview.appreciation ?? "") : (characters ? overview.characters : overview.synopsis)
        let originals = characters ? Self.split(original) : []
        let current = kind == .appreciation ? original : (expected ?? original)
        self.expected = expected
        expectedArchive = work.overviewArchive
        self.original = original
        self.originals = originals
        _text = State(initialValue: current)
        _people = State(initialValue: characters ? Self.split(current).map { role in
            var role = role
            let key = PickCatalog.normalized(role.name)
            let source = overview.characterIntroductionOrigins[key] ?? key
            let matching = originals.indices.filter { PickCatalog.normalized(originals[$0].name) == source }
            let byBody = (matching.isEmpty ? Array(originals.indices) : matching)
                .filter { !role.body.isEmpty && originals[$0].body == role.body }
            role.originalIndex = matching.count == 1 ? matching.first : (byBody.count == 1 ? byBody.first : nil)
            return role
        } : [])
    }

    static func split(_ text: String) -> [PersonDraft] {
        var result: [PersonDraft] = [], name = "", lines: [String] = []
        func append() {
            let raw = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty || !raw.isEmpty else { return }
            let heading = name.isEmpty || name == "角色" ? "角色 \(result.count + 1)" : name
            let parsedName = WorkIntroduction.characters(from: "### " + heading + "\n" + raw).first?.name ?? heading
            let body = lines.filter { line in
                let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard clean.hasPrefix("- ") || clean.hasPrefix("* "),
                      let separator = clean.firstIndex(where: { $0 == "：" || $0 == ":" }) else { return true }
                let field = clean[clean.index(clean.startIndex, offsetBy: 2)..<separator].trimmingCharacters(in: .whitespaces)
                return field != "姓名" && field != "名字"
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(PersonDraft(name: parsedName, body: body))
        }
        for line in text.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.hasPrefix("### ") { append(); name = String(clean.dropFirst(4)); lines = [] }
            else { lines.append(line) }
        }
        append()
        return result
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if characters {
                        Text("此处仅修改故事详情页，不改变已关联的人物名片")
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        ForEach($people) { $person in
                            VStack(alignment: .leading, spacing: 8) {
                                CompactEditorGroup {
                                    TextField("人物姓名", text: $person.name)
                                        .multilineTextAlignment(.leading)
                                        .accessibilityLabel("人物姓名")
                                    Divider()
                                    TextField("人物介绍", text: $person.body, axis: .vertical)
                                        .lineLimit(4...).accessibilityLabel("角色介绍正文")
                                }
                                HStack(spacing: 12) {
                                    Button(role: .destructive) {
                                        people.removeAll { $0.id == person.id }
                                    } label: {
                                        WorkEditorSecondaryLabel("移除角色")
                                    }
                                    Button {
                                        if let index = person.originalIndex { person.body = originals[index].body }
                                    } label: {
                                        WorkEditorSecondaryLabel("恢复原始介绍")
                                    }
                                    .disabled(person.originalIndex == nil)
                                    .opacity(person.originalIndex == nil ? 0.4 : 1)
                                }.buttonStyle(.plain)
                            }
                        }
                        WorkEditorAction("添加角色") { people.append(PersonDraft(name: "", body: "")) }
                    } else {
                        CompactEditorGroup(kind.title) {
                            TextField(kind.title, text: $text, axis: .vertical)
                                .lineLimit(12...).accessibilityLabel(kind.title + "正文")
                        }
                        if kind == .synopsis { WorkEditorAction("恢复原始介绍") { text = original } }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .font(.system(size: 16))
            .scrollDismissesKeyboard(.interactively)
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("编辑" + kind.title)
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存")
                }
            }
        }
    }

    private func save() {
        if kind == .appreciation {
            do {
                try WorkInfoEditing.saveAppreciation(text, work: work, expectedArchive: expectedArchive, overview: overview, in: context)
                onSaved()
                dismiss()
            } catch { self.error = error.localizedDescription }
            return
        }
        if characters && people.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.name.contains("\n") }) {
            error = "请给每段角色介绍填写一行姓名。"
            return
        }
        let draft = characters ? people.map { person in
            let name = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let explicitName = name == "角色" ? "- 姓名：角色\n" : ""
            return "### " + name + "\n" + explicitName + person.body
        }.joined(separator: "\n\n") : text
        let matchesOriginal = characters
            ? people.map { [$0.name, $0.body] } == originals.map { [$0.name, $0.body] }
            : draft == original
        let names = people.map { PickCatalog.normalized($0.name) }
        let nameCounts = Dictionary(grouping: names, by: { $0 }).mapValues(\.count)
        let origins = Dictionary(uniqueKeysWithValues: zip(people, names).compactMap { person, name -> (String, String)? in
            guard nameCounts[name] == 1, let originalIndex = person.originalIndex else { return nil }
            let originalName = PickCatalog.normalized(originals[originalIndex].name)
            return name == originalName ? nil : (name, originalName)
        })
        do {
            try WorkInfoEditing.saveIntroduction(matchesOriginal ? nil : draft, characters: characters, work: work,
                expected: expected, expectedArchive: expectedArchive, overview: overview, origins: origins, in: context)
            onSaved()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
