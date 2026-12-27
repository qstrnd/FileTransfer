#if DEBUG
import CoreUtilities
import Domain
import Foundation
import HowItWorksFeature
import TransferFeature

/// A fixed, scripted state of the app: who this device is, which devices are
/// nearby and connected, what the history holds, and what happens after
/// launch. Used by snapshot tests and App Store screenshots. Debug builds only,
/// so a released app can never start in this mode.
///
/// Select one at launch with `-FTScenario <id>` (UI tests, fastlane snapshot),
/// or build its world in a unit test with `ScenarioWorld(scenario:)`.
/// Device names follow the app's language, so screenshots are localized.
nonisolated struct AppScenario: Sendable {
    enum ID: String, CaseIterable, Sendable {
        /// First launch: the four chapters of the "How It Works" story, then
        /// the permissions: one granted, one still to be asked.
        case storyFind, storyConnect, storySend, storyBrowser, storyPermissions
        /// "Permissions" in the ⋯ menu, where the ad network needs consent.
        case permissions
        /// "Send Feedback" in the ⋯ menu.
        case feedback
        /// The same with a text and screenshots, after the service refused it.
        case feedbackFull
        /// The same less than a day after feedback was sent.
        case feedbackWaiting
        /// Feedback was just sent.
        case feedbackSent
        /// First launch after the story: picking an emoji and a name.
        case onboarding
        /// No devices nearby yet.
        case searching
        /// Four devices nearby, none connected, some history.
        case nearby
        /// Two of four devices connected, a fuller history.
        case connected
        /// A connected device just sent a text.
        case receivedText
        /// A connected device just sent a link.
        case receivedLink
        /// A connected device just sent photos.
        case receivedPhotos
        /// A nearby device asks to connect.
        case invitation
        /// "Known Devices" in the ⋯ menu.
        case knownDevices
        /// Waiting for a nearby device to answer a connection request.
        case connecting
        /// Photos on their way to two devices.
        case sending
        /// Photos on their way to devices that are gone for the moment.
        case sendingPaused
        /// Asked to disconnect while photos are on their way.
        case disconnecting
        /// A film, photos and a file on their way at once, one of them failed.
        case sendingSeveral
        /// "Send to <last device>" just connected and asks what to send.
        case quickResend
        /// History was just turned off: delete the past transfers too?
        case historyOff
        /// Photos shared from another app wait to be sent, two devices connected.
        case sharedItems
        /// Photos a shortcut sends to a device that hasn't answered yet.
        case sharedItemsWaiting
        /// The Browser access sheet with its QR code, nobody on the page yet.
        case browserAccess
        /// Someone joined through a browser, next to a connected device.
        case browserVisitor
        /// The Browser access sheet while two people are on the page.
        case browserManage
        /// The `connected` state with an ad. The only scenario with one, so
        /// App Store screenshots stay free of ads.
        case advertisement
        /// A transfer from the history, open on its second item.
        case viewer
        /// A folder just arrived.
        case receivedFolder
        /// A folder from the history, open.
        case folder
    }

    /// Something the scripted devices do once the screen is up.
    enum Event: Sendable {
        case message(from: Int, text: String)
        case photos(from: Int, count: Int)
        case folder(name: String, from: Int)
        case invitation(from: Int)
        /// The user taps a connected device.
        case askToDisconnect(from: Int)
        /// This device opens "Known Devices".
        case openKnownDevices
        /// This device taps a device that doesn't answer.
        case request(to: Int)
        /// This device sends photos to every connected device. The send
        /// stops part way, so the progress UI stays on screen.
        case sendPhotos(count: Int)
        case sendFile(name: String, to: Int)
        /// This device picks Off under Keep History in the ⋯ menu.
        case turnHistoryOff
        /// This device taps "Send to <last device>" in the ⋯ menu.
        case quickResend
        /// The share extension leaves photos from another app.
        case sharePhotos(count: Int)
        /// A shortcut leaves photos for a device that doesn't answer.
        case sendPhotosByShortcut(count: Int, to: Int)
        /// Someone opens the web page.
        case browserVisitor(emoji: String, browser: BrowserDescription)
        /// This device opens the Browser access sheet.
        case browserAccess
        /// This device opens the newest transfer in its history.
        case openLatestTransfer
    }

    struct HistorySeed: Sendable {
        enum Kind: Sendable {
            case text(String)
            case photos(Int)
            case file(String)
            /// Photos with a document as the third item.
            case mixed(photos: Int, file: String)
            case folder(String)
        }
        let peer: Int
        let direction: TransferDirection
        let kind: Kind
        let minutesAgo: Int
    }

    let id: ID
    /// The page of the first-launch story on screen; nil once it was seen.
    let story: HowItWorksPage?
    /// This device's emoji and name; nil shows onboarding.
    let me: (emoji: String, name: String)?
    /// What onboarding offers before a profile is saved: the device's own
    /// emoji and name, the same on every machine.
    let device: (emoji: String, name: String)
    let peers: [Peer]
    /// Indices into `peers` that are connected after launch.
    let connected: [Int]
    /// Index into `peers` of the device something was last sent to, if any.
    let lastRecipient: Int?
    /// Indices into `peers` that are trusted, which doesn't show while that's
    /// switched off; the last was here days ago.
    let trusted: [Int]
    let history: [HistorySeed]
    let events: [Event]
    /// How far a scripted send gets before it stalls, 0…1.
    let sendFraction: Double

    /// The scenario named by the `-FTScenario` launch argument, if any.
    static func fromLaunchArguments(_ defaults: UserDefaults = .standard) -> AppScenario? {
        guard let raw = defaults.string(forKey: "FTScenario") else { return nil }
        // A typo must not quietly start the live app (network, StoreKit,
        // the user's data) in a test or screenshot run.
        guard let id = ID(rawValue: raw) else {
            let known = ID.allCases.map(\.rawValue).joined(separator: ", ")
            fatalError("Unknown scenario '\(raw)'. Known: \(known)")
        }
        return AppScenario(id: id)
    }

    init(id: ID, language: String = Bundle.main.preferredLocalizations.first ?? "en") {
        self.id = id
        let text = SampleText(language: language)
        let provesKeys = id == .knownDevices
        let peers = Self.peerEmojis.enumerated().map { index, emoji in
            Peer(displayName: "\(emoji) \(Self.name(for: emoji, language: language))",
                 deviceID: Self.deviceID(index),
                 keyFingerprint: provesKeys ? "key \(index)" : nil)
        }
        let me = (emoji: Self.myEmoji, name: Self.name(for: Self.myEmoji, language: language))
        device = (emoji: "📱", name: "iPhone")
        let shortHistory: [HistorySeed] = [
            HistorySeed(peer: 0, direction: .received, kind: .text(text.dinner), minutesAgo: 12),
            HistorySeed(peer: 1, direction: .sent, kind: .photos(3), minutesAgo: 95),
            HistorySeed(peer: 2, direction: .received, kind: .file(text.itineraryFile), minutesAgo: 60 * 24),
        ]
        let longHistory: [HistorySeed] = [
            HistorySeed(peer: 1, direction: .sent, kind: .photos(4), minutesAgo: 3),
            HistorySeed(peer: 0, direction: .received, kind: .text(text.dinner), minutesAgo: 12),
            HistorySeed(peer: 0, direction: .sent, kind: .file(text.slidesFile), minutesAgo: 40),
            HistorySeed(peer: 2, direction: .received, kind: .photos(2), minutesAgo: 90),
            HistorySeed(peer: 2, direction: .received, kind: .file(text.itineraryFile), minutesAgo: 60 * 24),
        ]

        switch id {
        case .storyFind, .storyConnect, .storySend, .storyBrowser, .storyPermissions, .permissions, .onboarding:
            self.me = nil
            self.peers = []
            connected = []; history = []; events = []
        case .searching:
            self.me = me
            self.peers = []
            connected = []; history = []; events = []
        case .nearby, .feedback, .feedbackFull, .feedbackWaiting, .feedbackSent:
            self.me = me
            self.peers = peers
            connected = []; history = shortHistory; events = []
        case .connected, .advertisement:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory; events = []
        case .viewer:
            self.me = me
            self.peers = peers
            connected = [0, 1]
            history = [HistorySeed(peer: 1, direction: .received, kind: .mixed(photos: 7, file: text.itineraryFile), minutesAgo: 1)] + longHistory
            events = [.openLatestTransfer]
        case .folder:
            self.me = me
            self.peers = peers
            connected = [0, 1]
            history = [HistorySeed(peer: 1, direction: .received, kind: .folder(text.folder), minutesAgo: 1)] + longHistory
            events = [.openLatestTransfer]
        case .receivedFolder:
            self.me = me
            self.peers = peers
            connected = [1]; history = shortHistory
            events = [.folder(name: text.folder, from: 1)]
        case .receivedText:
            self.me = me
            self.peers = peers
            connected = [0]; history = shortHistory
            events = [.message(from: 0, text: text.greeting)]
        case .receivedLink:
            self.me = me
            self.peers = peers
            connected = [0]; history = shortHistory
            events = [.message(from: 0, text: SampleText.link)]
        case .receivedPhotos:
            self.me = me
            self.peers = peers
            connected = [1]; history = shortHistory
            events = [.photos(from: 1, count: 4)]
        case .invitation:
            self.me = me
            self.peers = peers
            connected = []; history = shortHistory
            events = [.invitation(from: 2)]
        case .knownDevices:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory
            events = [.openKnownDevices]
        case .connecting:
            self.me = me
            self.peers = peers
            connected = [0]; history = shortHistory
            events = [.request(to: 1)]
        case .sending, .sendingPaused:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory
            events = [.sendPhotos(count: 5)]
        case .disconnecting:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory
            events = [.sendPhotos(count: 5), .askToDisconnect(from: 0)]
        case .sendingSeveral:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory
            events = [.sendFile(name: text.itineraryFile, to: 0), .sendPhotos(count: 5), .sendFile(name: text.slidesFile, to: 1)]
        case .quickResend:
            self.me = me
            self.peers = peers
            connected = []
            history = [HistorySeed(peer: 0, direction: .received, kind: .text(SampleText.link), minutesAgo: 5)] + shortHistory
            events = [.quickResend]
        case .historyOff:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory
            events = [.turnHistoryOff]
        case .sharedItems:
            self.me = me
            self.peers = peers
            connected = [0, 1]; history = longHistory
            events = [.sharePhotos(count: 3)]
        case .sharedItemsWaiting:
            self.me = me
            self.peers = peers
            connected = [0]; history = longHistory
            events = [.sendPhotosByShortcut(count: 3, to: 1)]
        case .browserAccess:
            self.me = me
            self.peers = peers
            connected = []; history = shortHistory
            events = [.browserAccess]
        case .browserVisitor:
            self.me = me
            self.peers = Array(peers.prefix(2))
            // Only the two devices that are here.
            connected = [0]; history = shortHistory.filter { $0.peer < 2 }
            events = [.browserVisitor(emoji: "🦁", browser: Self.windowsChrome)]
        case .browserManage:
            self.me = me
            self.peers = peers
            connected = []; history = shortHistory
            events = [
                .browserVisitor(emoji: "🦁", browser: Self.windowsChrome),
                .browserVisitor(emoji: "🐙", browser: BrowserDescription(browser: "Chrome", system: "Android")),
                .browserAccess,
            ]
        }
        story = switch id {
        case .storyFind: .story(.find)
        case .storyConnect: .story(.connect)
        case .storySend: .story(.send)
        case .storyBrowser: .story(.browser)
        case .storyPermissions, .permissions: .permissions
        default: nil
        }
        lastRecipient = id == .quickResend ? 1 : nil
        trusted = provesKeys ? [0, 2] : []
        sendFraction = 0.62
    }

    // MARK: - Fixed cast

    private static let windowsChrome = BrowserDescription(browser: "Chrome", system: "Windows")

    static let myEmoji = "🐟"
    /// A fox, a dolphin, an owl and a rainbow: varied shapes and colors.
    static let peerEmojis = ["🦊", "🐬", "🦉", "🌈"]

    /// The first generated name for `emoji` in `language`, so the cast is the
    /// same on every run.
    private static func name(for emoji: String, language: String) -> String {
        NameGenerator.names(for: emoji, language: language).first ?? emoji
    }

    /// Stable per-peer device IDs, so connection history matches across runs.
    private static func deviceID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "5CE2A210-0000-4000-8000-%012d", index + 1))!
    }
}

/// Message texts and file names, in the app's languages. Kept here rather
/// than in the string catalog: they're sample content for screenshots, not UI.
nonisolated struct SampleText: Sendable {
    /// The same in every language.
    static let link = "https://www.example.com/trips/lisbon?day=2"

    let greeting: String
    let dinner: String
    let itineraryFile: String
    let slidesFile: String
    let folder: String

    init(language: String) {
        let table: [String: (String, String, String, String)] = [
            "en": ("Here's the Wi-Fi password: blue-otter-42", "Dinner at 8? I'll bring dessert 🍰", "Trip itinerary.pdf", "Quarterly review.key"),
            "de": ("Hier ist das WLAN-Passwort: blauer-otter-42", "Abendessen um 8? Ich bringe den Nachtisch mit 🍰", "Reiseplan.pdf", "Quartalsbericht.key"),
            "es": ("Aquí tienes la contraseña del wifi: nutria-azul-42", "¿Cenamos a las 8? Yo llevo el postre 🍰", "Itinerario del viaje.pdf", "Revisión trimestral.key"),
            "fr": ("Voici le mot de passe du Wi-Fi : loutre-bleue-42", "Dîner à 20 h ? J’apporte le dessert 🍰", "Itinéraire du voyage.pdf", "Bilan trimestriel.key"),
            "it": ("Ecco la password del Wi-Fi: lontra-blu-42", "Cena alle 8? Porto io il dolce 🍰", "Itinerario del viaggio.pdf", "Revisione trimestrale.key"),
            "pt-BR": ("Aqui está a senha do Wi-Fi: lontra-azul-42", "Jantar às 8? Eu levo a sobremesa 🍰", "Roteiro da viagem.pdf", "Revisão trimestral.key"),
            "ru": ("Вот пароль от Wi-Fi: синяя-выдра-42", "Ужин в 8? Я принесу десерт 🍰", "Маршрут поездки.pdf", "Квартальный обзор.key"),
            "ja": ("Wi-Fiのパスワードはこちら：blue-otter-42", "8時に夕食はどう？デザートを持っていくね 🍰", "旅程表.pdf", "四半期レビュー.key"),
            "ko": ("Wi-Fi 비밀번호예요: blue-otter-42", "8시에 저녁 어때? 디저트는 내가 가져갈게 🍰", "여행 일정.pdf", "분기 리뷰.key"),
            "zh-Hans": ("Wi-Fi 密码是：blue-otter-42", "8 点吃晚饭？我带甜点 🍰", "旅行行程.pdf", "季度回顾.key"),
            "ar": ("هذه كلمة مرور الواي فاي: blue-otter-42", "العشاء في الثامنة؟ سأحضر الحلوى 🍰", "خط سير الرحلة.pdf", "المراجعة الفصلية.key"),
        ]
        let row = table[language] ?? table["en"]!
        (greeting, dinner, itineraryFile, slidesFile) = row
        folder = [
            "de": "Lissabon", "es": "Lisboa", "fr": "Lisbonne", "it": "Lisbona", "pt-BR": "Lisboa", "ru": "Лиссабон",
            "ja": "リスボン", "ko": "리스본", "zh-Hans": "里斯本", "ar": "لشبونة",
        ][language] ?? "Lisbon"
    }
}
#endif
