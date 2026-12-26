import CoreUI
import SwiftUI

/// One frame of the story: two phones side by side, and what passes between
/// them. Everything stands where `StoryPose` puts it, so a moment always looks
/// the same. Scales to the space it gets.
struct StoryScene: View {
    let pose: StoryPose
    /// The running clock, nil to hold endless motion still.
    let ambient: Double?
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        GeometryReader { geo in
            let size = StoryPose.sceneSize
            let scale = min(geo.size.width / size.width, geo.size.height / size.height)
            scene
                .frame(width: size.width, height: size.height)
                .environment(\.layoutDirection, .leftToRight)
                .environment(\.storyIsMirrored, layoutDirection == .rightToLeft)
                .scaleEffect(x: layoutDirection == .rightToLeft ? -scale : scale, y: scale)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        // Text in the picture is part of the picture.
        .dynamicTypeSize(.large)
    }

    private var scene: some View {
        ZStack(alignment: .topLeading) {
            ForEach(pose.waves.indices, id: \.self) { index in
                Circle().stroke(Color.accentColor, lineWidth: 2)
                    .frame(width: 172, height: 172)
                    .scaleEffect(pose.waves[index].scale)
                    .opacity(pose.waves[index].opacity)
                    .centered(x: pose.waves[index].x, y: pose.waves[index].y)
            }
            otherPhone.pose(pose.other.layer)
            androidPhone.pose(pose.android)
            myPhone.pose(pose.mine.layer)

            label("iPhone").centered(x: StoryPose.mineX + 86, y: 418)
            label("Android").centered(x: StoryPose.otherX + 86, y: 418)

            flying(.photo) { StoryPhoto().frame(width: 88, height: 58) }
            flying(.file) { StoryFile() }
            flying(.text) { StoryMessage() }
            flying(.browserPhoto) { StoryPhoto().frame(width: 88, height: 58) }
            Circle()
                .fill(Color.primary.opacity(0.22))
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
                .frame(width: 32, height: 32)
                .scaleEffect(pose.tap.scale)
                .opacity(pose.tap.opacity)
                .centered(x: pose.tap.x, y: pose.tap.y)
        }
        .scaleEffect(pose.cameraScale, anchor: UnitPoint(x: pose.cameraX / StoryPose.sceneSize.width, y: 0.49))
        // Fades as one picture. Layer by layer, the dark cases would show
        // through the screens.
        .compositingGroup()
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .unmirrored()
            .opacity(pose.labels)
    }

    @ViewBuilder
    private func flying(_ item: StoryItem, @ViewBuilder content: () -> some View) -> some View {
        if let layer = pose.flying[item], layer.opacity > 0 {
            content()
                .scaleEffect(layer.scale)
                .rotationEffect(.degrees(layer.rotation))
                .opacity(layer.opacity)
                .centered(x: layer.x, y: layer.y)
        }
    }

    // MARK: This device

    private var myPhone: some View {
        StoryPhone(
            owner: .me, phone: pose.mine,
            codeButtonScale: pose.codeButtonScale, codeButtonActive: pose.codeButtonActive, ambient: ambient
        ) {
        } front: {
            ZStack(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                    .fill(Color.storyCurtain)
                    .overlay {
                        UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                            .stroke(Color.storyGlassRim, lineWidth: 0.8)
                    }
                VStack(spacing: 18) {
                    Capsule().fill(Color.storyLine).frame(width: 22, height: 3)
                    StoryCode().frame(width: 124, height: 124).unmirrored()
                    VStack(spacing: 6) {
                        Capsule().fill(Color.storyLine).frame(width: 96, height: 5)
                        Capsule().fill(Color.storyLine).frame(width: 62, height: 5)
                    }
                }
                .padding(.top, 8)
            }
            .pose(pose.codeSheet)
        }
    }

    // MARK: Another iPhone

    private var otherPhone: some View {
        StoryPhone(owner: .iPhone, phone: pose.other, ambient: ambient) {
            ZStack(alignment: .topLeading) {
                received(pose.receivedPhoto) { StoryPhoto().frame(width: 100, height: 66) }
                received(pose.receivedFile) { StoryFile() }
                received(pose.receivedText) { StoryMessage() }
            }
            .padding(.top, 86)
            .padding(.leading, 12)
        } front: {
            Color.black.opacity(0.34 * pose.request.opacity)
            requestAlert
        }
    }

    private func received(_ layer: StoryPose.Layer, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 7) {
            EmojiGlyph(emoji: "🦊", size: 12).unmirrored()
                .frame(width: 22, height: 22)
                .background { PaintedGlass(shape: Circle()) }
            content()
        }
        .pose(layer, anchor: .topLeading)
    }

    private var requestAlert: some View {
        VStack(spacing: 8) {
            StoryDevicePicture(device: .me, diameter: 58)
            Text("Connection Request")
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .unmirrored()
            HStack(spacing: 7) {
                answer("Decline", foreground: Color(.systemRed), background: Color.storyLine.opacity(0.45))
                answer("Accept", foreground: .white, background: .accentColor)
                    .scaleEffect(1 - 0.1 * pose.acceptPressed)
            }
        }
        .padding(10)
        .frame(width: 148)
        .background { PaintedGlass(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
        .scaleEffect(pose.request.scale)
        .opacity(pose.request.opacity)
        .centered(x: 86, y: 174)
    }

    private func answer(_ title: LocalizedStringKey, foreground: Color, background: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(foreground)
            .unmirrored()
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity)
            .frame(height: 27)
            .background(background, in: Capsule())
    }

    // MARK: Android phone

    private var androidPhone: some View {
        StoryPhoneCase(isAndroid: true) {
            camera
            webPage.pose(pose.page)
        }
    }

    /// The camera app, pointed at the QR code.
    private var camera: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.24), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
            ZStack {
                StoryCode().frame(width: 88, height: 88).unmirrored().pose(pose.cameraCode)
                ViewfinderCorners()
                    .stroke(pose.codeFound > 0.4 ? Color(.systemYellow) : .white,
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 108, height: 108)
                    .scaleEffect(pose.viewfinder.scale)
            }
            .centered(x: 86, y: 146)
            HStack(spacing: 5) {
                Image(systemName: "globe").unmirrored()
                Text(verbatim: "FileTransfer").unmirrored()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Color(.systemYellow), in: Capsule())
            .pose(pose.openPage)
            .centered(x: 86, y: 241)
            Circle().fill(.white).padding(3)
                .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                .frame(width: 38, height: 38)
                .centered(x: 86, y: 318)
        }
        .frame(width: StoryPose.phoneSize.width, height: StoryPose.phoneSize.height)
    }

    private var webPage: some View {
        ZStack(alignment: .topLeading) {
            Color.storyScreen
            HStack(spacing: 4) {
                Image(systemName: "globe").unmirrored()
                Text(verbatim: "FileTransfer").unmirrored()
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 150, height: 21)
            .background(Color.storyLine.opacity(0.45), in: Capsule())
            .centered(x: 86, y: 37)

            HStack(spacing: 7) {
                StoryDevicePicture(device: .me, diameter: 30)
                    .frame(width: 30, height: 30)
                    .background { PaintedGlass(shape: Circle()) }
                Capsule().fill(Color.storyLine).frame(width: 58, height: 5)
                Spacer(minLength: 0)
                Circle().fill(Color(.systemGreen)).frame(width: 7, height: 7)
            }
            .frame(width: 146)
            .centered(x: 86, y: 74)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.storyCurtain)
                .frame(width: 152, height: 206)
                .centered(x: 86, y: 202)
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 30))
                .foregroundStyle(Color.storyLine)
                .unmirrored()
                .opacity(pose.pageEmpty)
                .centered(x: 86, y: 196)
            VStack(spacing: 8) {
                StoryPhoto().frame(width: 134, height: 92)
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 134, height: 28)
                    .background(Color.accentColor, in: Capsule())
            }
            .pose(pose.pagePhoto)
            .centered(x: 86, y: 176)

            Image(systemName: "arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 152, height: 30)
                .background(Color.accentColor, in: Capsule())
                .centered(x: 86, y: 333)
        }
        .frame(width: StoryPose.phoneSize.width, height: StoryPose.phoneSize.height)
    }
}

/// Four corners of a square, as cameras draw around a code.
private nonisolated struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.width * 0.1, arm = rect.width * 0.22
        var path = Path()
        for (x, y) in [(rect.minX, rect.minY), (rect.maxX, rect.minY), (rect.maxX, rect.maxY), (rect.minX, rect.maxY)] {
            let dx: CGFloat = x == rect.minX ? 1 : -1, dy: CGFloat = y == rect.minY ? 1 : -1
            path.move(to: CGPoint(x: x + dx * arm, y: y))
            path.addLine(to: CGPoint(x: x + dx * radius, y: y))
            path.addQuadCurve(to: CGPoint(x: x, y: y + dy * radius), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + dy * arm))
        }
        return path
    }
}
