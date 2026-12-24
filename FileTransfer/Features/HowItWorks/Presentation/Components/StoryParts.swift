import SwiftUI

// MARK: - Placement

extension View {
    /// Applies a pose's scale, rotation, offset and opacity.
    func pose(_ layer: StoryPose.Layer, anchor: UnitPoint = .center) -> some View {
        scaleEffect(layer.scale, anchor: anchor)
            .rotationEffect(.degrees(layer.rotation), anchor: anchor)
            .offset(x: layer.x, y: layer.y)
            .opacity(layer.opacity)
    }

    /// Centers the view on a point of the enclosing top-leading stack.
    func centered(x: Double, y: Double) -> some View {
        position(x: x, y: y)
    }
}

/// In right-to-left languages the whole scene is drawn mirrored; what must
/// not be (text, emoji, symbols) mirrors itself back.
private struct Unmirrored: ViewModifier {
    @Environment(\.storyIsMirrored) private var isMirrored
    func body(content: Content) -> some View {
        content
            // Names mix scripts ("iPhone آخر"), so their word order needs it too.
            .environment(\.layoutDirection, isMirrored ? .rightToLeft : .leftToRight)
            .scaleEffect(x: isMirrored ? -1 : 1)
    }
}

extension EnvironmentValues {
    @Entry var storyIsMirrored = false
}

extension View {
    func unmirrored() -> some View { modifier(Unmirrored()) }
}

// MARK: - Painted glass

/// A cheap stand-in for Liquid Glass: many small moving pieces of the real
/// one are slow, and at this size they look the same.
struct PaintedGlass<S: InsettableShape>: View {
    let shape: S
    var top = Color.storyGlassTop
    var bottom = Color.storyGlassBottom

    var body: some View {
        shape
            .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(Color.storyGlassRim, lineWidth: 0.8))
    }
}

/// A small round control with a symbol.
struct StoryBadge: View {
    let symbol: String
    let size: CGFloat
    /// 0…1: filled with the accent color.
    var active = 0.0
    var tint = Color.accentColor

    var body: some View {
        ZStack {
            PaintedGlass(shape: Circle())
            Circle().fill(Color.accentColor).opacity(active)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(active > 0.5 ? AnyShapeStyle(.white) : AnyShapeStyle(tint))
                .unmirrored()
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Things that are sent

/// Hills under a moon.
struct StoryPhoto: View {
    var body: some View {
        Canvas { context, size in
            let sx = size.width / 120, sy = size.height / 80
            func hill(_ points: [(Double, Double)], _ color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: points[0].1 * sy))
                path.addCurve(
                    to: CGPoint(x: 120 * sx, y: points[3].1 * sy),
                    control1: CGPoint(x: points[1].0 * sx, y: points[1].1 * sy),
                    control2: CGPoint(x: points[2].0 * sx, y: points[2].1 * sy)
                )
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: size.height))
                context.fill(path, with: .color(color))
            }
            let sky = Gradient(colors: [Color(.displayP3, red: 0.19, green: 0.18, blue: 0.47), Color(.displayP3, red: 0.42, green: 0.33, blue: 0.66)])
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.fill(Path(ellipseIn: CGRect(x: 77 * sx, y: 21 * sy - 10 * sx, width: 20 * sx, height: 20 * sx)),
                         with: .color(Color(.displayP3, red: 0.95, green: 0.94, blue: 1)))
            hill([(0, 52), (40, 36), (80, 66), (120, 48)], Color(.displayP3, red: 0.14, green: 0.26, blue: 0.38))
            hill([(0, 68), (40, 54), (80, 76), (120, 62)], Color(.displayP3, red: 0.07, green: 0.13, blue: 0.22))
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct StoryFile: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.fill")
                .font(.system(size: 17))
                .foregroundStyle(Color(.systemBlue))
                .unmirrored()
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(Color.storyLine).frame(width: 46, height: 4)
                Capsule().fill(Color.storyLine).frame(width: 28, height: 4)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 34)
        .background { PaintedGlass(shape: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
    }
}

struct StoryMessage: View {
    var body: some View {
        Text(verbatim: "👋😊")
            .font(.system(size: 16))
            .unmirrored()
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(Color(.systemGreen).opacity(0.28), in: Capsule())
            .background(Color.storyCurtain, in: Capsule())
    }
}

/// Looks like a QR code; it doesn't hold anything.
struct StoryCode: View {
    var body: some View {
        Canvas { context, size in
            let count = 21
            let cell = size.width / CGFloat(count)
            func fill(_ x: Int, _ y: Int, _ side: Int, _ color: Color) {
                context.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell,
                                         width: CGFloat(side) * cell + 0.3, height: CGFloat(side) * cell + 0.3)),
                             with: .color(color))
            }
            var seed: UInt32 = 7
            for y in 0..<count {
                for x in 0..<count {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    let isCorner = (x < 8 && y < 8) || (x > 12 && y < 8) || (x < 8 && y > 12)
                    if !isCorner, seed >> 16 & 1 == 1 { fill(x, y, 1, .black) }
                }
            }
            for (x, y) in [(0, 0), (14, 0), (0, 14)] {
                fill(x, y, 7, .black)
                fill(x + 1, y + 1, 5, .white)
                fill(x + 2, y + 2, 3, .black)
            }
        }
        // Always black on white, like a real code.
        .padding(7)
        .background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Devices

/// A small picture of a device, drawn rather than an SF Symbol so an Android
/// phone and a PC look as familiar as an iPhone and a Mac.
struct StoryDevicePicture: View {
    let device: StoryDevice
    /// Size of the bubble it sits in.
    let diameter: CGFloat

    var body: some View {
        switch device {
        case .me: EmojiGlyph(emoji: "🦊", size: diameter * 0.5).unmirrored()
        case .iPhone: phone(corner: 0.24, body: .storyBezel, screen: .blue, island: true)
        case .android: phone(corner: 0.12, body: .gray, screen: .orange, island: false)
        case .mac: laptop
        case .pc: monitor
        }
    }

    private func phone(corner: CGFloat, body: Color, screen: Color, island: Bool) -> some View {
        let height = diameter * 0.56, width = height * 0.54
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: width * corner, style: .continuous).fill(body)
            RoundedRectangle(cornerRadius: width * corner * 0.75, style: .continuous)
                .fill(LinearGradient(colors: [screen, screen.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                .background(.white, in: RoundedRectangle(cornerRadius: width * corner * 0.75, style: .continuous))
                .padding(width * 0.08)
            Capsule().fill(.black)
                .frame(width: width * (island ? 0.32 : 0.12), height: width * 0.12)
                .padding(.top, width * 0.17)
        }
        .frame(width: width, height: height)
    }

    private var laptop: some View {
        VStack(spacing: 0) {
            screen(.teal, corner: 0.03).frame(width: diameter * 0.5, height: diameter * 0.33)
            UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                .fill(LinearGradient(colors: [Color(.systemGray3), Color(.systemGray)], startPoint: .top, endPoint: .bottom))
                .frame(width: diameter * 0.64, height: diameter * 0.055)
        }
    }

    private var monitor: some View {
        VStack(spacing: 0) {
            screen(.indigo, corner: 0.025).frame(width: diameter * 0.56, height: diameter * 0.36)
            Rectangle().fill(Color(.systemGray)).frame(width: diameter * 0.09, height: diameter * 0.07)
            Capsule().fill(Color(.systemGray)).frame(width: diameter * 0.26, height: diameter * 0.04)
        }
    }

    private func screen(_ color: Color, corner: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: diameter * corner, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [color, color.opacity(0.55)], startPoint: .top, endPoint: .bottom))
            .background(.white, in: shape)
            .padding(diameter * 0.022)
            .background(Color.storyBezel, in: shape)
    }
}
