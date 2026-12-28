import AdsFeature
import CoreSystemInterfaces
import CoreUI
import Domain
import ShareHandoff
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

public struct SearchView: View {
    public var viewModel: SearchViewModel
    public var namespace: Namespace.ID
    /// Banner slot above the curtain in portrait; nil hides it entirely.
    public var adBanner: AdBannerViewModel? = nil
    /// Draws an ad in that slot.
    public var adCard: (NativeAdContent) -> AnyView = { AnyView(SampleAdCard(content: $0)) }
    public var onShowHowItWorks: () -> Void = {}
    public var onShowPermissions: () -> Void = {}
    public var onShowPrivacyPolicy: () -> Void = {}
    public var onSendFeedback: () -> Void = {}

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
    /// safe area. Peers sit below it and scroll up behind it.
    @State private var portraitHeroBottom: CGFloat = 255
    /// The same as `portraitCurtainCover`, for the open Duo's landscape curtain.
    @State private var landscapeCurtainCover: CGFloat = 208
    /// The hero's top centre in the window while it has a column of its own.
    /// The layouts without one clear it when they appear; clearing it when the
    /// column goes would undo what the next layout has already set.
    @State private var columnHeroTop: CGPoint?
    @State private var sendsAreBelowPeers = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    public init(
        viewModel: SearchViewModel,
        namespace: Namespace.ID,
        adBanner: AdBannerViewModel? = nil,
        adCard: @escaping (NativeAdContent) -> AnyView = { AnyView(SampleAdCard(content: $0)) },
        onShowHowItWorks: @escaping () -> Void = {},
        onShowPermissions: @escaping () -> Void = {},
        onShowPrivacyPolicy: @escaping () -> Void = {},
        onSendFeedback: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.namespace = namespace
        self.adBanner = adBanner
        self.adCard = adCard
        self.onShowHowItWorks = onShowHowItWorks
        self.onShowPermissions = onShowPermissions
        self.onShowPrivacyPolicy = onShowPrivacyPolicy
        self.onSendFeedback = onSendFeedback
    }

    private func historyChoice(for id: UUID) -> Binding<ReceivedHistoryChoice> {
        let history = viewModel.receivedHistory
        return Binding { history.choice(for: id) } set: { history.choose($0, for: id) }
    }

    public var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let isIPad = horizontalSizeClass == .regular
            let landscapeStyle = LandscapeStyle(
                isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                isRegularWidth: isIPad,
                screenSize: CGSize(
                    width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                    height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
                )
            )
            let curtainPanelWidth = landscapeStyle.curtainWidth(
                in: geo.size,
                screenWidth: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                trailingInset: geo.safeAreaInsets.trailing
            )
            let curtainRightMargin = landscapeStyle.curtainTrailingMargin(inset: geo.safeAreaInsets.trailing)
            let leftWidth: CGFloat = geo.size.width - curtainPanelWidth - curtainRightMargin
            // Portrait iPad: centre the sheet at 2/3 of portrait width; iPhone full-width.
            let portraitMaxSheetWidth: CGFloat? = isIPad
                ? min(geo.size.width * (2.0 / 3.0), 620)
                : nil

            if isLandscape {
                landscapeLayout(leftWidth: leftWidth,
                                curtainPanelWidth: curtainPanelWidth,
                                curtainRightMargin: curtainRightMargin,
                                style: landscapeStyle,
                                sideColumnWidth: Self.sideColumnWidth(geo.safeAreaInsets.trailing),
                                safeAreaBottom: geo.safeAreaInsets.bottom)
            } else {
                portraitLayout(maxSheetWidth: portraitMaxSheetWidth,
                               sideColumnWidth: Self.sideColumnWidth(geo.safeAreaInsets.trailing))
                    .overlay(alignment: .top) {
                        // In the free strip above the hero, between the corners' buttons.
                        sendsCapsule(maxWidth: geo.size.width - 2 * 72)
                    }
            }
        }
        .background(ToastHost(
            // An open Duo has its sends elsewhere.
            topInset: viewModel.sendStatuses.isEmpty || sendsAreBelowPeers ? 0 : SendsCapsule.height + 6,
            heroTop: columnHeroTop
        ))
        .onChange(of: viewModel.sends.all.isEmpty) { viewModel.closeSendsWhenEmpty() }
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
            content: DisconnectAlert(
                peers: viewModel.disconnectQuestion,
                onDisconnect: { viewModel.answerDisconnectQuestion(true) },
                onStay: { viewModel.answerDisconnectQuestion(false) }
            ),
            isVisible: viewModel.disconnectQuestion != nil,
            isInteractive: true,
            hideDelay: 0.45
        ))
        .background(PinnedWindow(
            content: TrustAlert(
                request: viewModel.devices.trust.request,
                onConfirm: { viewModel.confirmTrust() },
                onCancel: { viewModel.devices.trust.cancel() }
            ),
            isVisible: viewModel.devices.trust.request != nil,
            isInteractive: true,
            hideDelay: 0.45
        ))
        .sheet(isPresented: Bindable(viewModel.devices).isOpen) {
            KnownDevicesView(
                devices: viewModel.devices,
                connectedPeers: viewModel.connectedPeers,
                onTrust: { viewModel.devices.startTrusting($0) },
                onForget: { viewModel.forget($0) },
                onClose: { viewModel.devices.isOpen = false }
            )
        }
        .background(PinnedWindow(
            content: ReceivedTextAlert(
                message: viewModel.receivedMessage,
                historyChoice: historyChoice(for:),
                onDismiss: { viewModel.receivedMessage = nil },
                onCopied: showCopied,
                onOpenLink: { viewModel.openLink($0) },
                onShareLink: { viewModel.shareLink($0) }
            )
            .pastTransfersQuestion(viewModel.receivedHistory, for: viewModel.receivedMessage?.id),
            isVisible: viewModel.receivedMessage != nil,
            isInteractive: true,
            hideDelay: 0.2,
            // The text-selection edit menu (Copy/Look Up/…) always targets the
            // scene's key window — without this it renders behind this overlay.
            becomesKey: true
        ))
        .onChange(of: viewModel.receivingProgress ?? viewModel.browserAccess?.receivingProgress) { _, progress in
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
                thumbnailGate: viewModel.historyThumbnailGate,
                historyChoice: historyChoice(for:),
                onDismiss: { viewModel.receivedMedia = nil },
                onSaveToGallery: { await viewModel.mediaSavingGate.saveToGallery($0) },
                onSaveToFiles:   { viewModel.mediaSavingGate.saveToFiles($0) },
                onShare:         { viewModel.mediaSavingGate.share($0) }
            )
            .pastTransfersQuestion(viewModel.receivedHistory, for: viewModel.receivedMedia?.id),
            isVisible: viewModel.receivedMedia != nil,
            isInteractive: true,
            hideDelay: 0.2
        ))
        .background(PinnedWindow(
            content: ReceivedFileAlert(
                transfer: viewModel.receivedFiles,
                thumbnailGate: viewModel.historyThumbnailGate,
                historyChoice: historyChoice(for:),
                onDismiss: { viewModel.receivedFiles = nil },
                onSaveToFiles: { viewModel.fileSaveService.saveToFiles($0) },
                onShare:       { viewModel.fileSaveService.share($0) }
            )
            .pastTransfersQuestion(viewModel.receivedHistory, for: viewModel.receivedFiles?.id),
            isVisible: viewModel.receivedFiles != nil,
            isInteractive: true,
            hideDelay: 0.2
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
                historyChoice: historyChoice(for:),
                onDismiss: { viewModel.receivedContact = nil },
                onShare: { data in viewModel.shareReceivedContact(vCardData: data) }
            )
            .pastTransfersQuestion(viewModel.receivedHistory, for: viewModel.receivedContact?.id),
            isVisible: viewModel.receivedContact != nil,
            isInteractive: true,
            hideDelay: 0.2
        ))
        .modifier(BrowserAccessPresenter(viewModel: viewModel.browserAccess))
        // Whatever was open would hide what was just shared from another app.
        .onChange(of: viewModel.pendingSharedItems?.id) { _, shared in
            guard shared != nil else { return }
            textShare = nil
            mediaPicker = nil
            filePicker = nil
            showContactPicker = false
            viewModel.devices.isOpen = false
            viewModel.closeWindowsForSharedItems()
        }
        .sheet(item: $textShare) { destination in
            TextShareView(
                onSend: { text in
                    viewModel.haptics.light()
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
        .onChange(of: scenePhase) { _, new in
            switch new {
            case .background:
                // Remember that we went to background so we can act on return.
                // scenePhase never jumps directly background→active; it passes
                // through .inactive, so old==.background never holds on .active.
                didBackground = true

            case .active where didBackground:
                didBackground = false
                // Restart entry animations: remove the views first so their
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
            viewModel.haptics.warning()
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

    private func showCopied() {
        viewModel.haptics.light()
        ToastCenter.shared.show { CopiedToast() }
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
            onShowHowItWorks: onShowHowItWorks,
            onShowPermissions: onShowPermissions,
            onShowDevices: { viewModel.devices.isOpen = true },
            onShowPrivacyPolicy: onShowPrivacyPolicy,
            onSendFeedback: onSendFeedback,
            lastRecipientName: TransferFeatureFlags.quickResend ? viewModel.lastRecipientName : nil,
            onQuickResend: { viewModel.quickResend() },
            onRemoveAds: adBanner.flatMap { banner in banner.offersRemoval ? { banner.asksToRemove = true } : nil },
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

    /// Sizes for the QR button beside the ⋯ button in the phone's hero bar;
    /// as large as the system draws ⋯.
    private static let barButtonSize: CGFloat = 44
    private static let barButtonSpacing: CGFloat = 8

    /// Width of a column at the trailing edge that the safe area leaves out
    /// in portrait — iPhone Duo's outer screen keeps its camera and status
    /// there — or 0. Ordinary iPhones have no side insets in portrait.
    nonisolated static func sideColumnWidth(_ trailingInset: CGFloat) -> CGFloat {
        trailingInset >= 44 ? trailingInset : 0
    }

    /// The ⋯ button in a side column: at its bottom, within the thumb's reach
    /// and clear of the time and Wi-Fi the system draws at its top.
    private func sideColumnMenuButton(width: CGFloat) -> some View {
        menuButton(insetFromCorner: false)
            .frame(width: width)
            .padding(.bottom, 16)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .offset(x: width)
    }

    /// The ⋯ button in portrait: in the side column when there is one, so it
    /// sits at the screen edge instead of over the hero's rings; otherwise in
    /// the safe area's top-trailing corner.
    @ViewBuilder
    private func portraitMenuButton(sideColumnWidth: CGFloat) -> some View {
        if sideColumnWidth > 0 {
            sideColumnMenuButton(width: sideColumnWidth)
        } else {
            menuButton
        }
    }

    // MARK: - Sends

    private func sendsCapsule(maxWidth: CGFloat, opensUpwards: Bool = false, isCompact: Bool = false) -> some View {
        @Bindable var viewModel = viewModel
        return SendsCapsule(
            sends: viewModel.sendStatuses, isExpanded: $viewModel.showsSends, opensUpwards: opensUpwards,
            isCompact: isCompact, maxWidth: maxWidth,
            onCancel: { viewModel.cancelSend($0) }, onRetry: { viewModel.retrySend($0) }, onClose: { viewModel.closeSend($0) }
        )
        .padding(.horizontal, 12)
        .padding(.vertical, isCompact ? 0 : 6)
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

    private func portraitLayout(maxSheetWidth: CGFloat?, sideColumnWidth: CGFloat) -> some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()

            // Peers fill the whole screen behind the hero, so rows scrolled up
            // fade out under it.
            ZStack {
                if viewModel.discoveredPeers.isEmpty {
                    emptyStateContent()
                        .padding(.top, portraitHeroBottom)
                        .padding(.bottom, portraitCurtainCover)
                } else {
                    SearchPeerGrid(
                        viewModel: viewModel,
                        curtainCover: portraitCurtainCover,
                        heroBottom: portraitHeroBottom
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
                    .onAppear { columnHeroTop = nil; sendsAreBelowPeers = false }
                Spacer(minLength: 0)
            }
        }
        .coordinateSpace(.named(Self.portraitSpace))
        .overlay(alignment: .topTrailing) { portraitMenuButton(sideColumnWidth: sideColumnWidth) }
        .overlay {
            portraitCurtainView(maxSheetWidth: maxSheetWidth).ignoresSafeArea()
        }
    }

    /// Landscape: peers on the left, curtain in a column on the right.
    ///
    /// See `LandscapeStyle` for how the two columns are used on each device.
    ///
    /// The ⋯ menu sits where the curtain can never cover it, even when
    /// expanded: at the top-trailing corner of the left column, or on Duo in
    /// the side column with the system's items.
    private func landscapeLayout(leftWidth: CGFloat,
                                 curtainPanelWidth: CGFloat,
                                 curtainRightMargin: CGFloat,
                                 style: LandscapeStyle,
                                 sideColumnWidth: CGFloat,
                                 safeAreaBottom: CGFloat) -> some View {
        // Ordinary iPhones have side insets in landscape too, for the camera;
        // only Duo keeps system items there.
        let menuInSideColumn = style == .heroOverCurtain && sideColumnWidth > 0
        return ZStack(alignment: .leading) {
            Color(.systemGroupedBackground).ignoresSafeArea()

            landscapePeers(style: style, menuAbovePeers: style == .heroOverCurtain && !menuInSideColumn, adMargin: leftWidth < 250 ? 8 : 16, safeAreaBottom: safeAreaBottom)
                .frame(width: leftWidth)
        }
        .overlay(alignment: .trailing) {
            ZStack {
                if style == .heroOverCurtain {
                    // Hero centred vertically between the top edge and the curtain peek.
                    VStack(spacing: 0) {
                        Spacer()
                        columnHero(sendsBelowPeers: true)
                        Spacer()
                        Color.clear.frame(height: landscapeCurtainCover)
                    }
                }

                // Curtain fills the panel. PassthroughView passes touches
                // through the transparent area so the hero above remains tappable.
                landscapeCurtainView(pinnedExpanded: style != .heroOverCurtain, compactActions: style == .phone, topMargin: style.curtainTopMargin)
                    .ignoresSafeArea()
            }
            .frame(width: curtainPanelWidth)
            .padding(.trailing, curtainRightMargin)
        }
        .overlay(alignment: .topLeading) {
            Group {
                if style == .phone {
                    // The open list of sends takes the whole bar.
                    if !viewModel.showsSends || viewModel.sendStatuses.isEmpty {
                        HStack(spacing: Self.barButtonSpacing) {
                            if let browserAccess = viewModel.browserAccess {
                                BrowserAccessButton(viewModel: browserAccess, size: Self.barButtonSize)
                            }
                            menuButton(insetFromCorner: false)
                        }
                        .padding(.top, LandscapeStyle.phoneTopMargin)
                        .padding(.trailing, 14)
                    }
                } else if !menuInSideColumn {
                    menuButton
                }
            }
            .frame(width: leftWidth, alignment: .trailing)
        }
        .overlay(alignment: .trailing) {
            if menuInSideColumn { sideColumnMenuButton(width: sideColumnWidth) }
        }
    }

    /// The left column: the hero (unless it's above the curtain), the peers,
    /// and the ad. The curtain owns the right column, so nothing ever covers
    /// the ad here.
    ///
    /// - Parameter menuAbovePeers: the ⋯ button is in this column's top corner
    ///   with nothing else beside it, so the peers start below it.
    /// - Parameter adMargin: smaller on a closed Duo, whose column is only just
    ///   wide enough for the ad.
    private func landscapePeers(style: LandscapeStyle, menuAbovePeers: Bool, adMargin: CGFloat, safeAreaBottom: CGFloat) -> some View {
        // The home indicator's inset is already a margin, so none is added to it.
        let bottomMargin = max(12, safeAreaBottom)
        let showsAd = adBanner?.showsBanner == true
        // Above the hero where there's room, on a phone in the bar, otherwise
        // below the peers.
        let sendsHeight = style != .heroOverCurtain || viewModel.sendStatuses.isEmpty ? 0 : SendsCapsule.height + 12
        return VStack(spacing: 0) {
            switch style {
            case .wide:
                columnHero(sendsBelowPeers: false)
                    .padding(.top, 48)
                    // Its rings spread over the peers below.
                    .zIndex(1)
            case .phone:
                phoneHeroBar
            case .heroOverCurtain:
                EmptyView()
            }

            ZStack {
                if viewModel.discoveredPeers.isEmpty {
                    emptyStateContent()
                } else {
                    FittedPeerGrid(
                        viewModel: viewModel,
                        bottomInset: bottomMargin + (showsAd ? AdBannerView.height + 12 : 0) + sendsHeight,
                        topInset: menuAbovePeers ? 56 : 8
                    )
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.35), value: viewModel.discoveredPeers.isEmpty)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 6) {
                if style == .heroOverCurtain { sendsCapsule(maxWidth: .infinity, opensUpwards: true) }
                if let adBanner {
                    AdBannerView(viewModel: adBanner, card: adCard)
                        .frame(maxWidth: 520)
                        .padding(.horizontal, adMargin)
                }
            }
            .padding(.bottom, bottomMargin)
        }
        .overlay(alignment: .top) {
            if style == .wide { sendsCapsule(maxWidth: 360) }
        }
        .overlay(alignment: .topLeading) {
            if style == .phone {
                sendsCapsule(maxWidth: .infinity, isCompact: true)
                    // In place of the name; open, over the whole bar.
                    .padding(.leading, viewModel.showsSends ? 0 : 52)
                    .padding(.top, LandscapeStyle.phoneTopMargin)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    /// The hero in one of two columns. Toasts go above it.
    private func columnHero(sendsBelowPeers: Bool) -> some View {
        SearchHeroSection(viewModel: viewModel, namespace: namespace, showRings: showRings)
            .onGeometryChange(for: CGPoint.self) { proxy in
                let frame = proxy.frame(in: .global)
                return CGPoint(x: frame.midX, y: frame.minY)
            } action: {
                columnHeroTop = $0
                sendsAreBelowPeers = sendsBelowPeers
            }
    }

    /// An iPhone in landscape is low, so the hero shrinks into a bar level with
    /// the ⋯ button and the peers get everything below it.
    private var phoneHeroBar: some View {
        HStack(spacing: 10) {
            SearchHeroSection(viewModel: viewModel, namespace: namespace, showRings: showRings, compact: true)
            // A closed Duo's bar is too narrow for most names on one line.
            ViewThatFits(in: .horizontal) {
                Text(viewModel.name).font(.footnote).lineLimit(1)
                Text(viewModel.name).font(.caption2).lineLimit(2)
            }
            .foregroundStyle(.secondary)
            .opacity(viewModel.sendStatuses.isEmpty ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        // Clear of the buttons at the other end of the bar.
        .padding(.trailing, 66 + (viewModel.browserAccess == nil ? 0 : Self.barButtonSize + Self.barButtonSpacing))
        .padding(.top, LandscapeStyle.phoneTopMargin)
        .onAppear { columnHeroTop = nil; sendsAreBelowPeers = false }
    }

    /// Items shared in from another app, waiting for devices; nil otherwise.
    private var sharedItemsCard: AnyView? {
        viewModel.pendingSharedItems.map { plan in
            AnyView(SharedItemsCard(
                plan: plan,
                connectedCount: viewModel.connectedPeers.count,
                waitingFor: viewModel.sharedItemsRecipient.map { Peer(displayName: $0.displayName).nameComponent },
                onDiscard: tapShare { viewModel.discardSharedItems() },
                onSend: { viewModel.sendSharedItems() }
            ))
        }
    }

    /// Wraps a share-button action with a light tap haptic — every curtain
    /// button (text/photo/file/contact/pasteboard) routes through this.
    private func tapShare(_ action: @escaping () -> Void) -> () -> Void {
        { viewModel.haptics.light(); action() }
    }

    private func portraitCurtainView(maxSheetWidth: CGFloat?) -> some View {
        TransferCurtainView(
            viewModel: viewModel,
            maxSheetWidth: maxSheetWidth,
            onShareText:       tapShare { textShare = .everyConnected },
            onTextCopied:      showCopied,
            onSharePhoto:      tapShare { mediaPicker = .everyConnected },
            onShareFile:       tapShare { filePicker = .everyConnected },
            onShareContact:    tapShare { showContactPicker = true },
            onSharePasteboard: tapShare { viewModel.beginPasteboardShare() },
            sharedCard: sharedItemsCard,
            topAccessory: adBanner.map { AnyView(AdBannerView(viewModel: $0, card: adCard)) },
            onCoveredHeightChange: { portraitCurtainCover = $0 }
        )
    }

    /// Landscape variant: scrim suppressed so the dark backdrop doesn't appear
    /// over the hero when the curtain expands. Shadow is unchanged from portrait.
    private func landscapeCurtainView(pinnedExpanded: Bool, compactActions: Bool, topMargin: CGFloat) -> some View {
        TransferCurtainView(
            viewModel: viewModel,
            disableScrim: true,
            pinnedExpanded: pinnedExpanded,
            compactActions: compactActions,
            topMargin: topMargin,
            onShareText:       tapShare { textShare = .everyConnected },
            onTextCopied:      showCopied,
            onSharePhoto:      tapShare { mediaPicker = .everyConnected },
            onShareFile:       tapShare { filePicker = .everyConnected },
            onShareContact:    tapShare { showContactPicker = true },
            onSharePasteboard: tapShare { viewModel.beginPasteboardShare() },
            sharedCard: sharedItemsCard,
            onCoveredHeightChange: { landscapeCurtainCover = $0 }
        )
    }
}

// MARK: - Previews

#if DEBUG

@MainActor
private final class PreviewNearbyService: NearbySessionService {
    var delegate: (any NearbySessionServiceDelegate)?
    func start(displayName: String) {}
    func stop() {}
    func connect(to peer: Peer, isReconnect: Bool) {}
    func send(text: String, to peer: Peer) {}
    func acceptInvitation(from peer: Peer) {}
    func declineInvitation(from peer: Peer) {}
    func forget(_ peer: Peer) {}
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
                             connectionHistory: PreviewConnectionHistory(),
                             historyStore: PreviewHistoryStore(),
                             attachmentCache: PreviewAttachmentCache(),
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
