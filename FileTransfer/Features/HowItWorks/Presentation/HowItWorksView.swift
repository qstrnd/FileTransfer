import SwiftUI

/// What the app is for, told by two small phones in four short chapters, then
/// the permissions it needs. Shown once before the profile screen on first
/// launch, and from the ⋯ menu.
struct HowItWorksView: View {
    var viewModel: HowItWorksViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.freezesMotion) private var freezesMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var focusedTitle: HowItWorksPage?

    private var isStill: Bool { reduceMotion || freezesMotion }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height {
                sideBySide(geo.size)
                    .environment(\.storyHasLargeWords, min(geo.size.width, geo.size.height) > 600)
            } else {
                stacked(geo.size)
                    .environment(\.storyHasLargeWords, geo.size.width > 600)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .contentShape(Rectangle())
        .gesture(swipe)
        .animation(isStill ? nil : .smooth(duration: 0.35), value: viewModel.page)
        // The words need the room more than the picture does, but past this
        // size they'd push it off the screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onChange(of: viewModel.page) { _, page in focusedTitle = page }
        .onChange(of: scenePhase) { _, phase in viewModel.permissions.setActive(phase == .active) }
    }

    // MARK: Layouts

    /// iPhones and iPads held upright, and a closed Duo.
    private func stacked(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            if !viewModel.isAtPermissions {
                HStack { Spacer(); skipButton }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
            stage(sidePadding: 20, isLarge: size.width > 600).padding(.vertical, size.height > 760 ? 12 : 4)
            words(alignment: .center)
                .frame(maxWidth: 520)
                .padding(.horizontal, 28)
                .layoutPriority(1)
            controls
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
    }

    /// Landscape phones, wide iPads, Macs and an open Duo.
    private func sideBySide(_ size: CGSize) -> some View {
        HStack(spacing: size.width * 0.04) {
            stage(sidePadding: 0, isLarge: min(size.width, size.height) > 600).padding(.vertical, size.height > 500 ? 40 : 4)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                words(alignment: .leading).layoutPriority(1)
                Spacer(minLength: 0)
                controls
            }
            .frame(width: min(size.width * 0.42, 420))
            .padding(.top, 60)
            .padding(.bottom, size.height > 500 ? 40 : 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 1100, maxHeight: 860)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            skipButton.padding(.top, 12).padding(.trailing, 20)
        }
    }

    // MARK: Scene

    @ViewBuilder
    private func stage(sidePadding: CGFloat, isLarge: Bool) -> some View {
        if viewModel.isAtPermissions {
            PermissionCards(viewModel: viewModel.permissions, isLarge: isLarge)
                .padding(.horizontal, sidePadding)
                .transition(.opacity.combined(with: .offset(y: 24)))
        } else {
            scene.transition(.opacity)
        }
    }

    private var scene: some View {
        TimelineView(.animation(paused: isStill)) { context in
            if isStill {
                StoryScene(pose: StoryPose(at: viewModel.step.still), ambient: nil)
            } else {
                let frame = viewModel.playback.frame(at: context.date)
                let ambient = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                StoryScene(pose: StoryPose(at: frame.time, ambient: ambient), ambient: ambient)
                    .opacity(frame.opacity)
            }
        }
        // Every frame is already placed; the step's animation is for the words.
        .transaction { $0.animation = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(Text(viewModel.step.pictureDescription))
    }

    // MARK: Words

    /// All chapters are laid out, one is seen: the room they take stays the
    /// same, so the picture above keeps its size from step to step. The
    /// permissions have no picture, and their cards need the room.
    private func words(alignment: HorizontalAlignment) -> some View {
        ViewThatFits(in: .vertical) {
            wordsStack(alignment)
            ScrollView { wordsStack(alignment) }
        }
    }

    private func wordsStack(_ alignment: HorizontalAlignment) -> some View {
        ZStack(alignment: Alignment(horizontal: alignment, vertical: .top)) {
            ForEach(HowItWorksPage.all.filter { $0 == viewModel.page || !viewModel.isAtPermissions && $0 != .permissions }, id: \.self) { page in
                let isShown = page == viewModel.page
                VStack(alignment: alignment, spacing: 10) {
                    Text(page.title)
                        .modifier(StoryWordsFont(phone: .title, large: .largeTitle, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focusedTitle, equals: page)
                    Text(page.explanation)
                        .modifier(StoryWordsFont(phone: .body, large: .title3))
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
                .opacity(isShown ? 1 : 0)
                .offset(x: isShown ? 0 : (page.index > viewModel.page.index ? 24 : -24))
                .accessibilityHidden(!isShown)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 16) {
            if !viewModel.permissionsOnly { pageDots }

            Button { Task { await viewModel.proceed() } } label: {
                Text(mainTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 38)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .keyboardShortcut(.defaultAction)
            .disabled(viewModel.isAtPermissions && viewModel.permissions.isAsking)
        }
    }

    private var pageDots: some View {
        HStack(spacing: 7) {
            ForEach(HowItWorksPage.all, id: \.self) { page in
                let isCurrent = page == viewModel.page
                Capsule()
                    .fill(isCurrent ? Color.accentColor : Color(.systemFill))
                    .frame(width: isCurrent ? 24 : 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private var mainTitle: LocalizedStringKey {
        guard viewModel.isDone else { return "Continue" }
        return viewModel.isReplay ? "Done" : "Get Started"
    }

    /// Not on the permissions, which have no way around them.
    private var skipButton: some View {
        Button { viewModel.skip() } label: {
            Text("Skip").font(.body.weight(.semibold)).padding(.horizontal, 4).frame(minHeight: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .keyboardShortcut(.cancelAction)
        .opacity(viewModel.isAtPermissions ? 0 : 1)
        .disabled(viewModel.isAtPermissions)
        .accessibilityHidden(viewModel.isAtPermissions)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { value in
            let width = value.translation.width
            guard abs(width) > 50, abs(width) > abs(value.translation.height) else { return }
            let isForward = (width < 0) != (layoutDirection == .rightToLeft)
            if isForward { viewModel.showNext() } else { viewModel.showPrevious() }
        }
    }
}

private extension EnvironmentValues {
    /// An iPad, a Mac or an open Duo: there's room for larger words.
    @Entry var storyHasLargeWords = false
}

private struct StoryWordsFont: ViewModifier {
    let phone: Font
    let large: Font
    var weight: Font.Weight = .regular
    @Environment(\.storyHasLargeWords) private var isLarge

    func body(content: Content) -> some View {
        content.font((isLarge ? large : phone).weight(weight))
    }
}

// MARK: - Words

private extension HowItWorksPage {
    var title: LocalizedStringResource {
        switch self {
        case .story(let step): step.title
        case .permissions: "Permissions"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .story(let step): step.explanation
        case .permissions: "You can change your answers in Settings at any time."
        }
    }
}

private extension StoryStep {
    var title: LocalizedStringResource {
        switch self {
        case .find: "Share between devices"
        case .connect: "Tap to connect"
        case .send: "Send anything"
        case .browser: "No app? Use the browser"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .find: "Open FileTransfer on both. They find each other, with no account or internet needed."
        case .connect: "Tap the other device. Once its owner accepts, you’re connected."
        case .send: "Pick photos, videos, files or text. They go straight to the other device."
        case .browser: "Android phones and PCs on your Wi-Fi can join. They scan your QR code or type the address."
        }
    }

    /// What VoiceOver says instead of the animation.
    var pictureDescription: LocalizedStringResource {
        switch self {
        case .find: "Animation: two phones find each other and show each other as bubbles."
        case .connect: "Animation: one phone taps the other’s bubble, and the other phone accepts."
        case .send: "Animation: a photo, a file and a message fly from one phone to the other."
        case .browser: "Animation: an Android phone scans the QR code, opens a web page and receives a photo."
        }
    }
}

#if DEBUG
#Preview {
    HowItWorksView(viewModel: AppCoordinator(scenario: AppScenario(id: .storyFind)).firstLaunchStory!)
}
#endif
