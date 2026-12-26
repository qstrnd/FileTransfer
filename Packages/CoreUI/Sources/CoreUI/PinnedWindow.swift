import SwiftUI
import UIKit

/// Generic UIWindow host for SwiftUI alert/overlay views that must appear above
/// sheets and full-screen covers.
///
/// The hosted `Content` is responsible for its own show/hide animation (optional
/// binding, spring transition, etc.). `PinnedWindow` only manages the UIWindow
/// lifetime: it creates the window when `isVisible` first becomes true, keeps it
/// alive while `isVisible` is false so the content's exit animation can play, then
/// hides it after `hideDelay` seconds.
///
/// Usage in SearchView:
/// ```swift
/// .background(
///     PinnedWindow(
///         content: InvitationAlert(peer: viewModel.pendingInvitationFrom,
///                                  onAccept: viewModel.acceptInvitation,
///                                  onDecline: viewModel.declineInvitation),
///         isVisible: viewModel.pendingInvitationFrom != nil,
///         isInteractive: true,
///         hideDelay: 0.45
///     )
/// )
/// ```
public struct PinnedWindow<Content: View>: UIViewRepresentable {
    public let content: Content
    /// When true, create and show the window; when false, schedule a hide.
    public let isVisible: Bool
    public var isInteractive: Bool = true
    /// Seconds to wait before hiding the UIWindow after `isVisible` → false.
    /// Set to the longest exit animation duration of the hosted `Content`.
    public var hideDelay: TimeInterval = 0
    /// When true, the window becomes the scene's key window while visible.
    /// System UI that always targets the key window — like the text-selection
    /// edit menu (Copy/Look Up/…) — otherwise renders behind this overlay
    /// instead of on top of it, since it's presented in the app's main window.
    public var becomesKey: Bool = false

    public init(
        content: Content,
        isVisible: Bool,
        isInteractive: Bool = true,
        hideDelay: TimeInterval = 0,
        becomesKey: Bool = false
    ) {
        self.content = content
        self.isVisible = isVisible
        self.isInteractive = isInteractive
        self.hideDelay = hideDelay
        self.becomesKey = becomesKey
    }

    public func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        // Refresh the captured parent so config read in the coordinator
        // (isInteractive, hideDelay, becomesKey, …) reflects the *current*
        // render rather than the value at coordinator-creation time. Without
        // this, a dynamic `isInteractive` evaluated to false on the first
        // render (before the transfer exists) stays false forever, leaving the
        // window non-modal — touches fall through to the app below.
        context.coordinator.parent = self
        context.coordinator.update(content: content, isVisible: isVisible, anchoredTo: uiView)
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    // MARK: - Coordinator

    public final class Coordinator {
        /// Updated on every `updateUIView` so config reads reflect the current
        /// render, not the stale value captured when the coordinator was made.
        public var parent: PinnedWindow<Content>
        private var window: UIWindow?
        private var host: UIHostingController<ModalRoot<Content>>?
        private var pendingHide: DispatchWorkItem?

        public init(parent: PinnedWindow<Content>) { self.parent = parent }

        private func root(_ content: Content) -> ModalRoot<Content> {
            // When interactive, wrap the content in a full-screen touch sink so
            // the hosting window claims every touch — nothing in the windows
            // below can react while the alert is up, regardless of whether the
            // content itself covers the whole screen. This makes each alert
            // truly modal at the container level rather than relying on every
            // alert to draw its own full-bleed blocking scrim.
            ModalRoot(content: content, blocksBackground: parent.isInteractive)
        }

        public func update(content: Content, isVisible: Bool, anchoredTo view: UIView) {
            if let host {
                // Window already exists — just update the hosted view.
                host.rootView = root(content)

                if isVisible {
                    pendingHide?.cancel()
                    pendingHide = nil
                    window?.isUserInteractionEnabled = parent.isInteractive
                    window?.isHidden = false
                    if parent.becomesKey { window?.makeKey() }
                    UIView.animate(withDuration: 0.2) { self.window?.alpha = 1 }
                } else {
                    window?.isUserInteractionEnabled = false
                    scheduleHide()
                }
                return
            }

            guard isVisible, let scene = view.window?.windowScene else { return }

            let newHost = UIHostingController(rootView: root(content))
            newHost.view.backgroundColor = .clear

            let newWindow = UIWindow(windowScene: scene)
            newWindow.windowLevel = .normal + 1
            newWindow.backgroundColor = .clear
            newWindow.rootViewController = newHost
            newWindow.isUserInteractionEnabled = parent.isInteractive
            newWindow.alpha = 0
            newWindow.isHidden = false
            if parent.becomesKey { newWindow.makeKey() }

            UIView.animate(
                withDuration: 0.35, delay: 0,
                usingSpringWithDamping: 0.85, initialSpringVelocity: 0
            ) { newWindow.alpha = 1 }

            self.window = newWindow
            self.host = newHost
        }

        private func scheduleHide() {
            pendingHide?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, let w = self.window else { return }
                UIView.animate(withDuration: 0.3) { w.alpha = 0 } completion: { _ in
                    w.isHidden = true
                }
                self.window = nil
                self.host = nil
            }
            pendingHide = item
            DispatchQueue.main.asyncAfter(deadline: .now() + parent.hideDelay, execute: item)
        }
    }
}

// MARK: - Modal root

/// Wraps a `PinnedWindow`'s content with a full-screen touch sink so an
/// interactive alert window absorbs every touch across the whole screen.
/// The sink sits behind the content, so the content's own buttons still work;
/// it only catches touches the content leaves unclaimed, preventing them from
/// falling through to the app windows underneath.
private struct ModalRoot<Content: View>: View {
    let content: Content
    let blocksBackground: Bool

    var body: some View {
        ZStack {
            if blocksBackground {
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
            }
            content
        }
    }
}
