import SwiftUI

/// 浏览页只在内容底部显示同一居中页码；少于两页不占空间。
struct BrowsePager: View {
    @Binding var page: Int
    let count: Int
    var jump: (() -> Void)? = nil
    var topSpacing: CGFloat = 12
    @Environment(\.appTheme) private var theme
    private var current: Int { min(max(1, page), count) }
    var body: some View {
        if count > 1 {
            HStack(spacing: 12) {
                Button { page = current - 1 } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.disabled(current == 1).accessibilityLabel("上一页")
                if let jump {
                    Button(action: jump) { pageLabel.frame(minHeight: 44) }
                        .accessibilityLabel("第 \(current) 页，共 \(count) 页，点击跳转")
                } else { pageLabel.frame(minHeight: 44) }
                Button { page = current + 1 } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.disabled(current == count).accessibilityLabel("下一页")
            }
            .font(.caption).foregroundStyle(theme.palette.secondaryText).buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, topSpacing)
        }
    }
    private var pageLabel: some View {
        Text("\(current) / \(count) 页").monospacedDigit()
    }
}

/// 分页只改变显示内容；回到当前列表起点并轻微淡入，不延迟排序或修改队列。
private struct BrowsePageTransition: ViewModifier {
    let page: Int
    let returnToTop: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previousPage: Int?
    @State private var visible = true

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || visible ? 1 : 0.86)
            .onChange(of: page) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { returnToTop() }
            }
            .task(id: page) {
                let changed = previousPage != nil && previousPage != page
                previousPage = page
                guard changed, !reduceMotion else { visible = true; return }
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { visible = false }
                do { try await Task.sleep(for: .milliseconds(20)) }
                catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.28)) { visible = true }
            }
    }
}

extension View {
    func browsePageTransition(page: Int, returnToTop: @escaping () -> Void) -> some View {
        modifier(BrowsePageTransition(page: page, returnToTop: returnToTop))
    }
}
