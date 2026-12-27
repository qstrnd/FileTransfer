import SwiftUI

/// A sheet for writing something and sending it: a title, a text field that
/// fills the sheet, and one large Send button. Sharing a text and sending
/// feedback both use it, so they look and behave the same.
public struct WritingSheet<Notice: View, Extras: View>: View {
    let title: LocalizedStringKey
    let placeholder: LocalizedStringKey
    @Binding var text: String
    let canSend: Bool
    let isSending: Bool
    let onSend: () -> Void
    let onCancel: () -> Void
    let onClear: (() -> Void)?
    let notice: Notice
    let extras: Extras

    @FocusState private var isFocused: Bool
    @Environment(\.freezesMotion) private var freezesMotion

    /// - Parameters:
    ///   - onClear: Shown as "Clear" when set.
    ///   - notice: Above the text.
    ///   - extras: Between the text and the button.
    public init(
        title: LocalizedStringKey,
        placeholder: LocalizedStringKey,
        text: Binding<String>,
        canSend: Bool,
        isSending: Bool = false,
        onSend: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onClear: (() -> Void)?,
        @ViewBuilder notice: () -> Notice = { EmptyView() },
        @ViewBuilder extras: () -> Extras = { EmptyView() }
    ) {
        self.title = title
        self.placeholder = placeholder
        _text = text
        self.canSend = canSend
        self.isSending = isSending
        self.onSend = onSend
        self.onCancel = onCancel
        self.onClear = onClear
        self.notice = notice()
        self.extras = extras()
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                notice
                editor
                Divider()
                extras
                Button(action: onSend) {
                    ZStack {
                        Text("Send").opacity(isSending ? 0 : 1)
                        if isSending { ProgressView() }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
                .disabled(!canSend)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                if let onClear {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear", action: onClear)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        // Without a keyboard in snapshots: it slides in at its own pace.
        .onAppear { isFocused = !freezesMotion }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.body)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .focused($isFocused)
                .disabled(isSending)

            if text.isEmpty {
                Text(placeholder)
                    .font(.body)
                    .foregroundStyle(.placeholder)
                    .padding(EdgeInsets(top: 24, leading: 21, bottom: 0, trailing: 21))
                    .allowsHitTesting(false)
            }
        }
    }
}
