import Foundation

/// 目录浏览只看直属项；分类结果搜索当前位置的整个子树，按实际所在目录分组。
nonisolated struct WorkMediaFilePage: Sendable {
    struct Folder: Identifiable, Sendable {
        let path: String
        let count: Int
        let selectable: Set<String>
        var id: String { path }
    }
    struct Group: Identifiable, Sendable {
        let path: String
        let files: [WorkMediaUsage.File]
        let selectable: Set<String>
        var id: String { path }
    }
    let directory: String
    let filter: WorkMediaFileList.Filter
    var folders: [Folder] = []
    var groups: [Group] = []
    var fileCount = 0
    var selectable = Set<String>()
}
