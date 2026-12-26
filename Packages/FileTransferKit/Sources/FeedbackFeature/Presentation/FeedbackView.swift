import CoreUI
import SwiftUI

/// The sheet behind "Send Feedback" in the ⋯ menu.
public struct FeedbackView: View {
    @Bindable public var viewModel: FeedbackViewModel
    public let onClose: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.freezesMotion) private var freezesMotion

    public init(viewModel: FeedbackViewModel, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            Group {
                if viewModel.state == .sent { thanks } else { form }
            }
            .navigationTitle("Send Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if viewModel.state != .sent { Button("Cancel", action: onClose) }
                }
            }
        }
        // A swipe by accident shouldn't throw away what's written.
        .interactiveDismissDisabled(viewModel.hasUnsentText)
        // Without a keyboard in snapshots: it slides in at its own pace.
        .onAppear { isFocused = !freezesMotion }
    }

    private var form: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $viewModel.message)
                    .font(.body)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .focused($isFocused)
                    .disabled(viewModel.state == .sending)
                if viewModel.message.isEmpty {
                    Text("What went wrong, or what could be better?")
                        .font(.body)
                        .foregroundStyle(.placeholder)
                        .padding(EdgeInsets(top: 24, leading: 21, bottom: 0, trailing: 21))
                        .allowsHitTesting(false)
                }
            }
            Divider()
            VStack(spacing: 12) {
                if viewModel.state == .failed {
                    Label("Couldn’t send your feedback. Please try again.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                } else {
                    Text("The app version, device type and system version are sent along.")
                        .foregroundStyle(.secondary)
                }
                button("Send") { Task { await viewModel.send() } }
                    .disabled(!viewModel.canSend)
            }
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 24, trailing: 20))
        }
    }

    private var thanks: some View {
        VStack(spacing: 0) {
            ContentUnavailableView(
                "Thank you!", systemImage: "checkmark.circle.fill", description: Text("Your feedback was sent.")
            )
            button("Done", action: onClose)
                .padding(EdgeInsets(top: 12, leading: 20, bottom: 24, trailing: 20))
        }
    }

    private func button(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.extraLarge)
    }
}
