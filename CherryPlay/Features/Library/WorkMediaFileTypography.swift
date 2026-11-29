import SwiftUI

/// 目录与文件名称统一沿用原目录标题的 subheadline 衬线半粗体标准。
enum WorkMediaFileTypography {
    static let file = Font.system(.subheadline, design: .serif).weight(.semibold)
    static let auxiliary = Font.caption2
    static let control = Font.subheadline
}
