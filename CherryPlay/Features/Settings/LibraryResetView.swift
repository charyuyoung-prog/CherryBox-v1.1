import SwiftUI
import SwiftData

struct LibraryResetView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackStore.self) private var player
    @ScaledMetric(relativeTo: .body) private var rowHeight = 52.0
    @ScaledMetric(relativeTo: .footnote) private var captionHeight = 16.0
    @ScaledMetric(relativeTo: .footnote) private var captionSpacing = 8.0
    @State private var phrase = ""
    @State private var confirming = false
    @State private var running = false
    @State private var error: String?
    private let confirmationPhrase = "清空资料库"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("格式化前，请先导出备份并保存到 CherryBox 之外。")
                    .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                section("输入「\(confirmationPhrase)」后继续") {
                    TextField(confirmationPhrase, text: $phrase)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.plain)
                        .frame(minHeight: rowHeight)
                        .accessibilityIdentifier("library.reset.phrase")
                }
                Button(role: .destructive) { confirming = true } label: {
                    Text("格式化资料库").frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .disabled(phrase != confirmationPhrase || running)
                .accessibilityIdentifier("library.reset.confirm")
                if running { ProgressView("正在清空资料库…") }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .font(.system(size: 16, weight: .regular))
            .frame(maxWidth: 640, alignment: .leading)
            .padding(AppLayout.pageHorizontalInset)
            .frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("格式化资料库").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回")
            }
        }
        .interactiveDismissDisabled(running)
        .disabled(running)
        .alert("永久清空资料库？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("永久清空", role: .destructive) {
                running = true; error = nil
                Task {
                    do { try await LibraryResetStore.reset(context: context, player: player) }
                    catch {
                        let message = LibraryResetStore.isPending
                            ? "清空尚未完成，重试或下次启动时会继续。"
                            : "清空尚未开始，请重试。"
                        self.error = message + "\n" + error.localizedDescription
                    }
                    running = false
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: "", titleFont: .system(size: 13, weight: .regular),
            titleSpacing: captionSpacing, contentInset: 20, showsTitleSymbol: false,
            contentVerticalInset: 0, titleHorizontalInset: 0, titleMinHeight: captionHeight, radius: 12, content: content)
    }
}
