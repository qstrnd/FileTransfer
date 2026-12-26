import SwiftUI
import UIKit

// MARK: - EmojiUITextField

public final class EmojiUITextField: UITextField {
    public override var textInputContextIdentifier: String? { "" }
    public override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" }
    }
}

// MARK: - EmojiKeyboard

/// Zero-size UIViewRepresentable that opens the emoji keyboard and forwards
/// the selected emoji to the parent via a Binding. Place it off-screen
/// (opacity 0, allowsHitTesting false) and toggle `isActive` to show/hide it.
public struct EmojiKeyboard: UIViewRepresentable {
    @Binding public var isActive: Bool
    @Binding public var emoji: String
    public var onPicked: () -> Void = {}

    public init(isActive: Binding<Bool>, emoji: Binding<String>, onPicked: @escaping () -> Void = {}) {
        _isActive = isActive
        _emoji = emoji
        self.onPicked = onPicked
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeUIView(context: Context) -> EmojiUITextField {
        let field = EmojiUITextField()
        field.delegate = context.coordinator
        field.returnKeyType = .next
        return field
    }

    public func updateUIView(_ uiView: EmojiUITextField, context: Context) {
        if isActive, !uiView.isFirstResponder {
            // Defer past the current layout pass. Re-check isActive before acting:
            // if the emoji was picked before this task runs the binding will already
            // be false and we must not steal focus back from the name field.
            Task { @MainActor in
                guard isActive else { return }
                uiView.becomeFirstResponder()
                #if targetEnvironment(macCatalyst)
                // A Mac has no emoji keyboard to bring up, so the field alone
                // shows nothing. Open the system Emoji & Symbols viewer; its
                // picks are inserted into the focused field like a keyboard's.
                Self.openCharacterPalette()
                #endif
            }
        } else if !isActive, uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    #if targetEnvironment(macCatalyst)
    /// `orderFrontCharacterPalette:` is an AppKit action (what Edit → Emoji &
    /// Symbols sends). UIKit's responder chain never reaches AppKit, so
    /// `UIApplication.sendAction(_:to: nil, …)` silently did nothing; send it
    /// to `NSApplication` directly instead.
    private static func openCharacterPalette() {
        let selector = Selector(("orderFrontCharacterPalette:"))
        guard let appClass = NSClassFromString("NSApplication") as? NSObject.Type,
              let nsApp = appClass.value(forKey: "sharedApplication") as? NSObject,
              nsApp.responds(to: selector) else { return }
        nsApp.perform(selector, with: nil)
    }
    #endif

    @MainActor
    public final class Coordinator: NSObject, UITextFieldDelegate {
        public var parent: EmojiKeyboard
        public init(_ parent: EmojiKeyboard) { self.parent = parent }

        public func textField(
            _ textField: UITextField,
            shouldChangeCharactersIn range: NSRange,
            replacementString string: String
        ) -> Bool {
            let valid = string.isSingleEmoji
            textField.text = ""
            textField.resignFirstResponder() // triggers textFieldDidEndEditing → isActive = false
            if valid {
                parent.emoji = string
                parent.onPicked()
            }
            return false
        }

        // Covers every path by which the field can lose focus (emoji picked,
        // return key, user tapping elsewhere). Ensures isActive is always false
        // once the field is no longer first responder, so updateUIView never
        // schedules a stale becomeFirstResponder task.
        public func textFieldDidEndEditing(_ textField: UITextField) {
            parent.isActive = false
        }

        // "Next" return key — advance to name field without changing emoji.
        public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder() // triggers textFieldDidEndEditing → isActive = false
            parent.onPicked()
            return true
        }
    }
}
