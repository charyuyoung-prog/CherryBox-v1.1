import SwiftUI

/// 信息密集编辑页的轻标题与纯色内容卡，间距不受系统 Form 分组留白影响。
struct CompactEditorGroup<Content: View>: View {
    let title: String?
    let content: Content
    @Environment(\.appTheme) private var theme
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.headline.weight(.semibold))
                    .foregroundStyle(theme.palette.secondaryText)
                    .padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(theme.editorSurface,
                            in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
