# Development

How to build and test FileTransfer, and make its App Store pictures.

## Run it

You need Xcode 27; the app runs on iOS 26 or later. Open `FileTransfer.xcodeproj` and run the `FileTransfer` scheme.

## How the code is organized

- The code is split into Swift packages: reusable Core modules, the domain, services and one module per feature. [The module map](modules.md) shows how they fit together.
- Architecture rules (MVVM with ports and adapters, layer boundaries, colors, concurrency) are in [AGENTS.md](../AGENTS.md). Read them before changing code.
- Translations are generated from `scripts/l10n/` with `build_catalogs.py`; don't edit the string catalogs by hand.

## Unit tests

CI runs the unit tests on every pull request and push to `main`, with Xcode 27.3, and must pass before merging. Changes to nothing but Markdown files, `docs/` and `LICENSE` skip them. `scripts/test.sh` runs the same tests locally when that's quicker.

## Snapshot tests

`scripts/snapshots.sh` compares every screen state with reference images, on two dedicated iOS 27.3 simulators the script creates:

- "FileTransfer Snapshots" (iPhone 17 Pro): every scenario but `quickResend` and `historyOff` in light mode, and the busiest in dark mode (`FileTransferTests/Snapshots/__Snapshots__`).
- "FileTransfer Snapshots Duo" (iPhone Duo): every scenario closed, half open and open (`FileTransferUITests/__Snapshots__`). These are UI tests, as only UI tests can move the hinge, so they take a few minutes.

Anywhere else they're skipped. After an intended UI change, `scripts/snapshots.sh --record` re-records them (`--record-changed` only those that differ); check the new images in the diff.

## Scenario mode

In Debug builds, launch with `-FTScenario <name>` and the app runs on scripted devices instead of the network: fixed names, connections, history and incoming events, and no ads except a made-up one in `advertisement`. The snapshot tests use the same scenarios (see `FileTransfer/App/Scenarios/AppScenario.swift`):

- Onboarding story: `storyFind`, `storyConnect`, `storySend`, `storyBrowser`, `storyPermissions`, `onboarding`
- Devices: `searching`, `nearby`, `connecting`, `connected`, `invitation`, `disconnecting`, `knownDevices`
- Receiving: `receivedText`, `receivedLink`, `receivedPhotos`, `receivedFolder`, `folder`, `viewer`
- Sending: `sending`, `sendingPaused`, `sendingSeveral`, `quickResend`, `sharedItems`, `sharedItemsWaiting`
- Browser access: `browserAccess`, `browserVisitor`, `browserManage`
- Other: `historyOff`, `permissions`, `feedback`, `feedbackFull`, `feedbackWaiting`, `feedbackSent`, `advertisement`

## App Store

- **Screenshots**: `scripts/appstore-screenshots.sh` takes them with fastlane snapshot in every app language on iPhone 17 Pro Max and iPad Pro 13-inch (or `scripts/appstore-screenshots.sh en-US ja` for some languages). Each one is a UI test in `FileTransferUITests/AppStoreScreenshots.swift` that launches a scenario. They land in `fastlane/screenshots/` and aren't committed. A full run takes about an hour.
- **Listing**: the texts are in `fastlane/metadata/`, one folder per language. `scripts/store-pictures.sh` makes the captioned pictures for iPhone, iPad and Mac (captions in `scripts/store-pictures/captions.json`; the app tells the script when a scenario's screen is ready). They land in `fastlane/store/` and aren't committed. `fastlane ios listing` puts the texts into App Store Connect and `scripts/store-pictures/upload.rb 1.0` the pictures. Both need `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_FILE`, and neither submits for review.

## More details

- [Finding and connecting devices](connection-migration.md): how the connection works and why
- [Protocol versions](protocol-versions.md): how different versions of the app stay compatible
- [Ads](ads.md) and [usage statistics](usage-statistics.md): setup, and what is counted
- Tests on real devices: [two iPhones and a Mac](testing/two-iphones-and-a-mac.md), [cancel, retry and background](testing/cancel-retry-background.md), [interrupted transfers](testing/resumable-transfers.md)
- [Open items](../TODO.md) and [planned features](../ROADMAP.md)
