# TODO

Open items from the December 2026 to-do pass. Done items shipped as PRs #1–#10.

## Security follow-ups

Uploads need a per-session token and peer file names are sanitized (see the security PR). Left as is, on purpose:

- **Multipeer identity**: sessions use `securityIdentity: nil` and accept any certificate. Traffic is encrypted, but a peer's name and emoji aren't proven. The user's accept tap is the trust decision. Real identity would need per-device certificates and pairing (e.g. a short code).
- **Data at rest**: received files and attachments use iOS's default protection (`completeUntilFirstUserAuthentication`). Stricter `.complete` would break receiving while the phone is locked.

## Localization follow-ups

- Generated device names (`NameGenerator`, e.g. "Cunning Giraffe") stay English. Adjective–noun agreement differs per language, so translating them needs per-language word lists.
- Arabic (RTL) isn't included. Adding it needs a right-to-left layout pass of the curtain and history cells.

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

- `autoConnectOn_discoveringKnownPeer_autoReconnects` now waits up to 15 s. If it still flakes, inject a clock into `SearchViewModel` instead of real sleeps.
