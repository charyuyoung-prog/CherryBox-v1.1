import SwiftUI

/// 作品页与设定共用添加作品与手动建档入口。
private struct WorkImportFlow: ViewModifier {
    @Binding var isPresented: Bool
    let onImported: (Work) -> Void
    @State private var pendingManual = false
    @State private var showingManual = false
    @State private var createdWork: Work?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                if pendingManual { pendingManual = false; showingManual = true }
            }) {
                WorkAdditionView(onClose: { isPresented = false },
                    onManual: { pendingManual = true; isPresented = false })
            }
            .sheet(isPresented: $showingManual, onDismiss: {
                if let work = createdWork { createdWork = nil; onImported(work) }
            }) {
                WorkTitleEditor(onCreated: { createdWork = $0 })
            }
    }
}

extension View {
    func workImportFlow(isPresented: Binding<Bool>,
                        onImported: @escaping (Work) -> Void) -> some View {
        modifier(WorkImportFlow(isPresented: isPresented, onImported: onImported))
    }
}
