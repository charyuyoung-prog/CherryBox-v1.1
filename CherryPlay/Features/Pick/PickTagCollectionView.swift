import SwiftUI

/// 复用本地名册索引，按分类及规范化名称精确筛选，不复制人物或媒体。
struct PickTagCollectionView: View {
    let tag: PickTag
    var preparedCatalog: PreparedPickCatalog? = nil
    @Environment(\.appTheme) private var theme
    @State private var characterCount: Int?
    var body: some View {
        ScrollView {
            PickCatalogView(preparedCatalog: preparedCatalog, tag: tag, onCountChange: { characterCount = $0 })
                .padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(tag.name).font(.system(.title, design: .serif).weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText).lineLimit(1).minimumScaleFactor(0.75)
                    if let characterCount {
                        Text("合计 \(characterCount) 位")
                            .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    }
                }
            }
        }
    }
}
