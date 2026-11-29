import Foundation

/// 内置作品封面从应用包读取；选中后沿用普通图片的暂存、裁剪与UUID保存流程。
nonisolated enum BuiltinCatCover: String, CaseIterable, Identifiable, Sendable {
    case orange = "CatCover01", tuxedo = "CatCover02", calico = "CatCover03"
    case silver = "CatCover04", white = "CatCover05", black = "CatCover06"
    case ragdoll = "CatCover07", tabby = "CatCover08", cream = "CatCover09", pair = "CatCover10"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .orange: "橘猫暖阳"
        case .tuxedo: "奶牛猫午睡"
        case .calico: "三花猫回眸"
        case .silver: "银灰猫发呆"
        case .white: "白猫云朵"
        case .black: "黑猫星夜"
        case .ragdoll: "布偶猫小憩"
        case .tabby: "狸花猫探头"
        case .cream: "奶油猫伸懒腰"
        case .pair: "猫猫相依"
        }
    }
    static var randomURL: URL? { allCases.compactMap(\.url).randomElement() }

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "jpg") }
}
