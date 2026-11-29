import SwiftUI
import UIKit
import SwiftData

/// 网页阅读与归档项目分开；一个来源段落可以摘取到多个角色。
struct DLsiteIntroductionCollector: View {
    @Binding var description: DLsiteDescription
    @Binding var projects: [DLsiteDescription.Section]
    let roleNames: [String]
    let sourceCVs: [String]
    var expandedReadingHeight: CGFloat = 200
    let translating: Bool
    let onTranslateAll: () -> Void
    @State private var expanded = false
    @State private var expandedProjects: Set<String> = []
    @State private var choosingAdd = false
    @State private var choosingRoleID: String?
    @State private var useTranslation = false
    @State private var choosingCV: String?
    @State private var savedCVs: [String] = []
    @State private var loadedCVs = false
    @State private var cvError = false
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme

    private var sourceText: String {
        description.sections.map { useTranslation ? $0.collectionText : $0.originalText }.joined(separator: "\n\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("网页全文")
                Button { useTranslation = true; onTranslateAll() } label: {
                    Text("一键翻译").font(.system(size: 16))
                        .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(theme.palette.accent, in: Capsule())
                }.buttonStyle(.plain).disabled(translating).accessibilityIdentifier("dlsite.translate.all")
                Picker("阅读内容", selection: $useTranslation) {
                    Text("原文").tag(false); Text("译文").tag(true)
                }.pickerStyle(.segmented)
                VStack(spacing: 8) {
                    DLsiteSelectableText(text: sourceText)
                        .frame(height: expanded ? expandedReadingHeight : min(100, expandedReadingHeight * 0.55))
                        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                        .background { HomeSettingsCardSurface(radius: 12) }
                    expansionButton(expanded: expanded, label: expanded ? "收起全文" : "展开全文") { expanded.toggle() }
                        .accessibilityIdentifier("dlsite.reader.open")
                }.padding(8)
                    .background { RoundedRectangle(cornerRadius: 24).fill(theme.palette.accent.opacity(0.045)) }
                    .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(theme.palette.accent.opacity(0.10), lineWidth: 0.5) }

            }

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("采集项目")
                addMenu()
            ForEach($projects) { $project in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(project.destination == .character ? "角色介绍" : "剧情简介")
                            .font(.system(size: 16, weight: .semibold)).kerning(0.5)
                        Spacer()
                        Button("移除") { projects.removeAll { $0.id == project.id } }
                            .font(.system(size: 13)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }.padding(.horizontal, 20).padding(.vertical, 8)
                        .background { HomeSettingsCardSurface(radius: 12) }
                    if project.destination == .character {
                        HStack(spacing: 8) {
                            TextField("角色姓名", text: Binding(get: { project.characterName ?? "" }, set: {
                                project.characterName = $0
                                if roleNames.contains(where: { PickCatalog.normalized($0) == PickCatalog.normalized(project.characterName ?? "") }) {
                                    project.createCharacter = nil; project.characterCV = nil
                                }
                            }))
                            if !roleNames.isEmpty {
                                Button("已有角色") { choosingRoleID = project.id }
                                    .font(.system(size: 13)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                                    .background {
                                        ImmediateOptionPopover(isPresented: Binding(get: { choosingRoleID == project.id }, set: { if !$0 { choosingRoleID = nil } }), size: CGSize(width: 160, height: min(CGFloat(roleNames.count) * 44 + 12, 420))) {
                                            CompactOptionPopover(rowCount: roleNames.count) {
                                                ForEach(roleNames, id: \.self) { name in
                                                    CompactOptionRow(title: name, selected: project.characterName == name, leadingCheck: true, singleLine: true) { project.characterName = name; project.createCharacter = nil; project.characterCV = nil; choosingRoleID = nil }
                                                }
                                            }.environment(\.appTheme, theme).preferredColorScheme(theme == .night ? .dark : .light)
                                        }
                                    }
                            }
                        }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
                    }
                    TextEditor(text: Binding(get: { project.editedText ?? "" }, set: { project.editedText = $0 }))
                        .font(.system(size: 16)).scrollContentBackground(.hidden)
                        .frame(height: expandedProjects.contains(project.id) ? expandedReadingHeight : min(100, expandedReadingHeight * 0.55))
                        .padding(20).background { HomeSettingsCardSurface(radius: 12) }
                        .accessibilityLabel("填写或粘贴采集内容")
                        .accessibilityIdentifier("dlsite.project.body." + project.id)
                    expansionButton(expanded: expandedProjects.contains(project.id), label: expandedProjects.contains(project.id) ? "收起编辑" : "展开编辑") {
                        if !expandedProjects.insert(project.id).inserted { expandedProjects.remove(project.id) }
                    }.accessibilityIdentifier("dlsite.project.expand." + project.id)
                    if project.destination == .character {
                        characterCreation($project)
                    }
                }.font(.system(size: 16)).padding(8)
                    .background { RoundedRectangle(cornerRadius: 24).fill(theme.palette.accent.opacity(0.045)) }
                    .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(theme.palette.accent.opacity(0.10), lineWidth: 0.5) }
            }
            }
        }
    }
    @ViewBuilder private func characterCreation(_ project: Binding<DLsiteDescription.Section>) -> some View {
        let value = project.wrappedValue
        let name = PickCatalog.normalized(value.characterName ?? "")
        let existing = roleNames.contains { PickCatalog.normalized($0) == name }
        let ready = !name.isEmpty && !value.collectionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if value.createCharacter == true || (ready && !existing) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("快速创建角色", isOn: Binding(get: { project.wrappedValue.createCharacter == true }, set: {
                    project.wrappedValue.createCharacter = $0
                })).disabled(!ready || existing)
                if value.createCharacter == true {
                    cvField(project)
                    Text("保存作品资料时创建，角色图沿用作品封面。")
                        .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                }
            }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
        }
    }

    private func cvField(_ project: Binding<DLsiteDescription.Section>) -> some View {
        let value = project.wrappedValue
        let choices = WorkCV.split((sourceCVs + savedCVs).joined(separator: "、"))
        return HStack(spacing: 8) {
            TextField("填写 CV（选填）", text: Binding(get: { project.wrappedValue.characterCV ?? "" }, set: {
                project.wrappedValue.characterCV = $0
            })).autocorrectionDisabled()
            Button("已有 CV") { choosingCV = value.id }
                .font(.system(size: 13)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                .background {
                    ImmediateOptionPopover(isPresented: Binding(get: { choosingCV == value.id }, set: { if !$0 { choosingCV = nil } }),
                                           size: CGSize(width: 200, height: min(CGFloat(max(choices.count, 1)) * 44 + 12, 360))) {
                        CompactOptionPopover(rowCount: max(choices.count, 1), fitsHost: true) {
                            ForEach(choices, id: \.self) { name in
                                CompactOptionRow(title: name, selected: value.characterCV == name, leadingCheck: true, singleLine: true) {
                                    project.wrappedValue.characterCV = name
                                    choosingCV = nil
                                }
                            }
                            if choices.isEmpty {
                                Text(cvError ? "无法读取已有 CV" : loadedCVs ? "暂无已有 CV" : "正在读取…")
                                    .font(.subheadline).frame(height: 44)
                            }
                        }.environment(\.appTheme, theme).preferredColorScheme(theme == .night ? .dark : .light)
                    }
                }
        }.task(id: choosingCV == value.id) {
            guard choosingCV == value.id, !loadedCVs else { return }
            do {
                let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil }))
                let snapshots = HomeGreetingCatalog.Snapshot.unique(works.filter { !$0.isDeleted })
                let result = await HomeGreetingCatalog.shared.load(snapshots, includingPeople: false, includingInformation: true)
                guard !Task.isCancelled else { return }
                savedCVs = Set(result.information.values.flatMap { $0.names(for: .actors) })
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                loadedCVs = true
            } catch { cvError = true }
        }
    }

    private func addMenu() -> some View {
        Button { choosingAdd = true } label: {
            Text("添加项目")
                .font(.system(size: 16))
                .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(theme.palette.accent, in: Capsule())
        }.buttonStyle(.plain).accessibilityIdentifier("dlsite.project.add")
            .background {
                ImmediateOptionPopover(isPresented: $choosingAdd, size: CGSize(width: 160, height: 100)) {
                    CompactOptionPopover(rowCount: 2) {
                        CompactOptionRow(title: "剧情简介", selected: false, leadingCheck: true, singleLine: true) { add(.synopsis, text: ""); choosingAdd = false }
                        CompactOptionRow(title: "角色介绍", selected: false, leadingCheck: true, singleLine: true) { add(.character, text: ""); choosingAdd = false }
                    }.environment(\.appTheme, theme).preferredColorScheme(theme == .night ? .dark : .light)
                }
            }
    }
    private func add(_ destination: DLsiteDescription.Section.Destination, text: String) {
        projects.append(.init(id: "collected-" + UUID().uuidString, title: "", elements: [], destination: destination,
                              characterName: nil, editedText: text, useOriginal: false))
    }
    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .frame(height: 16, alignment: .leading)
    }
    private func expansionButton(expanded: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 13)).foregroundStyle(theme.palette.primaryText)
                .frame(maxWidth: .infinity).frame(height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

}

private struct DLsiteSelectableText: UIViewRepresentable {
    let text: String
    @Environment(\.appTheme) private var theme
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear; view.font = .systemFont(ofSize: 13)
        view.textContainerInset = .zero; view.textContainer.lineFragmentPadding = 0
        view.isSelectable = true; view.isEditable = false; view.isScrollEnabled = true
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        view.textColor = UIColor(theme.palette.primaryText)
    }

}

extension DLsiteDescription.Section {
    nonisolated var collectionText: String {
        if useOriginal == true || (useOriginal == nil && editedText == nil) { return originalText }
        return editedText ?? elements.compactMap(\.translatedText).joined(separator: "\n\n")
    }
}
