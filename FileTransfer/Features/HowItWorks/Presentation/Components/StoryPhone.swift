import SwiftUI

/// The case around a small screen.
struct StoryPhoneCase<Content: View>: View {
    var isAndroid = false
    @ViewBuilder let content: Content

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isAndroid ? 20 : 29, style: .continuous)
    }

    var body: some View {
        let size = StoryPose.phoneSize
        ZStack(alignment: .topLeading) { content }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color.storyScreen)
            .clipShape(shape)
            .overlay(alignment: .top) {
                Capsule().fill(.black)
                    .frame(width: isAndroid ? 8 : 46, height: isAndroid ? 8 : 13)
                    .padding(.top, isAndroid ? 9 : 7)
            }
            .background {
                // The shadow falls from a plain shape: from the screen itself
                // it would be blurred anew on every frame.
                shape.inset(by: -4).fill(Color.storyBezel)
                    .overlay(shape.inset(by: -4.5).stroke(Color.storyBezelRim, lineWidth: 1))
                    .shadow(color: .storyShadow.opacity(0.22), radius: 14, y: 12)
            }
            // Slides in and out as one picture (see `StoryScene`).
            .compositingGroup()
    }
}

/// The app on a small phone: an avatar, bubbles around it and the curtain with
/// four share buttons. A likeness, not a copy: it holds no text but the names
/// of the devices, so it needn't follow every change to the real screen.
struct StoryPhone<Curtain: View, Front: View>: View {
    let owner: StoryDevice
    let phone: StoryPose.Phone
    var codeButtonScale = 1.0
    var codeButtonActive = 0.0
    /// Clock for the spinning ring of a bubble that waits for an answer.
    let ambient: Double?
    /// Inside the curtain, below the share buttons.
    @ViewBuilder var curtainContent: Curtain
    /// In front of everything on the screen.
    @ViewBuilder var front: Front

    private static var shareButtons: [(symbol: String, color: Color)] {
        [
            ("doc.on.clipboard.fill", Color(.systemIndigo)), ("doc.fill", Color(.systemBlue)),
            ("photo.fill", Color(.systemPink)), ("text.bubble.fill", Color(.systemGreen)),
        ]
    }

    var body: some View {
        StoryPhoneCase {
            ForEach(phone.rings.indices, id: \.self) { index in
                Circle().fill(Color.accentColor.opacity(0.13))
                    .frame(width: 62, height: 62)
                    .pose(phone.rings[index])
                    .centered(x: 86, y: 88)
            }
            avatar
            // In a fixed order, so a bubble keeps its identity between frames.
            ForEach([StoryDevice.me, .iPhone, .mac, .android, .pc], id: \.self) { device in
                if let bubble = phone.bubbles[device] {
                    StoryBubble(device: device, bubble: bubble, ambient: ambient)
                        .centered(x: bubble.layer.x, y: bubble.layer.y)
                }
            }
            curtain.offset(y: phone.curtainTop)
            front
        }
    }

    @ViewBuilder
    private var avatar: some View {
        ZStack {
            PaintedGlass(shape: Circle(), top: .storyHeroTop, bottom: .storyHeroBottom)
            StoryDevicePicture(device: owner, diameter: 62)
        }
        .frame(width: 62, height: 62)
        .centered(x: 86, y: 88)

        StoryName(device: owner).foregroundStyle(.secondary).centered(x: 86, y: 131)
        StoryBadge(symbol: "qrcode", size: 23, active: codeButtonActive)
            .scaleEffect(codeButtonScale)
            .centered(x: 112, y: 111)
        StoryBadge(symbol: "ellipsis", size: 22, tint: .primary).centered(x: 150, y: 39)
    }

    private var curtain: some View {
        ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                .fill(Color.storyCurtain)
                .overlay {
                    UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                        .stroke(Color.storyGlassRim, lineWidth: 0.8)
                }
            Capsule().fill(Color.storyLine).frame(width: 22, height: 3).centered(x: 86, y: 8)
            ForEach(Self.shareButtons.indices, id: \.self) { index in
                let button = Self.shareButtons[index]
                Image(systemName: button.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(button.color)
                    .unmirrored()
                    .frame(width: 32, height: 32)
                    .background(button.color.opacity(0.16), in: Circle())
                    .scaleEffect(1 - 0.16 * phone.pressed[index])
                    .centered(x: StoryPose.shareButtonX[index], y: StoryPose.shareButtonY)
            }
            .opacity(0.36 + 0.64 * phone.canShare)
            Capsule().fill(Color.storyLine).frame(width: 146, height: 0.8).centered(x: 86, y: 72)
            curtainContent
        }
        .frame(width: StoryPose.phoneSize.width, height: StoryPose.phoneSize.height)
    }
}

// MARK: - Bubble

private struct StoryBubble: View {
    let device: StoryDevice
    let bubble: StoryPose.Bubble
    let ambient: Double?

    private static let diameter: CGFloat = 54

    var body: some View {
        ZStack {
            PaintedGlass(shape: Circle())
            Circle().fill(Color.storyConnected)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2.2))
                .opacity(bubble.connected)
            StoryDevicePicture(device: device, diameter: Self.diameter)
                .opacity(1 - 0.5 * bubble.asking)
            Circle().inset(by: 1.2).trim(from: 0, to: 0.72)
                .stroke(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .rotationEffect(.degrees((ambient ?? 0) * 360 - 90))
                .opacity(bubble.asking)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .overlay(alignment: .bottomTrailing) {
            if device.isBrowser { StoryBadge(symbol: "globe", size: 18).offset(x: 3, y: 3) }
        }
        .overlay { StoryName(device: device).offset(y: 37) }
        .scaleEffect(bubble.layer.scale)
        .opacity(bubble.layer.opacity)
    }
}

/// The name under a device. Names are the story's own, not the generated ones
/// the app gives: they say what kind of device it is. A device has the same
/// name on its own screen and on every other one.
struct StoryName: View {
    let device: StoryDevice

    private var name: Text {
        switch device {
        // A model name, the same in every language.
        case .me: Text(verbatim: "iPhone 17")
        case .iPhone: Text("Another iPhone")
        case .mac: Text("Another Mac")
        case .pc: Text("Another PC")
        case .android: Text("Another Android")
        }
    }

    var body: some View {
        name
            .font(.system(size: 9.5, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 78)
            .unmirrored()
    }
}
