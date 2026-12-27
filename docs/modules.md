# Modules

The app is split into Swift packages in `Packages/`. What a module may use is exactly the dependency list in its `Package.swift`, so a dependency in the wrong direction doesn't compile.

## Map

An arrow means "imports". Everything points down; nothing in Core knows the app.

```mermaid
graph TD
  App["<b>App</b><br/>puts everything together, scenarios, AdMob, TelemetryDeck"]
  Widget["TransferWidget<br/>(extension)"]
  Share["ShareExtension<br/>(extension)"]

  subgraph Features
    TransferFeature
    OnboardingFeature
    HowItWorksFeature
    AdsFeature
    FeedbackFeature
  end

  subgraph Services
    DataExchange
    Storage
  end

  subgraph Shared["Shared with the extensions"]
    LiveActivity
    ShareHandoff
  end

  Domain

  subgraph Core["Core: reusable in any app"]
    CoreRating
    CoreUI
    CoreSystem
    CoreNetworking
    CoreSystemInterfaces
    CoreUtilities
  end

  App --> Features
  App --> Services
  App --> Core
  Widget --> LiveActivity
  Widget --> ShareHandoff
  Share --> ShareHandoff

  TransferFeature --> AdsFeature
  TransferFeature --> ShareHandoff
  TransferFeature --> CoreRating
  Features --> Domain
  Features --> CoreUI

  OnboardingFeature --> CoreSystem
  DataExchange --> Domain
  DataExchange --> LiveActivity
  DataExchange --> CoreNetworking
  DataExchange --> CoreSystem
  Storage --> Domain

  Domain --> CoreUtilities
  Domain --> CoreSystemInterfaces
  CoreNetworking --> CoreUtilities
  CoreSystem --> CoreSystemInterfaces
  CoreSystem --> CoreUtilities
```

## Every dependency

| Module | Package | What it holds | Imports |
|---|---|---|---|
| CoreUtilities | CoreUtilities | Byte ranges, checksums, ZIP, safe file names, codes, names | nothing |
| CoreSystemInterfaces | CoreSystem | Protocols for what the system offers | nothing |
| CoreUI | CoreUI | Views and layout helpers | nothing |
| CoreRating | CoreRating | When to ask for a rating | nothing |
| CoreNetworking | CoreNetworking | HTTP server connection, device certificates, addresses | CoreUtilities |
| CoreSystem | CoreSystem | Haptics, background time, permissions, links | CoreSystemInterfaces, CoreUtilities, DeviceKit |
| Domain | FileTransferKit | Peers, transfers, rules, and the gates the rest implements | CoreUtilities, CoreSystemInterfaces |
| ShareHandoff | FileTransferKit | What the share extension and the shortcuts hand to the app | nothing |
| LiveActivity | FileTransferKit | What the app tells the widget about a transfer | nothing |
| Storage | FileTransferKit | History, attachments, profile, known devices | Domain, CoreUtilities |
| DataExchange | FileTransferKit | Finding devices, connecting, sending, receiving, the web page's server | Domain, LiveActivity, CoreNetworking, CoreSystem, CoreSystemInterfaces, CoreUtilities |
| AdsFeature | FileTransferKit | Ad slot and Remove Ads, without an ad network | Domain, CoreUI |
| FeedbackFeature | FileTransferKit | The feedback form, its draft and the service it sends to | CoreUI |
| HowItWorksFeature | FileTransferKit | The first-launch story and permissions | Domain, CoreSystemInterfaces, CoreUI |
| OnboardingFeature | FileTransferKit | Name and emoji | Domain, CoreUtilities, CoreSystem, CoreUI |
| TransferFeature | FileTransferKit | The main screen, the curtain, history and viewer | Domain, ShareHandoff, AdsFeature, CoreRating, CoreUI, CoreSystemInterfaces, CoreUtilities |
| FileTransfer (app) | app target | Wiring, scenarios, AdMob, TelemetryDeck, the web page's files | all |
| TransferWidget | app target | The Live Activity, the Home Screen widget and the controls; reads the devices to offer from the App Group | LiveActivity, ShareHandoff |
| ShareExtension | app target | The share sheet entry | ShareHandoff |

`TransferFeature` importing `AdsFeature` is the only link between features: the main screen has a slot for the ad.

## The Core family

Each Core module is a package of its own with a README, so it can move to its own repository and be added to another project as it is. For that to stay true:

- No Core module imports an app module, and none knows the app's name, screens, bundle identifier or service types. The app passes those in (`DeviceCertificate.load(service:name:)`, `BackgroundActivityKeeper(description:)`, `LocalNetworkAccessChecker(serviceType:)`).
- Among themselves, Core modules use only CoreUtilities, and CoreSystem its own interfaces.
- CoreUtilities and CoreNetworking also build for macOS: `swift test --package-path Packages/CoreUtilities` runs in seconds, without a simulator.
- Texts are looked up in the app's string catalog. The few there are (`grep "localized:" -r Packages/Core*`) need to be added to another app's catalog.

## Where new code goes

- Useful to an app that has nothing to do with transfers? Core.
- A rule or a type about transfers and devices? Domain.
- Talks to other devices? DataExchange. Saves something? Storage.
- A screen? Its feature. A feature that others have to know about needs a gate in Domain instead.
- Text goes into `FileTransfer/Localizable.xcstrings` by hand (see `scripts/l10n/`): Xcode doesn't look for texts in packages.
