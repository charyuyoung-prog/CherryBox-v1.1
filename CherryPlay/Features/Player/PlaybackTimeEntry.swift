import SwiftUI

/// 精确输入到秒，避免长音轨仅靠短进度条难以定位；跳转保留播放/暂停状态。
struct PlaybackTimeEntry: View {
    let duration: Double
    @State private var input: String
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss

    init(time: Double, duration: Double) {
        self.duration = duration
        _input = State(initialValue: WorkPresentation.timeLabel(time))
    }

    private var target: Double? { Self.seconds(from: input, duration: duration) }

    nonisolated static func seconds(from input: String, duration: Double) -> Double? {
        guard duration.isFinite, duration >= 0 else { return nil }
        let parts = input.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let values = parts.compactMap { Double($0) }
        guard values.count == parts.count, values.allSatisfy({ $0.isFinite }), values.last! < 60 else { return nil }
        if values.count == 3, values[1] >= 60 { return nil }
        let seconds = values.reduce(0) { $0 * 60 + $1 }
        return seconds <= duration.rounded(.up) ? min(seconds, duration) : nil
    }

    var body: some View {
        LibraryNavigationStack {
            Form {
                TextField("分:秒 或 时:分:秒", text: $input)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .accessibilityLabel("跳转时间")
                Text("输入分:秒（例如 12:34），或时:分:秒。范围为 0:00 至 \(WorkPresentation.timeLabel(duration))。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("跳转") {
                    guard let target else { return }
                    player.seek(to: target)
                    dismiss()
                }.disabled(target == nil)
            }
            .navigationTitle("精确跳转")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("取消") { dismiss() } } }
        }
    }
}
