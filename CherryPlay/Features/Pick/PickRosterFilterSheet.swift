import SwiftUI

/// 标签数量增长时仍使用可搜索、可滚动的多选面板；确认后一次应用。
struct PickRosterFilterSheet: View {
    let entries: [PickEntry]
    @Binding var selections: [PickTagCategory: Set<String>]
    let query: String
    let favoritesOnly: Bool
    let audioFilter: LibraryAudioFilter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.pickTagOrder) private var tagOrder
    @Environment(\.pickTagLibrary) private var tagLibrary
    @State private var draft: [PickTagCategory: Set<String>]
    @State private var category: PickTagCategory = .identity
    @State private var tagQuery = ""
    @State private var showingSearch = false
    @FocusState private var searchFocused: Bool

    init(entries: [PickEntry], selections: Binding<[PickTagCategory: Set<String>]>, query: String, favoritesOnly: Bool,
         audioFilter: LibraryAudioFilter = .all) {
        self.entries = entries; _selections = selections
        self.query = query; self.favoritesOnly = favoritesOnly
        _draft = State(initialValue: selections.wrappedValue)
        self.audioFilter = audioFilter
    }

    private var options: [PickTag] {
        PickTagLibraryStore.ordered(PickTags.options(entries, category: category), order: tagOrder).filter {
            tagQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.name.localizedStandardContains(tagQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    private var resultCount: Int {
        entries.filter {
            PickRosterBrowsing.matches($0, query: query, selections: draft, favoritesOnly: favoritesOnly)
        }.count
    }
    private var selectionCount: Int { draft.values.reduce(0) { $0 + $1.count } }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("标签筛选").font(.system(.title3, design: .serif).weight(.bold))
                Spacer()
                Button {
                    showingSearch.toggle(); searchFocused = showingSearch
                    if !showingSearch { tagQuery = "" }
                } label: { RosterToolIcon(symbol: "magnifyingglass", active: showingSearch, subdued: true) }
                    .accessibilityLabel(showingSearch ? "收起标签检索" : "检索标签")
                Button { dismiss() } label: { RosterToolIcon(symbol: "xmark", subdued: true, pageAction: true) }
                    .accessibilityLabel("关闭筛选，不应用修改")
            }.padding(.top, 16)
            if audioFilter != .all || favoritesOnly {
                HStack(spacing: 6) {
                    Text("当前筛选：")
                    Text(audioFilter.title)
                    if favoritesOnly { Label("最爱", systemImage: "heart.fill") }
                }.font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            HStack(spacing: 4) {
                ForEach(PickTagCategory.allCases) { option in
                    Button {
                        category = option; tagQuery = ""
                    } label: {
                        Text(categoryTexts.title(option)).font(.subheadline.weight(category == option ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(category == option ? theme.palette.surface : theme.palette.secondaryText)
                            .background(category == option ? theme.palette.accent : .clear, in: Capsule())
                    }.accessibilityAddTraits(category == option ? .isSelected : [])
                }
            }.padding(4).homeGlass(radius: 26, showsFlowers: false)
            if showingSearch {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                    TextField("搜索\(categoryTexts.title(category))标签", text: $tagQuery)
                        .focused($searchFocused)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !tagQuery.isEmpty {
                        Button { tagQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("清除标签搜索")
                    }
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.palette.secondaryText.opacity(0.2)).frame(height: 0.5)
                }
            }
            ScrollView {
                if options.isEmpty {
                    Text(tagQuery.isEmpty ? "还没有这一类标签" : "没有找到对应标签")
                        .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                } else {
                    PickTagLayout(spacing: 6) {
                        ForEach(options) { tag in
                            tagButton(tag)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(minHeight: 0, maxHeight: .infinity)
            .homeGlass(radius: 20, showsFlowers: false)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            VStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("已选 \(selectionCount) 项")
                    Text("·").accessibilityHidden(true)
                    Text("符合 \(resultCount) 位")
                }
                .font(.caption).foregroundStyle(theme.palette.secondaryText)
                .frame(maxWidth: .infinity)
                HStack {
                    Button { draft.removeAll() } label: {
                        filterAction("重置")
                    }
                    Spacer()
                    Button {
                        selections = draft.filter { !$0.value.isEmpty }; dismiss()
                    } label: {
                        filterAction("应用")
                    }
                    .accessibilityLabel("应用筛选")
                }
            }.padding(.bottom, 12)
        }
        .padding(.horizontal, 20)
        .foregroundStyle(theme.palette.primaryText).buttonStyle(.plain)
        .background { HomeAtmosphere() }
    }

    private func filterAction(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 16).frame(minWidth: 88, minHeight: 36)
            .foregroundStyle(theme.palette.primaryText)
            .homeGlass(radius: 18, showsFlowers: false)
            .frame(minHeight: 44).contentShape(Rectangle())
    }

    private func tagButton(_ rawTag: PickTag) -> some View {
        let tag = PickTagLibraryStore.resolved(rawTag, definitions: tagLibrary)
        let selected = draft[category]?.contains(tag.id) ?? false
        return Button {
            var values = draft[category] ?? []
            if selected { values.remove(tag.id) } else { values.insert(tag.id) }
            draft[category] = values.isEmpty ? nil : values
        } label: {
            let ink = tag.color?.ink(for: theme) ?? theme.palette.accent
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark").font(.caption2.weight(.semibold)) }
                Text(tag.name).font(.caption.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10).frame(minHeight: 30)
            .foregroundStyle(ink)
            .background(ink.opacity(selected ? 0.24 : 0.1), in: Capsule())
            .overlay { Capsule().strokeBorder(ink.opacity(selected ? 0.75 : 0.3), lineWidth: selected ? 1 : 0.5) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(tag.name).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
