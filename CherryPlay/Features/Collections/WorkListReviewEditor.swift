import SwiftUI
import SwiftData

/// 草稿只在保存时写回收藏夹成员；取消不改作品或成员记录。
struct WorkListReviewEditor: View {
    let item: WorkListItem
    @State private var text: String
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    init(item: WorkListItem) { self.item = item; _text = State(initialValue: item.review) }
    var body: some View {
        LibraryNavigationStack {
            Form {
                Section("短评") {
                    TextField("填写短评", text: $text, axis: .vertical).lineLimit(3...12)
                        .accessibilityIdentifier("collection.review.text")
                }.listRowBackground(theme.editorSurface)
                if let error { Text(error).foregroundStyle(.red) }
            }.font(.subheadline).textCase(nil).listSectionSpacing(16)
                .scrollContentBackground(.hidden).background { AppAtmosphere() }
                .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { Text("编辑短评").foregroundStyle(theme.palette.primaryText) }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("取消").accessibilityIdentifier("collection.review.cancel")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            do { try CollectionStore.editReview(item, text: text, context: context); dismiss() }
                            catch { self.error = error.localizedDescription }
                        } label: { PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("保存").accessibilityIdentifier("collection.review.save")
                    }
                }
        }
    }
}
