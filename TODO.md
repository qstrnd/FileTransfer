# TODO

Open items from the December 2026 to-do pass. Done items shipped as PRs #1–#10.

## Not started

- **Localization**: add a String Catalog (`Localizable.xcstrings`) and decide which languages to support.
  - SwiftUI `Text`/`Button` literals are already localizable keys.
  - UIKit strings need `String(localized:)`. These include the curtain buttons, history cells and the "Drag up for full history" hint.
  - `xcodebuild -exportLocalizations` gives the full list of extracted strings.
  - Adding languages also updates `knownRegions` in the project (do this through Xcode).
- **Security review**: the transfer path (MPC + HTTP), the certificate handling in `MultipeerNearbyService` (it currently accepts any certificate), and data at rest (`Application Support/TransferAttachments`, logs).

## Needs real devices

- **Three-peer disconnect** (#1): connect to 2 peers, connect a third, then disconnect one of the first two. The others should stay connected.
- **Connect speed**: per-peer sessions (#1) should be faster than the old mesh. Measure it.
- **Mac ↔ iOS transfer**: file transfer from the Mac failed and the connection broke repeatedly. #1 added explicit certificate acceptance, which may fix it. Re-test both directions.

## Needs a visual check

- **iPad and Mac landscape** (#9): hero on the left, curtain pinned open on the right. Only iPhone landscape was checked.
- **Mac emoji picker** (#5): the character palette opens when you tap the emoji.

## Ads / purchase (#10)

- Create the `com.qstrnd.FileTransfer.removeAds` non-consumable in App Store Connect.
- For local testing, select `FileTransfer.storekit` (repo root) under Edit Scheme → Run → Options → StoreKit Configuration.
- The banner is a placeholder. Replace `AdBannerView.placeholder` with an ad SDK view if you add one. With an ad network you also need ATT and a privacy manifest.
- Optionally show the banner in landscape too (it's portrait-only right now).

## Follow-ups from dead-code removal (#7)

- `PinnedWindow.windowLevel`, `MediaItem.isVideo` and `FilePreviewStrip.gate` are set but never read. They were kept for now because removing them changes initializers.

## CI

- `SearchViewModelTests/autoConnectOn_discoveringKnownPeer_autoReconnects` is timing-sensitive on CI runners. It failed twice and passed on re-run. Consider a longer `waitUntil` timeout or an injectable clock.
