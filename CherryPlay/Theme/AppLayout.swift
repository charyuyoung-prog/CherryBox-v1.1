import SwiftUI

/// 页面行之间以可见底框为准；修改 rowSpacing 即可统一调整。
nonisolated enum AppLayout {
    static let rowSpacing: CGFloat = 13
    static let listSpacing: CGFloat = 8
    static let workListSpacing: CGFloat = 12
    static let pageHorizontalInset: CGFloat = 20
    static let interactionHeight: CGFloat = 44
    static let compactToolDiameter: CGFloat = 30
    static let secondaryCategoryHeight: CGFloat = 28

    // 花名册／收藏夹：按可见底框统一16点间距，点击留白由布局扣除。
    static let browserRowSpacing: CGFloat = 16
    static let browserToolDiameter: CGFloat = 40
    static let browserToolHitSize: CGFloat = 52
    static var browserToolInset: CGFloat { (browserToolHitSize - browserToolDiameter) / 2 }
    static var browserControlsSpacing: CGFloat { browserRowSpacing - browserToolInset }
    static var browserSecondarySpacing: CGFloat { browserRowSpacing - secondaryCategoryInset }
    static var browserSecondaryToControlsSpacing: CGFloat {
        browserRowSpacing - secondaryCategoryInset - browserToolInset
    }

    static var compactToolInset: CGFloat { (interactionHeight - compactToolDiameter) / 2 }
    static var secondaryCategoryInset: CGFloat { (interactionHeight - secondaryCategoryHeight) / 2 }
    static var controlsRowSpacing: CGFloat { max(0, rowSpacing - compactToolInset) }
}
