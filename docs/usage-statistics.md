# Usage statistics

The app counts a few events, to see which features are used. Nobody can be told apart: there's no ID of a person or a device, and never what is sent, names, addresses or exact sizes.

## Turning it on

Without these steps nothing is counted.

1. **Create an account** at [dashboard.telemetrydeck.com](https://dashboard.telemetrydeck.com) and add an app. Free up to 50,000 events a month.
2. **Check the contract**: the [data processing agreement](https://telemetrydeck.com/dpa/), which the GDPR asks for, is part of TelemetryDeck's terms and comes with the account.
3. **Copy the app ID and the namespace** from the dashboard into `Config/Usage.secret.xcconfig`, which git ignores:

   ```
   TELEMETRYDECK_APP_ID = 00000000-0000-0000-0000-000000000000
   TELEMETRYDECK_NAMESPACE = com.example
   ```

   Each checkout that makes a release needs its own copy. To see what a build has, run `plutil -extract TelemetryDeckAppID raw <app>/Info.plist`.
4. **Try it**: run a Debug build, use the app, and turn on Test Mode in the dashboard. Debug builds count as tests, which the dashboard keeps apart.
5. **Publish the privacy policy** that describes this, before the version is released.
6. **Update the App Store privacy answers**: Product Interaction, for analytics, not linked to the user, not used for tracking. No Device ID for this: there is none.

## What is counted

| Event | Details |
|---|---|
| `Story.ended` | `Story.result`: finished, skipped; `Story.chapter`: where it was skipped |
| `Setup.networkChecked` | `Setup.network`: reachable, unreachable (not allowed, or no Wi-Fi) |
| `Setup.profileCreated` | |
| `Connection.made` | `Connection.start`: asked, accepted, automatic. Each of the two devices counts its own side |
| `Browser.pageOpened` | |
| `Browser.joined` | `Browser.system`: Windows, Android, iPhone, iPad, Mac, Linux, ChromeOS, other |
| `Send.started` | `Send.kind`: text, link, media, files, folder; `Send.items`: 1, 2-10, 11+; `Send.to`: app, browser, both; `Send.from`: app, clipboard, history, shareSheet, shortcut |
| `Send.ended` | Photos and files. `Send.result`: sent, failed, cancelled; `Send.size`: a range, for all devices together |
| `Settings.changed` | `Settings.name`: history, autoConnect, encryption; `Settings.value` |
| `RemoveAds.opened`, `RemoveAds.bought` | |

Each event also has `App.version`, `App.device` (iPhone, iPad, Mac), the hour, and `App.isFirstTime`.

**To count people rather than events**, filter for `App.isFirstTime` = true: a device sets it only once per event (for sends, once per kind and per result). "How many devices ever sent a photo" is `Send.started`, kind media, first time. The dashboard's own user numbers mean nothing here, because everyone is the same user. It also can't show the steps one person took.

The share of people who skip the story is `Story.ended` by `Story.result`. Someone who updates from a version without statistics counts as a first time too.

## How it works

- `UsageGate` (Domain) is all that the screens know, and `UsageEvent` lists what can be counted. Another service means writing another `UsageGate` and creating it in `RootView`.
- `TelemetryDeckUsageService` talks to TelemetryDeck's [ingest API](https://telemetrydeck.com/docs/ingest/v3/) and not through its SDK, which gives each installation an ID and adds language, screen and accessibility settings to every event.
- Events wait on the device without internet, 200 at most, and go out with the next one.
- "Anonymous Usage Data" on the Permissions screen (last page of the first launch, later in the ⋯ menu) turns it on and off. Nothing is counted before that page is left. Turning it off deletes the waiting events and the first-time marks.
- The switch starts on, except in the EU and EEA outside France, Spain and Italy, and where the device has no region (`UsageConsentPolicy`). There, keeping even anonymous statistics on a device can need a yes first, and a switch that starts on isn't one. The device's region setting decides, once, when the app first opens. Expect few numbers from those countries.
- The privacy policy says what is counted, why, and how to turn it off. Change it when this changes.
- The system of a browser visitor comes from what its browser tells this device anyway. The page itself sends nothing to TelemetryDeck.
- Scenarios and tests count nothing.
