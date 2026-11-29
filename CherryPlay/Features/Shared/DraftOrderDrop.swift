import SwiftUI

/// 拖放只修改当前草稿；松手到目标行时才调整顺序，保存仍走原有校验。
struct DraftOrderDrop: DropDelegate {
    @Binding var draggedID: String?
    let targetID: String
    let allowedIDs: Set<String>
    let move: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        guard let source = draggedID else { return false }
        return source != targetID && allowedIDs.contains(source) && allowedIDs.contains(targetID)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard validateDrop(info: info), let source = draggedID else { return false }
        move(source)
        draggedID = nil
        return true
    }
}
