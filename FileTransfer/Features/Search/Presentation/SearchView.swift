import SwiftUI
import UniformTypeIdentifiers

/// Who the content chosen in an open picker goes to.
private enum SendDestination: Identifiable {
    case everyConnected
    /// Opened from "Send to <last device>".
    case only(Peer)

    var target: Peer? {
        switch self {
        case .everyConnected: nil
        case .only(let peer): peer
        }
    }

    var id: String { target?.id ?? "" }
}

struct SearchView: View {
    var viewModel: SearchViewModel
    var namespace: Namespace.ID
    /// Banner slot above the curtain in portrait; nil hides it entirely.
    var adBanner: AdBannerViewModel? = nil

    @State private var showRings = false
    @State private var showText = false
    /// Each picker is open while it has a destination. The destination comes
    /// with the presentation instead of from separate state: a sheet's closures
    /// can hold an old copy of the view, and a target lost that way would send
    /// to every connected device.
    @State private var filePicker: SendDestination?
    @State private var textShare: SendDestination?
    @State private var mediaPicker: SendDestination?
    @State private var showContactPicker = false
    @State private var didBackground = false
    @State private var isDropTargeted = false
    /// Height of screen bottom the collapsed portrait curtain covers, ad banner
    /// included; the peer area keeps clear of it.
    @State private var portraitCurtainCover: CGFloat = 224
    /// Bottom of the portrait hero (circle and name), from the top of the
    /// safe area. Peers start just below it and scroll up behind it.
    @State private var portraitHeroBottom: CGFloat = 255
    /// Height of the shared-items card plus its gap, or 0 when there's none.
    /// The peer grid keeps this much clear at its bottom, so every device
    /// stays tappable above the card.
    @State private var sharedCardCover: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let isIPad = horizontalSizeClass == .regular
            // iPad landscape: ~44% of landscape width (similar to 2/3 of portrait height).
            // iPhone landscape: capped at 340 using portrait height reference.
            let curtainPanelWidth: CGFloat = isIPad
                ? min(geo.size.width * 0.44, 560)
                : min(geo.size.height * 0.85, 340)
            let curtainRightMargin: CGFloat = 16
            let leftWidth: CGFloat = geo.size.width - curtainPanelWidth - curtainRightMargin
            // Portrait iPad: centre the sheet at 2/3 of portrait width; iPhone full-width.
            let portraitMaxSheetWidth: CGFloat? = isIPad
                ? min(geo.size.width * (2.0 / 3.0), 620)
                : nil

            if isLandscape {
                landscapeLayout(leftWidth: leftWidth,
                                curtainPanelWidth: curtainPanelWidth,
                                curtainRightMargin: curtainRightMargin,
                                heroOnLeft: isIPad)
            } else {
                portraitLayout(maxSheetWidth: portraitMaxSheetWidth,
                               sideColumnWidth: Self.sideColumnWidth(geo.safeAreaInsets.trailing),
                               height: geo.size.height + geo.safeAreaInsets.bottom)
            }
        }
        .background(ToastHost())
        .background(PinnedWindow(
            content: InvitationAlert(
                peer: viewModel.pendingInvitationFrom,
                onAccept: { viewModel.acceptInvitation() },
                onDecline: { viewModel.declineInvitation() }
            ),
            isVisible: viewModel.pendingInvitationFrom != nil,
            isInteractive: true,
            hideDelay: 0.45
        ))
        .background(PinnedWindow(
            content: ReceivedTextAlert(
                message: viewModel.receivedMessage,
                onDismiss: { viewModel.receivedMessage = nil },
                onCopied: {
                    HapticFeedbackService.shared.light()
                    ToastCenter.shared.show { CopiedToast() }
                },
                onOpenLink: { viewModel.openLink($0) },
                onShareLink: { viewModel.shareLink($0) }
            ),
            isVisible: viewModel.receivedMessage != nil,
            isInteractive: true,
            hideDelay: 0.2,
            // The text-selection edit menu (Copy/Look Up/…) always targets the
            // scene's key window — without this it renders behind this overlay.
            becomesKey: true
        ))
        .onChange(of: viewModel.receivingMediaTransfer?.receivingProgress
                      ?? viewModel.receivingFileTransfer?.receivingProgress) { _, progress in
            if let progress {
                ToastCenter.shared.show(id: "receivingProgress", duration: nil) {
                    ReceivingToastCapsule(progress: progress)
                }
            } else {
                ToastCenter.shared.hide(id: "receivingProgress")
            }
        }
        .background(PinnedWindow(
            content: ReceivedMediaAlert(
                transfer: viewModel.receivedMedia,
                thumbnailGate: viewModel.thumbnailGate,
                onDismiss: { viewModel.receivedMedia = nil },
                onSaveToGallery: { await viewModel.mediaSavingGate.saveToGallery($0) },
                onSaveToFiles:   { viewModel.mediaSavingGate.saveToFiles($0) },
                onShare:         { viewModel.mediaSavingGate.share($0) }
            ),
            isVisible: viewModel.receivedMedia != nil,
            isInteractive: true,
            hideDelay: 0.2
        ))
        .background(PinnedWindow(
            content: ReceivedFileAlert(
                transfer: viewModel.receivedFiles,
                thumbnailGate: viewModel.historyThumbnailGate,
                onDismiss: { viewModel.receivedFiles = nil },
                onSaveToFiles: { viewModel.fileSaveService.saveToFiles($0) },
                onShare:       { viewModel.fileSaveService.share($0) }
            ),
            isVisible: viewModel.receivedFiles != nil,
            isInteractive: true,
            hideDelay: 0.2
        ))
        .background(PinnedWindow(
            content: SendingTransferAlert(
                transfer: viewModel.outgoingMediaTransfer?.sendingStatus(canRetry: viewModel.canRetryMediaTransfer),
                onCancel: { viewModel.cancelMediaTransfer() },
                onRetry: { viewModel.retryMediaTransfer() },
                onClose: { viewModel.dismissMediaTransfer() }
            ),
            isVisible: viewModel.outgoingMediaTransfer != nil,
            isInteractive: viewModel.outgoingMediaTransfer != nil,
            hideDelay: 0.45
        ))
        .background(PinnedWindow(
            content: SendingTransferAlert(
                transfer: viewModel.outgoingFileTransfer?.sendingStatus(canRetry: viewModel.canRetryFileTransfer),
                onCancel: { viewModel.cancelFileTransfer() },
                onRetry: { viewModel.retryFileTransfer() },
                onClose: { viewModel.dismissFileTransfer() }
            ),
            isVisible: viewModel.outgoingFileTransfer != nil,
            isInteractive: viewModel.outgoingFileTransfer != nil,
            hideDelay: 0.45
        ))
        .background(PinnedWindow(
            content: SendingTransferAlert(
                transfer: viewModel.outgoingContactTransfer?.sendingStatus,
                onCancel: { viewModel.abortContactTransfer() }
            ),
            isVisible: viewModel.outgoingContactTransfer != nil,
            isInteractive: viewModel.outgoingContactTransfer != nil,
            hideDelay: 0.45
        ))
        .background(PinnedWindow(
            content: PasteboardShareAlert(
                content: viewModel.pendingPasteboardShare,
                onCancel: { viewModel.cancelPasteboardShare() },
                onShare:  { viewModel.confirmPasteboardShare() }
            ),
            isVisible: viewModel.pendingPasteboardShare != nil,
            isInteractive: true,
            hideDelay: 0.2
        ))
        .background(PinnedWindow(
            content: ReceivedContactAlert(
                transfer: viewModel.receivedContact,
                onDismiss: { viewModel.receivedContact = nil },
                onShare: { data in viewModel.shareReceivedContact(vCardData: data) }
            ),
            isVisible: viewModel.receivedContact != nil,
            isInteractive: true,
            hideDelay: 0.2
        ))
        .sheet(item: $textShare) { destination in
            TextShareView(
                onSend: { text in
                    HapticFeedbackService.shared.light()
                    viewModel.sendText(text, to: destination.target)
                    textShare = nil
                },
                onCancel: { textShare = nil },
                hasConnections: !viewModel.connectedPeers.isEmpty
            )
        }
        .fullScreenCover(item: $mediaPicker) { destination in
            MediaPickerView(
                onComplete: { items in
                    mediaPicker = nil
                    viewModel.sendMedia(items, to: destination.target)
                },
                onCancel: { mediaPicker = nil }
            )
        }
        .fullScreenCover(item: $filePicker) { destination in
            FilePickerView(
                onComplete: { urls in
                    filePicker = nil
                    viewModel.sendFiles(urls, to: destination.target)
                },
                onCancel: { filePicker = nil }
            )
        }
        .fullScreenCover(isPresented: $showContactPicker) {
            ContactPickerView(
                onComplete: { contacts in
                    showContactPicker = false
                    if !contacts.isEmpty { viewModel.sendContacts(contacts) }
                },
                onCancel: { showContactPicker = false }
            )
            .ignoresSafeArea()
        }
        .onDrop(of: [.image, .movie, .item], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
            return true
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 0)
                    .strokeBorder(Color.accentColor, lineWidth: 4)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
        .onAppear {
            viewModel.start()
            withAnimation(.easeIn(duration: 0.5).delay(0.25)) { showRings = true }
            withAnimation(.easeIn(duration: 0.4).delay(0.45)) { showText = true }
        }
        .onDisappear { viewModel.stop() }
        .onChange(of: scenePhase) { _, new in
            switch new {
            case .background:
                // Remember that we went to background so we can act on return.
                // scenePhase never jumps directly background→active; it passes
                // through .inactive, so old==.background never holds on .active.
                didBackground = true
                // Stop the service immediately so connected peers receive a
                // .notConnected callback right away instead of waiting for timeout.
                viewModel.handleBackground()

            case .active where didBackground:
                didBackground = false
                // 1. Invalidate connections and restart discovery.
                viewModel.handleForeground()
                // 2. Restart entry animations: remove the views first so their
                //    @State resets and onAppear fires again on re-insertion.
                showRings = false
                showText  = false
                withAnimation(.easeIn(duration: 0.5).delay(0.25)) { showRings = true }
                withAnimation(.easeIn(duration: 0.4).delay(0.45)) { showText  = true }

            default:
                break
            }
        }
    }

    // MARK: - Drag & drop

    /// Sends dropped images/documents to the connected peers. Requires at least
    /// one selected (connected) device — otherwise it shows an error toast.
    private func handleDrop(_ providers: [NSItemProvider]) {
        guard !viewModel.connectedPeers.isEmpty else {
            HapticFeedbackService.shared.warning()
            ToastCenter.shared.show(id: "dropNoPeers", duration: 3) {
                WarningToastCapsule(text: String(localized: "Select a device to share with first"))
            }
            return
        }
        Task {
            let imported = await DroppedItemImporter.load(providers)
            if !imported.media.isEmpty { viewModel.sendMedia(imported.media) }
            if !imported.files.isEmpty { viewModel.sendFiles(imported.files) }
        }
    }

    // MARK: - Quick resend

    private var quickSendDialogTitle: String {
        let name = viewModel.quickSendPeer?.displayName ?? ""
        return String(localized: "Send to \(name)", comment: "Sends to the device something was last sent to; followed by its emoji and name")
    }

    // MARK: - Menu

    private var menuButton: some View { menuButton(insetFromCorner: true) }

    private func menuButton(insetFromCorner: Bool) -> some View {
        SettingsMenu(
            viewModel: viewModel.settings,
            onEditProfile: { viewModel.goBack() },
            lastRecipientName: viewModel.lastRecipientName,
            onQuickResend: { viewModel.quickResend() },
            onRestorePurchases: adBanner.map { banner in { Task { await banner.restore() } } },
            insetFromCorner: insetFromCorner
        )
        // On the button, not the screen: a wide screen shows the dialog as a
        // popover pointing at the view it is attached to.
        .confirmationDialog(
            quickSendDialogTitle,
            isPresented: Binding(
                get: { viewModel.quickSendPeer != nil },
                set: { if !$0 { viewModel.quickSendPeer = nil } }
            ),
            titleVisibility: .visible,
            presenting: viewModel.quickSendPeer
        ) { peer in
            Button("Text") { textShare = .only(peer) }
            Button("Gallery") { mediaPicker = .only(peer) }
            Button("Files") { filePicker = .only(peer) }
            Button("Pasteboard") { viewModel.beginPasteboardShare(to: peer) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Width of a column at the trailing edge that the safe area leaves out
    /// in portrait — iPhone Duo's outer screen keeps its camera and status
    /// there — or 0. Ordinary iPhones have no side insets in portrait.
    nonisolated static func sideColumnWidth(_ trailingInset: CGFloat) -> CGFloat {
        trailingInset >= 44 ? trailingInset : 0
    }

    /// Top of the ⋯ button in a side column: just below the status items
    /// (time, Wi-Fi) the system draws at the top of that column. Measured on
    /// iPhone Duo's outer screen, where they end about 150 pt down.
    private static let sideColumnMenuTop: CGFloat = 164

    /// The ⋯ button in portrait: in the side column when there is one, so it
    /// sits at the screen edge instead of over the hero's rings; otherwise in
    /// the safe area's top-trailing corner.
    @ViewBuilder
    private func portraitMenuButton(sideColumnWidth: CGFloat) -> some View {
        if sideColumnWidth > 0 {
            menuButton(insetFromCorner: false)
                .frame(width: sideColumnWidth)
                .padding(.top, Self.sideColumnMenuTop)
                .offset(x: sideColumnWidth)
        } else {
            menuButton
        }
    }

    // MARK: - Layouts

    /// Shown in place of the peer grid while no peers are discovered: the
    /// shimmering "Searching..." text normally, or a static explainer with a
    /// Settings shortcut when local network access can't be confirmed.
    @ViewBuilder
    private func emptyStateContent() -> some View {
        if showText {
            VStack {
                Spacer()
                Group {
                    if viewModel.isLocalNetworkUnconfirmed {
                        LocalNetworkAccessNotice()
                    } else {
                        SearchingText()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                Spacer()
                Spacer()
            }
            .transition(.opacity)
        }
    }

    nonisolated private static let portraitSpace = "searchPortrait"

    /// Room one row of devices needs below the hero: bubble, name and gap.
    private static let peerRowRoom: CGFloat = 150

    /// On short screens (a closed iPhone Duo) the shared-items card fills the
    /// gap between the hero and the curtain, leaving no device to tap. The
    /// hero then steps aside for the devices until the share is sent or
    /// discarded.
    private func heroMakesRoom(height: CGFloat) -> Bool {
        sharedCardCover > 0 && !viewModel.discoveredPeers.isEmpty
            && height - portraitHeroBottom - portraitCurtainCover - sharedCardCover < Self.peerRowRoom
    }

    /// - Parameter height: from the top safe area to the screen's bottom edge.
    private func portraitLayout(maxSheetWidth: CGFloat?, sideColumnWidth: CGFloat, height: CGFloat) -> some View {
        let hidesHero = heroMakesRoom(height: height)
        // Without the hero, the first row starts just below the menu button.
        let gridTop: CGFloat = hidesHero ? 36 : portraitHeroBottom
        return ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()

            // Peers fill the whole screen behind the hero: the first row starts
            // right below it, so the space above the collapsed curtain holds as
            // many peers as possible, and rows scrolled up fade out under it.
            ZStack {
                if viewModel.discoveredPeers.isEmpty {
                    emptyStateContent()
                        .padding(.top, portraitHeroBottom)
                        .padding(.bottom, portraitCurtainCover)
                } else {
                    SearchPeerGrid(
                        viewModel: viewModel,
                        topPadding: gridTop + 24,
                        bottomInset: portraitCurtainCover + 16 + sharedCardCover,
                        fadeUnderHeroBottom: gridTop
                    )
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.35), value: viewModel.discoveredPeers.isEmpty)

            // Pinned to the top, above the peers, at a position that doesn't
            // depend on the peer list.
            VStack(spacing: 0) {
                SearchHeroSection(viewModel: viewModel, namespace: namespace, showRings: showRings)
                    .padding(.top, 60)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named(Self.portraitSpace)).maxY
                    } action: { portraitHeroBottom = $0 }
                Spacer(minLength: 0)
            }
            .opacity(hidesHero ? 0 : 1)
            .allowsHitTesting(!hidesHero)
            .accessibilityHidden(hidesHero)
        }
        .animation(.easeInOut(duration: 0.35), value: hidesHero)
        .coordinateSpace(.named(Self.portraitSpace))
        .overlay(alignment: .topTrailing) { portraitMenuButton(sideColumnWidth: sideColumnWidth) }
        // Above the collapsed curtain; an expanded curtain covers it.
        .overlay(alignment: .bottom) {
            sharedItemsCard
                .padding(.bottom, portraitCurtainCover + 12)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay {
            portraitCurtainView(maxSheetWidth: maxSheetWidth).ignoresSafeArea()
        }
    }

    /// Landscape: peers on the left, curtain in a column on the right.
    ///
    /// - iPhone (`heroOnLeft == false`): the hero sits above the curtain's
    ///   collapsed peek in the right column, as before.
    /// - iPad / Mac (`heroOnLeft == true`): there's room for the hero at the
    ///   top of the left column, so the curtain gets the whole right column and
    ///   stays fully open.
    ///
    /// Either way the ⋯ menu sits at the top-trailing corner of the left
    /// column: free space the curtain can never cover, even when expanded.
    private func landscapeLayout(leftWidth: CGFloat,
                                 curtainPanelWidth: CGFloat,
                                 curtainRightMargin: CGFloat,
                                 heroOnLeft: Bool) -> some View {
        ZStack(alignment: .leading) {
            Color(.systemGroupedBackground).ignoresSafeArea()

            VStack(spacing: 0) {
                if heroOnLeft {
                    SearchHeroSection(viewModel: viewModel, namespace: namespace, showRings: showRings)
                        .padding(.top, 48)
                        .zIndex(1)
                }
                ZStack {
                    if viewModel.discoveredPeers.isEmpty {
                        emptyStateContent()
                    } else {
                        SearchPeerGrid(viewModel: viewModel,
                                       bottomInset: (adBanner == nil ? 40 : 16) + sharedCardCover)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeInOut(duration: 0.35), value: viewModel.discoveredPeers.isEmpty)
                .overlay(alignment: .bottom) { sharedItemsCard.padding(.bottom, 12) }

                // The curtain owns the right column in landscape, so the
                // banner sits under the peers, where nothing ever covers it.
                if let adBanner {
                    AdBannerView(viewModel: adBanner)
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                }
            }
            .frame(width: leftWidth)
        }
        .overlay(alignment: .trailing) {
            ZStack {
                if !heroOnLeft {
                    // Hero centred vertically between the top edge and the curtain peek.
                    // VStack distributes space: Spacer / hero / Spacer / 208pt peek reserve.
                    VStack(spacing: 0) {
                        Spacer()
                        SearchHeroSection(viewModel: viewModel, namespace: namespace, showRings: showRings)
                        Spacer()
                        Color.clear.frame(height: 208)
                    }
                }

                // Curtain fills the panel. PassthroughView passes touches
                // through the transparent area so the hero above remains tappable.
                landscapeCurtainView(pinnedExpanded: heroOnLeft)
                    .ignoresSafeArea()
            }
            .frame(width: curtainPanelWidth)
            .padding(.trailing, curtainRightMargin)
        }
        .overlay(alignment: .topLeading) {
            menuButton
                .frame(width: leftWidth, alignment: .trailing)
        }
    }

    /// Items shared in from another app, waiting for devices; empty otherwise.
    private var sharedItemsCard: some View {
        ZStack {
            if let plan = viewModel.pendingSharedItems {
                SharedItemsCard(
                    plan: plan,
                    hasConnections: !viewModel.connectedPeers.isEmpty,
                    onDiscard: tapShare { viewModel.discardSharedItems() },
                    onSend: { viewModel.sendSharedItems() }
                )
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: viewModel.pendingSharedItems?.id)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height > 0 ? proxy.size.height + 12 : 0
        } action: { sharedCardCover = $0 }
    }

    /// Wraps a share-button action with a light tap haptic — every curtain
    /// button (text/photo/file/contact/pasteboard) routes through this.
    private func tapShare(_ action: @escaping () -> Void) -> () -> Void {
        { HapticFeedbackService.shared.light(); action() }
    }

    private func portraitCurtainView(maxSheetWidth: CGFloat?) -> some View {
        TransferCurtainView(
            viewModel: viewModel,
            maxSheetWidth: maxSheetWidth,
            onShareText:       tapShare { textShare = .everyConnected },
            onSharePhoto:      tapShare { mediaPicker = .everyConnected },
            onShareFile:       tapShare { filePicker = .everyConnected },
            onShareContact:    tapShare { showContactPicker = true },
            onSharePasteboard: tapShare { viewModel.beginPasteboardShare() },
            topAccessory: adBanner.map { AnyView(AdBannerView(viewModel: $0)) },
            onCoveredHeightChange: { portraitCurtainCover = $0 }
        )
    }

    /// Landscape variant: scrim suppressed so the dark backdrop doesn't appear
    /// over the hero when the curtain expands. Shadow is unchanged from portrait.
    private func landscapeCurtainView(pinnedExpanded: Bool) -> some View {
        TransferCurtainView(
            viewModel: viewModel,
            disableScrim: true,
            pinnedExpanded: pinnedExpanded,
            onShareText:       tapShare { textShare = .everyConnected },
            onSharePhoto:      tapShare { mediaPicker = .everyConnected },
            onShareFile:       tapShare { filePicker = .everyConnected },
            onShareContact:    tapShare { showContactPicker = true },
            onSharePasteboard: tapShare { viewModel.beginPasteboardShare() }
        )
    }
}

// MARK: - Previews

#if DEBUG

@MainActor
private final class PreviewNearbyService: NearbySessionService {
    var delegate: (any NearbySessionServiceDelegate)?
    func start(displayName: String, deviceID: UUID) {}
    func stop() {}
    func connect(to peer: Peer, isReconnect: Bool) {}
    func send(text: String, to peer: Peer) {}
    func acceptInvitation(from peer: Peer) {}
    func declineInvitation(from peer: Peer) {}
}

@MainActor
private final class PreviewLocalNetworkAccessGate: LocalNetworkAccessGate {
    var result = true
    func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) { onResult(result) }
    func stop() {}
}

@MainActor
private final class PreviewNetworkPathMonitor: NetworkPathMonitoring {
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
}

@MainActor
private final class PreviewHapticsGate: HapticsGate {
    func light() {}
    func heavy() {}
    func success() {}
    func warning() {}
}

private func makePeer(_ name: String) -> Peer { Peer(displayName: name) }

private func previewVM(
    peers: [Peer], states: [Peer: PeerConnectionState] = [:], localNetworkAccessConfirmed: Bool = true
) -> SearchViewModel {
    let gate = PreviewLocalNetworkAccessGate()
    gate.result = localNetworkAccessConfirmed
    let vm = SearchViewModel(emoji: "🐟", name: "Fantastic Fish", deviceID: UUID(),
                             service: PreviewNearbyService(),
                             localNetworkAccessGate: gate,
                             networkPathMonitor: PreviewNetworkPathMonitor(),
                             connectionHistory: InMemoryConnectionHistoryStore(),
                             historyStore: .preview,
                             haptics: PreviewHapticsGate(),
                             onBack: {})
    vm.discoveredPeers = peers
    vm.peerStates = states
    return vm
}

private let samplePeers: [Peer] = [
    makePeer("🦙 Happy Llama"),    makePeer("🦒 Cunning Giraffe"),
    makePeer("🐺 Puffy Wolf"),     makePeer("🐱 Sly Cat"),
    makePeer("🦅 Swift Eagle"),    makePeer("🦋 Vivid Butterfly"),
    makePeer("🌟 Radiant Star"),   makePeer("🌊 Crashing Wave"),
    makePeer("🌙 Crescent Moon"),  makePeer("☄️ Blazing Comet"),
    makePeer("🌺 Cherry Blossom"), makePeer("🦩 Pink Flamingo"),
    makePeer("🐙 Inky Octopus"),   makePeer("🦈 Silent Shark"),
    makePeer("🌵 Desert Cactus"),
]

#Preview("Searching — no peers") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: []), namespace: ns)
}

#Preview("1 peer") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: Array(samplePeers.prefix(1))), namespace: ns)
}

#Preview("2 peers") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: Array(samplePeers.prefix(2))), namespace: ns)
}

#Preview("3 peers") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: Array(samplePeers.prefix(3))), namespace: ns)
}

#Preview("4 peers") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: Array(samplePeers.prefix(4))), namespace: ns)
}

#Preview("5 peers") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: Array(samplePeers.prefix(5))), namespace: ns)
}

#Preview("15 peers (scroll)") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: samplePeers), namespace: ns)
}

#Preview("State: connecting") {
    @Previewable @Namespace var ns
    let p = samplePeers[0]
    SearchView(viewModel: previewVM(peers: [p, samplePeers[1]], states: [p: .connecting]), namespace: ns)
}

#Preview("State: connected") {
    @Previewable @Namespace var ns
    let p0 = samplePeers[0]; let p1 = samplePeers[1]
    SearchView(viewModel: previewVM(peers: [p0, p1, samplePeers[2], samplePeers[3]],
                                    states: [p0: .connected, p1: .connected]), namespace: ns)
}

#Preview("State: rejected") {
    @Previewable @Namespace var ns
    let p = samplePeers[0]
    SearchView(viewModel: previewVM(peers: [p, samplePeers[1]], states: [p: .rejected]), namespace: ns)
}

#Preview("No local network access") {
    @Previewable @Namespace var ns
    SearchView(viewModel: previewVM(peers: [], localNetworkAccessConfirmed: false), namespace: ns)
}

#endif
