import SwiftUI

extension View {
    /// Asked when history is turned off, in the ⋯ menu or in a received alert:
    /// off only stops new transfers from being kept.
    func pastTransfersQuestion(isPresented: Binding<Bool>, onDeleteAll: @escaping () -> Void) -> some View {
        alert("Delete past transfers too?", isPresented: isPresented) {
            Button("Delete All", role: .destructive, action: onDeleteAll)
            Button("Keep", role: .cancel) {}
        } message: {
            Text("History is off, so new transfers won’t be kept. Items you saved to Files or Photos stay either way.")
        }
    }

    /// The same question on top of the received alert it was brought up in. It
    /// belongs to that alert's window: in the main one it would open behind
    /// the alert, or lose its place to the share sheet or Files picker the
    /// alert opens there.
    func pastTransfersQuestion(_ history: ReceivedHistoryViewModel, for id: UUID?) -> some View {
        modifier(ReceivedPastTransfersQuestion(history: history, id: id))
    }
}

private struct ReceivedPastTransfersQuestion: ViewModifier {
    let history: ReceivedHistoryViewModel
    let id: UUID?

    func body(content: Content) -> some View {
        let isAsked = id != nil && history.asksInAlert == id
        content.pastTransfersQuestion(
            isPresented: Binding(get: { isAsked }, set: { if !$0 { history.asksInAlert = nil } })
        ) { history.deletePastTransfers() }
    }
}
