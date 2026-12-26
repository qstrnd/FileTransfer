# TODO

Open items from the December 2026 to-do pass. Done items shipped as PRs #1–#10.

## Security follow-ups

Uploads need a per-session token and peer file names are sanitized (see the security PR). Left as is, on purpose:

- **Trusted devices** (roadmap item 5): checked with real connections on one machine only. On two real devices, trust one from its bubble, compare the code, and check that both show the checkmark. Then set Auto-connect to Trusted Devices and check that a device that isn't trusted has to ask. An older version of the app should make the other one say it needs the newest version.
- **Widget and controls** (roadmap item 11): on a real iPhone, add the widget in both sizes and on the Lock Screen, and the three controls to Control Center. Copy something in another app, press Send Clipboard and allow the paste. Then hold the widget, choose Edit Widget and a device, and send to it. After Forget in Known Devices, the widget should ask in the app again.
- **Shortcuts and Siri** (roadmap item 7): on a real iPhone, say "Send my clipboard to <device> with FileTransfer" in English and one other language, put "Send Latest Photo" on the Action button, and send files from a shortcut. The privacy page has to say that the app looks at the newest photo when asked to send it.
- **Data at rest**: received files and attachments use iOS's default protection (`completeUntilFirstUserAuthentication`). Stricter `.complete` would break receiving while the phone is locked.

## New connection (Network framework): check on real devices

Simulators share the Mac's network, so none of this can be checked there. The list is in [docs/connection-migration.md](docs/connection-migration.md#real-device-checks). Both devices need a build with the new connection; older builds don't see it.

## Localization follow-ups

- Arabic translations were written without a native-speaker review. Have one check `scripts/l10n/translations_ar.py` and the Arabic names in `NameGenerator+Localized.swift`. The other languages' generated names need the same check.
- The contact history cell's strip isn't mirrored for right-to-left. Contact sharing is suspended, so it was left as is; mirror it like `HistoryMosaicView` if contacts come back.

## Needs real devices

- **Cancel, Retry and background transfers** (roadmap items 2 and 3): shipped with unit tests only, never run on two devices. Follow [docs/testing/cancel-retry-background.md](docs/testing/cancel-retry-background.md), on real iPhones for the background tests.
- **Share extension** (roadmap item 4): checked in the simulator up to the card in the app, never sent to another device. On a real iPhone, share from Photos (photos and a video), Files (a PDF), Safari (a link) and Notes (selected text, which should arrive as a text message, not an .rtf file), select a device and tap Send; confirm the receiver gets the original names and that the App Group folder is empty afterwards. Also check that the extension opens the app (it does so through the responder chain, which isn't public API; if it stops working, the items wait and the app offers them the next time it comes to the front). On Mac, check that FileTransfer appears in the Share menu and that sharing opens the app.
- **Links** (roadmap item 6): never run between two devices, not even simulators. On real devices, send a link from Safari's copied address (Pasteboard) and from Text, and check Open in Browser opens Safari on the receiver (and the default browser on Mac). Check that an older app build shows the link as plain text.
- **Browser access** (roadmap item 8): checked only with a desktop browser against the simulator. On a real iPhone, scan the QR code with an Android phone and with another iPhone, and type the address on a Windows PC. Send photos, a large video and a PDF both ways, and use Download all. Lock the iPhone and come back: the page should say it's away, then reconnect. Try it over Personal Hotspot, and on a guest Wi-Fi that isolates devices (the page can't open there; the help screen should explain it). On iPhone, the first use may show the Local Network prompt.
- **Three-peer disconnect** (#1): connect to 2 peers, connect a third, then disconnect one of the first two. The others should stay connected. Passed on four simulators (2026-12-16): after the disconnect both remaining peers stayed connected on both ends and received a text. Simulators share the Mac's network, so confirm once on real devices.
- **Connect speed**: per-peer sessions (#1) should be faster than the old mesh. Measure it.
- **Mac ↔ iOS transfer**: file transfer from the Mac failed and the connection broke repeatedly. #1 added explicit certificate acceptance, which may fix it. Re-test both directions.

## Needs a signed build

- **App Group for the share extension**: register `group.com.qstrnd.FileTransfer` in the Apple Developer portal and add it to the App IDs `com.qstrnd.FileTransfer` and `com.qstrnd.FileTransfer.ShareExtension` (Xcode's automatic signing may do this when you build to a device). Without it the extension shows "Couldn’t prepare these items". For the Mac App Store build, check the Mac profiles accept the same group identifier.

## Ads / purchase (#10)

- ~~Create the `com.qstrnd.FileTransfer.removeAds` non-consumable in App Store Connect.~~ Done 2026-12-17: $1.99, Family Sharing on, 11 languages, all countries, review screenshot uploaded. It's Ready to Submit; add it to version 1.0's In-App Purchases section when that version goes to review.
- For local testing, select `FileTransfer.storekit` (repo root) under Edit Scheme → Run → Options → StoreKit Configuration.
- **Before the App Store release**: set up AdMob and swap in the real IDs, following [docs/ads.md](docs/ads.md). Until then every build shows Google's test ads, which earn nothing.
