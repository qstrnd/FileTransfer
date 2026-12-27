import CoreUI
import SwiftUI

struct TextShareView: View {
    let onSend: (String) -> Void
    let onCancel: () -> Void
    let hasConnections: Bool

    @AppStorage("textShareDraft") private var text = ""

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { hasConnections && !trimmed.isEmpty }

    var body: some View {
        WritingSheet(
            title: "Share Text",
            placeholder: "Write a message to share…",
            text: $text,
            canSend: canSend,
            onSend: {
                let toSend = trimmed
                text = ""
                onSend(toSend)
            },
            onCancel: onCancel,
            onClear: trimmed.isEmpty ? nil : { text = "" }
        )
    }
}

#Preview("With connections") {
    TextShareView(onSend: { _ in }, onCancel: {}, hasConnections: true)
}

#Preview("No connections") {
    TextShareView(onSend: { _ in }, onCancel: {}, hasConnections: false)
}
