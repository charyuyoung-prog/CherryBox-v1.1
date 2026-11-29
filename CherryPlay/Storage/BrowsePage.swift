import Foundation

nonisolated enum BrowsePageSettings {
    static let key = "browse.itemsPerPage"
    static let options = [12, 24, 36]
    static func normalized(_ size: Int) -> Int { options.contains(size) ? size : 12 }
}

/// 分页只截取显示内容，不改变完整排序、播放队列或持久关系。
nonisolated struct BrowsePage<Element> {
    let items: [Element]
    let number: Int
    let count: Int
    init(_ items: [Element], page: Int, size: Int = 12) {
        let size = BrowsePageSettings.normalized(size)
        count = max(1, items.count / size + (items.count % size == 0 ? 0 : 1))
        number = min(max(1, page), count)
        self.items = Array(items.dropFirst((number - 1) * size).prefix(size))
    }
}
