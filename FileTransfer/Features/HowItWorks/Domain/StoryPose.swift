import Foundation

/// Where everything in the story stands at one moment. Coordinates are points
/// in a 390 × 440 scene, or in the 172 × 366 screen of the phone a value
/// belongs to, always left to right; the view mirrors the scene as a whole.
nonisolated struct StoryPose: Equatable, Sendable {
    struct Layer: Equatable, Sendable {
        var x = 0.0
        var y = 0.0
        var scale = 1.0
        var opacity = 1.0
        /// Degrees.
        var rotation = 0.0
    }

    struct Bubble: Equatable, Sendable {
        var layer = Layer()
        /// 0…1: a request waits for an answer.
        var asking = 0.0
        /// 0…1: connected.
        var connected = 0.0
    }

    struct Phone: Equatable, Sendable {
        var layer = Layer()
        var rings: [Layer] = []
        var bubbles: [StoryDevice: Bubble] = [:]
        /// Distance of the curtain from the top of the screen.
        var curtainTop = 262.0
        /// 0…1: the share buttons are lit.
        var canShare = 0.0
        /// 0…1 per share button: how far it's pressed.
        var pressed = [0.0, 0.0, 0.0, 0.0]
    }

    var cameraScale = 1.0
    var cameraX = 288.0
    /// The device the story is told from.
    var mine = Phone()
    var other = Phone()
    var waves: [Layer] = []

    // The connection request on the other phone.
    var request = Layer()
    var acceptPressed = 0.0

    // What arrived on the other phone.
    var receivedPhoto = Layer()
    var receivedFile = Layer()
    var receivedText = Layer()
    /// On their way, in scene coordinates.
    var flying: [StoryItem: Layer] = [:]

    // The browser chapter.
    var android = Layer()
    var labels = 0.0
    var codeSheet = Layer()
    var codeButtonScale = 1.0
    /// 0…1: someone joined, so the QR button is filled.
    var codeButtonActive = 0.0
    var cameraCode = Layer()
    var viewfinder = Layer()
    /// 0…1: the camera recognized the code.
    var codeFound = 0.0
    var openPage = Layer()
    var page = Layer()
    /// 1 while the page is still empty.
    var pageEmpty = 1.0
    var pagePhoto = Layer()

    /// The finger, in scene coordinates.
    var tap = Layer(opacity: 0)
}

/// The devices around the main one.
nonisolated enum StoryDevice: Hashable, Sendable {
    case me, iPhone, mac, pc, android

    /// Joins from a web browser, without the app.
    var isBrowser: Bool { self == .pc || self == .android }
}

/// What is sent in the story.
nonisolated enum StoryItem: CaseIterable, Hashable, Sendable {
    case photo, file, text
    /// The photo that goes to the browser.
    case browserPhoto
}

// MARK: - Timeline

nonisolated extension StoryPose {
    static let sceneSize = CGSize(width: 390, height: 440)
    static let phoneSize = CGSize(width: 172, height: 366)
    /// Left edges of the two phones, and their top.
    static let mineX = 16.0, otherX = 202.0, phoneY = 30.0
    static let shareButtonY = 42.0
    static let shareButtonX = [26.75, 66.25, 105.75, 145.25]

    /// - Parameters:
    ///   - time: Seconds on the story's timeline (see `StoryStep`).
    ///   - ambient: A running clock for motion that never ends (rings, gentle
    ///     floating); nil holds it still.
    init(at time: Double, ambient: Double? = nil) {
        let t = time
        let browser = StoryStep.browser.start

        // Phones slide in; for the browser chapter one leaves, another comes.
        let mineIn = Ease.spring(t, 0.05, 1.1), otherIn = Ease.spring(t, 0.2, 1.1)
        let otherOut = Ease.inOut(t, browser + 0.1, 0.8)
        let androidIn = Ease.spring(t, browser + 0.7, 1.1)
        let raised = Ease.inOut(t, browser + 2.5, 0.8) * (1 - Ease.inOut(t, browser + 4.5, 0.7))
        let tilt = 3 * (1 - Ease.inOut(t, 1.6, 1))
        let float = ambient.map { sin($0 * 0.9) * 1.6 } ?? 0
        let otherFloat = ambient.map { sin($0 * 0.9 + 1.7) * 1.6 } ?? 0

        mine.layer = Layer(
            x: Self.mineX - (1 - mineIn) * 250, y: Self.phoneY + float,
            opacity: Ease.clamp(mineIn * 2), rotation: -(14 * (1 - mineIn) + tilt)
        )
        other.layer = Layer(
            x: Self.otherX + (1 - otherIn) * 250 + otherOut * 260, y: Self.phoneY + otherFloat,
            opacity: Ease.clamp(otherIn * 2) * (1 - otherOut),
            rotation: 14 * (1 - otherIn) + tilt + otherOut * 12
        )
        android = Layer(
            x: Self.otherX + (1 - androidIn) * 260 - raised * 26, y: Self.phoneY + otherFloat - raised * 8,
            scale: 1 + raised * 0.03, opacity: Ease.clamp(androidIn * 2),
            rotation: (1 - androidIn) * 14 - raised * 5
        )
        labels = Ease.out(t, browser + 1.2)

        // The camera leans towards the phone that must act.
        cameraScale = 1
            + 0.04 * (Ease.inOut(t, 6.2, 0.8) - Ease.inOut(t, 8.6, 0.9))
            + 0.05 * (Ease.inOut(t, browser + 2.6, 0.8) - Ease.inOut(t, browser + 4.7, 0.9))
        cameraX = t > browser ? 195 : Self.otherX + 86

        // Searching.
        let searching = ambient == nil ? 0 : Ease.clamp(Ease.linear(t, 1, 0.3) - Ease.linear(t, 2.8, 0.6))
        waves = (0..<4).map { index in
            let position = max(0, (t - 1) / 1.6 + Double(index / 2) * 0.5).truncatingRemainder(dividingBy: 1)
            return Layer(
                x: (index % 2 == 0 ? Self.mineX : Self.otherX) + 86, y: Self.phoneY + 88,
                scale: 0.8 + 1.9 * position, opacity: searching * (1 - position) * 0.55
            )
        }
        mine.rings = Self.rings(ambient)
        other.rings = Self.rings(ambient.map { $0 + 0.6 })

        // Found, asked, connected.
        let asking = Ease.out(t, 5.6, 0.3) - Ease.out(t, 8.05, 0.3)
        let connected = Ease.out(t, 8.1, 0.4)
        let nearbyOut = Ease.inOut(t, browser + 0.3, 0.5)
        let androidJoined = Ease.out(t, browser + 5.2, 0.3)
        mine.bubbles = [
            .iPhone: Self.bubble(x: 46, shown: Ease.spring(t, 2.5) * (1 - nearbyOut), asking: asking, connected: connected),
            .mac: Self.bubble(x: 126, shown: Ease.spring(t, 2.95) * (1 - nearbyOut)),
            .android: Self.bubble(x: 86 - 40 * Ease.inOut(t, 27, 0.6), shown: Ease.spring(t, browser + 5.2), connected: 1),
            .pc: Self.bubble(x: 126, shown: Ease.spring(t, 27.3), connected: 1),
        ]
        other.bubbles = [
            .me: Self.bubble(x: 46, shown: Ease.spring(t, 2.75), connected: connected),
            .mac: Self.bubble(x: 126, shown: Ease.spring(t, 3.15)),
        ]
        let requestIn = Ease.spring(t, 6.7, 0.6) * (1 - Ease.out(t, 8.05, 0.25))
        request = Layer(scale: 0.86 + 0.14 * requestIn, opacity: Ease.clamp(requestIn * 1.4))
        acceptPressed = Ease.press(t, 7.85)

        // Sending.
        mine.canShare = max(connected * (1 - nearbyOut), androidJoined)
        mine.pressed = [
            0, Ease.press(t, Self.fileSent), Ease.press(t, Self.photoSent) + Ease.press(t, Self.browserPhotoSent),
            Ease.press(t, Self.textSent),
        ]
        other.canShare = connected
        other.curtainTop = 262 - 190 * Ease.spring(t, 10.55, 0.9)

        let photoIn = Ease.spring(t, Self.photoSent + 1.15, 0.6)
        let fileIn = Ease.spring(t, Self.fileSent + 1.15, 0.6)
        let textIn = Ease.spring(t, Self.textSent + 1.15, 0.6)
        // Newest on top: each arrival pushes the earlier ones down.
        receivedPhoto = Self.arrival(photoIn, y: 48 * fileIn + 46 * textIn)
        receivedFile = Self.arrival(fileIn, y: 46 * textIn)
        receivedText = Self.arrival(textIn, y: 0)

        let onOther = CGPoint(x: Self.otherX + 96, y: Self.phoneY + 72 + 110)
        func shareButton(_ index: Int) -> CGPoint {
            CGPoint(x: Self.mineX + Self.shareButtonX[index], y: Self.phoneY + 262 + Self.shareButtonY)
        }
        flying = [
            .photo: Self.flight(t, Self.photoSent, from: shareButton(2), to: onOther),
            .file: Self.flight(t, Self.fileSent, from: shareButton(1), to: onOther),
            .text: Self.flight(t, Self.textSent, from: shareButton(3), to: onOther),
            .browserPhoto: Self.flight(
                t, Self.browserPhotoSent, from: shareButton(2),
                to: CGPoint(x: Self.otherX + 88, y: Self.phoneY + 150)
            ),
        ]

        // The QR code, scanned and opened.
        let sheet = Ease.spring(t, browser + 1.8, 0.9) * (1 - Ease.inOut(t, browser + 4.6, 0.6))
        codeSheet = Layer(y: 372 - 330 * sheet, opacity: sheet < 0.002 ? 0 : 1)
        codeButtonScale = 1 - 0.18 * Ease.press(t, 20) + 0.12 * Ease.press(t, browser + 5.4)
        codeButtonActive = androidJoined
        let seen = Ease.out(t, browser + 2.7, 0.7)
        codeFound = Ease.spring(t, browser + 3.3, 0.5)
        cameraCode = Layer(
            x: (1 - seen) * -34, y: (1 - seen) * 26, scale: 0.5 + 0.5 * seen, opacity: seen, rotation: (1 - seen) * -14
        )
        viewfinder = Layer(scale: 1.18 - 0.22 * codeFound)
        let open = Ease.spring(t, browser + 3.55, 0.5)
        openPage = Layer(
            y: (1 - open) * 10, scale: 0.7 + 0.3 * open - 0.08 * Ease.press(t, 22.75), opacity: Ease.clamp(open * 1.5)
        )
        let pageIn = Ease.out(t, browser + 4.5, 0.6)
        page = Layer(y: (1 - pageIn) * 60, scale: 0.92 + 0.08 * pageIn, opacity: pageIn)
        pageEmpty = 1 - Ease.linear(t, 25.7, 0.3)
        pagePhoto = Self.arrival(Ease.spring(t, 26.15, 0.6), y: 0)

        tap = Self.finger(t, taps: [
            (5.5, CGPoint(x: Self.mineX + 46, y: Self.phoneY + 185)),
            (7.85, CGPoint(x: Self.otherX + 118, y: Self.phoneY + 206)),
            (Self.photoSent, shareButton(2)),
            (Self.fileSent, shareButton(1)),
            (Self.textSent, shareButton(3)),
            (20, CGPoint(x: Self.mineX + 112, y: Self.phoneY + 111)),
            (22.75, CGPoint(x: Self.otherX + 60, y: Self.phoneY + 241)),
            (Self.browserPhotoSent, shareButton(2)),
        ])
    }

    // MARK: Building blocks

    private static let photoSent = 11.3, fileSent = 13.4, textSent = 15.5, browserPhotoSent = 25.0

    private static func bubble(x: Double, shown: Double, asking: Double = 0, connected: Double = 0) -> Bubble {
        Bubble(
            layer: Layer(x: x, y: 185, scale: 0.2 + 0.8 * shown, opacity: Ease.clamp(shown * 1.6)),
            asking: asking, connected: connected
        )
    }

    private static func arrival(_ shown: Double, y: Double) -> Layer {
        Layer(y: y, scale: 0.8 + 0.2 * shown, opacity: Ease.clamp(shown * 1.5))
    }

    /// Three rings growing out of the avatar, one after another.
    private static func rings(_ ambient: Double?) -> [Layer] {
        (0..<3).map { index in
            let position = ambient.map {
                let phase = ($0 - Double(index) * 0.65).truncatingRemainder(dividingBy: 2)
                return (phase < 0 ? phase + 2 : phase) / 2
            } ?? 0.25 + Double(index) * 0.3
            let eased = 1 - pow(1 - position, 3)
            return Layer(scale: 1 + 1.7 * eased, opacity: 1 - eased)
        }
    }

    /// An arc from a share button to the other screen.
    private static func flight(_ t: Double, _ sent: Double, from: CGPoint, to: CGPoint) -> Layer {
        let x = Ease.linear(t, sent + 0.18, 1.05)
        guard x > 0, x < 1 else { return Layer(x: to.x, y: to.y, opacity: 0) }
        let along = Ease.inOut(x)
        return Layer(
            x: from.x + (to.x - from.x) * along,
            y: from.y + (to.y - from.y) * along - sin(.pi * x) * 64,
            scale: 0.35 + 0.8 * sin(.pi * min(1, x * 0.86 + 0.08)),
            opacity: Ease.clamp(x * 7) * Ease.clamp((1 - x) * 8),
            rotation: sin(.pi * x) * 9
        )
    }

    /// Comes in from below just before each tap, presses, and fades.
    private static func finger(_ t: Double, taps: [(time: Double, point: CGPoint)]) -> Layer {
        guard let tap = taps.first(where: { t > $0.time - 0.75 && t < $0.time + 0.5 }) else { return Layer(opacity: 0) }
        let near = Ease.inOut(t, tap.time - 0.75, 0.6)
        return Layer(
            x: tap.point.x + (1 - near) * 26, y: tap.point.y + (1 - near) * 44,
            scale: 1.15 - 0.38 * Ease.press(t, tap.time + 0.02),
            opacity: min(Ease.linear(t, tap.time - 0.75, 0.25), 1 - Ease.linear(t, tap.time + 0.15, 0.3))
        )
    }
}

/// Timing curves. Each takes the time, when the movement starts and how long
/// it lasts, and returns how far along it is.
private nonisolated enum Ease {
    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }

    static func linear(_ t: Double, _ start: Double, _ duration: Double) -> Double {
        clamp((t - start) / duration)
    }

    static func out(_ t: Double, _ start: Double, _ duration: Double = 0.5) -> Double {
        1 - pow(1 - linear(t, start, duration), 3)
    }

    static func inOut(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    static func inOut(_ t: Double, _ start: Double, _ duration: Double) -> Double {
        inOut(linear(t, start, duration))
    }

    /// Overshoots a little before settling at 1.
    static func spring(_ t: Double, _ start: Double, _ duration: Double = 0.7) -> Double {
        let x = linear(t, start, duration)
        if x <= 0 || x >= 1 { return x }
        return 1 - exp(-6.5 * x) * cos(8.5 * x)
    }

    /// Down and up again around a tap.
    static func press(_ t: Double, _ tap: Double) -> Double {
        sin(.pi * linear(t, tap - 0.12, 0.34))
    }
}
