import Observation
import SwiftData
import SwiftUI

struct RJRecordMigrationView: View {
    @Bindable var session: RJRecordMigrationSession
    let onApply: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if session.busy {
                ProgressView("正在核对记录…")
            }
            if let plan = session.plan {
                Text("匹配到 \(plan.records.count) 部作品的收听记录和 \(plan.people.count) 份人物标签")
                if !plan.issues.isEmpty {
                    Text("无法恢复的项目").font(.subheadline.weight(.semibold))
                    ForEach(Array(plan.issues.enumerated()), id: \.offset) { _, issue in
                        Text(issue).font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                }
                if !plan.records.isEmpty || !plan.people.isEmpty {
                    Toggle("确认恢复以上记录和标签", isOn: $session.confirms)
                    Button(action: onApply) {
                        Text("恢复记录").frame(maxWidth: .infinity, minHeight: 40)
                            .background(theme.palette.accent.opacity(0.10), in: Capsule())
                    }.buttonStyle(.plain).disabled(!session.confirms)
                }
            }
            if let error = session.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            if let result = session.result { Text(result) }
        }
        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        .padding(20).homeGlass(radius: 12, showsFlowers: false)
    }
}

@MainActor @Observable
final class RJRecordMigrationSession {
    private(set) var busy = false
    private(set) var plan: RJRecordMigration.Plan?
    var confirms = false
    var error: String?
    private(set) var result: String?

    func clear() {
        plan = nil
        confirms = false
        error = nil
        result = nil
    }

    func read(_ url: URL, context: ModelContext, player: PlaybackStore) async {
        guard !busy else { return }
        clear()
        busy = true
        defer { busy = false }
        player.pause()
        do {
            let current = try BackupLibrary.snapshot(context, includePersonEntries: true)
            let worker = Task.detached(priority: .utility) {
                let old = try BackupArchive.readRecordManifest(url)
                return RJRecordMigration.prepare(old: old, current: current)
            }
            let prepared = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            plan = prepared
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    func apply(context: ModelContext, player: PlaybackStore) {
        guard let plan, confirms, !busy, !plan.records.isEmpty || !plan.people.isEmpty else { return }
        clear()
        do {
            player.pause()
            try RJRecordMigration.apply(plan, context: context)
            result = "已恢复 \(plan.records.count) 部作品的收听记录和 \(plan.people.count) 份人物标签。"
        } catch { self.error = error.localizedDescription }
    }
}
