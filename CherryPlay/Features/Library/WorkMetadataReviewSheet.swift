import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 先检查新资料，再确认角色身份和作品 CV 对应后保存。
struct WorkMetadataReviewSheet: View {
    let work: Work
    let overview: WorkOverview
    var onSaved: () -> Void = {}
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var selectingFile = false
    @State private var isReading = false
    @State private var review: WorkMetadataReview?
    @State private var error: String?
    @State private var roleChoices: [String: String] = [:]
    @State private var cvChoices: [String: String] = [:]
    @State private var confirmed = false
    @State private var expectedArchive: Data?
    @State private var expectedCV: String?
    @State private var expectedAliases: Data?
    @State private var expectedRoleCVs: Data?

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    CompactEditorGroup("作品信息文件") {
                        Button { selectingFile = true } label: {
                            Label(review == nil ? "选择作品信息文件" : "重新选择文件", systemImage: "doc.badge.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        }.buttonStyle(.bordered).foregroundStyle(theme.palette.accent).disabled(isReading)
                        if isReading { ProgressView("正在比较资料…") }
                        if let review { Text(review.filename).font(.caption).foregroundStyle(theme.palette.secondaryText) }
                    }
                    if let review { reviewContent(review) }
                }.padding(.horizontal, 20).padding(.vertical, 12)
                    .frame(maxWidth: 750).frame(maxWidth: .infinity)
            }
            .font(.subheadline).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("更新作品资料").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .alert("未能更新资料", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .fileImporter(isPresented: $selectingFile,
                          allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText, .plainText]) { result in
                switch result {
                case .success(let url): read(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
                }
            }
        }
    }

    @ViewBuilder private func reviewContent(_ review: WorkMetadataReview) -> some View {
        if !review.warnings.isEmpty {
            CompactEditorGroup("需要核对") {
                ForEach(review.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
        if review.oldSourceCVs != review.newSourceCVs {
            CompactEditorGroup("原始 CV") {
                comparison(old: review.oldSourceCVs.joined(separator: "、"), new: review.newSourceCVs.joined(separator: "、"))
            }
        }
        if review.changes.isEmpty { CompactEditorGroup { Text("作品资料与音轨内容要素没有变化。") } }
        ForEach(review.changes) { change in
            CompactEditorGroup(change.label.replacingOccurrences(of: "基本信息 · ", with: "")) {
                if change.label == "剧情简介" || change.label == "角色介绍"
                    || max(change.previous.count, change.proposed.count) > 160 {
                    DisclosureGroup("查看内容对照") { comparison(old: change.previous, new: change.proposed) }
                } else { comparison(old: change.previous, new: change.proposed) }
            }
        }
        if !review.newRoles.isEmpty {
            CompactEditorGroup("角色对应") {
                ForEach(review.newRoles) { role in
                    Picker(role.name, selection: Binding(
                        get: { roleChoices[role.id] ?? "" },
                        set: { roleChoices[role.id] = $0; confirmed = false }
                    )) {
                        Text("请选择原角色").tag("")
                        ForEach(review.oldRoles) { old in Text("\(old.name) · \(old.actor)").tag(old.id) }
                    }
                }
            }
        }
        if expectedCV != nil && !review.newSourceCVs.isEmpty {
            CompactEditorGroup("CV 对应") {
                ForEach(review.newSourceCVs, id: \.self) { original in
                    Picker(original, selection: Binding(
                        get: { cvChoices[original] ?? "__unresolved__" },
                        set: { cvChoices[original] = $0; confirmed = false }
                    )) {
                        Text("请选择统一写法").tag("__unresolved__")
                        Text("移除对应").tag("")
                        ForEach(review.oldCVs, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
        }
        HStack(spacing: 12) {
            Button { confirmed.toggle() } label: {
                Label(confirmed ? "已确认核对" : "确认核对", systemImage: confirmed ? "checkmark.circle.fill" : "circle")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }.buttonStyle(.bordered).accessibilityValue(confirmed ? "已确认" : "未确认")
            Button { save(review) } label: {
                Label("保存更新", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }.buttonStyle(.borderedProminent).disabled(!confirmed || isReading || blockingMessage(review) != nil)
        }.font(.caption)

    }

    private func read(_ url: URL) {
        let current = overview, id = work.id, cv = work.customCV, aliases = work.customCVAliases, roleCVs = work.customRoleCVs
        let trackPaths = work.tracks.map(\.relativePath)
        expectedArchive = work.overviewArchive; expectedCV = cv; expectedAliases = aliases
        expectedRoleCVs = roleCVs
        isReading = true; error = nil; review = nil; confirmed = false
        Task {
            defer { isReading = false }
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try WorkMetadataReview.read(url, current: current, workID: id, customCV: cv, aliases: aliases, roleCVs: roleCVs, trackPaths: trackPaths)
                }.value
                roleChoices = [:]
                for role in loaded.newRoles {
                    if loaded.oldRoles.contains(where: { $0.id == role.id }) { roleChoices[role.id] = role.id }
                    else {
                        let key = simplified(role.name)
                        let candidates = loaded.oldRoles.filter { simplified($0.name) == key && $0.actor == role.actor && $0.circle == role.circle }
                        if candidates.count == 1 { roleChoices[role.id] = candidates[0].id }
                    }
                }
                let mappings = WorkCV.aliases(aliases)
                cvChoices = Dictionary(uniqueKeysWithValues: loaded.newSourceCVs.map { original in
                    (original, mappings[original] ?? (loaded.oldCVs.contains(original) ? original : "__unresolved__"))
                })
                review = loaded
            } catch { self.error = error.localizedDescription }
        }
    }

    private func simplified(_ name: String) -> String {
        PickCatalog.normalized(name.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? name)
    }

    private func save(_ review: WorkMetadataReview) {
        do {
            try WorkMetadataUpdateStore.save(review, for: work, roles: roleChoices, cvAliases: cvChoices,
                expectedArchive: expectedArchive, expectedCV: expectedCV, expectedAliases: expectedAliases, expectedRoleCVs: expectedRoleCVs, in: context)
            player.refreshWorkTitle(for: work)
            dismiss(); onSaved()
        } catch { self.error = error.localizedDescription; confirmed = false }
    }

    private func blockingMessage(_ review: WorkMetadataReview) -> String? {
        let old = review.current.fields["车牌"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let new = review.proposed.fields["车牌"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if old.isEmpty || old.caseInsensitiveCompare(new) != .orderedSame {
            return "车牌不同，不能更新到当前作品。请重新选择对应的作品信息文件。"
        }
        if !Set(review.current.fields.keys).isSubset(of: Set(review.proposed.fields.keys))
            || (!review.current.synopsis.isEmpty && review.proposed.synopsis.isEmpty)
            || (!review.current.characters.isEmpty && review.proposed.characters.isEmpty) {
            return "新版缺少原有字段或介绍，请补齐后重新选择文件。"
        }
        let newIDs = Set(review.newRoles.map(\.id)), oldIDs = Set(review.oldRoles.map(\.id))
        if Set(roleChoices.keys) != newIDs || roleChoices.count != oldIDs.count || Set(roleChoices.values) != oldIDs {
            return "请为每位新版角色选择不同的原角色；当前不支持新增、删除或合并角色。"
        }
        if expectedCV != nil {
            let effective = Set(review.newCVs)
            if review.newSourceCVs.contains(where: { original in
                guard let value = cvChoices[original] else { return true }
                return !value.isEmpty && !effective.contains(value)
            }) { return "请完成 CV 统一写法的对应。" }
        }
        return nil
    }

    private func comparison(old: String, new: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            comparisonLine("当前", value: old.isEmpty ? "未填写" : old)
            Divider()
            comparisonLine("新版", value: new.isEmpty ? "未提供" : new)
        }.padding(.vertical, 2)
    }

    private func comparisonLine(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).font(.caption).foregroundStyle(theme.palette.secondaryText)
                .frame(width: 32, alignment: .leading)
            Text(value).font(.caption).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
