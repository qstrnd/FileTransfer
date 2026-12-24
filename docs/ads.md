# Ads

The iPhone and iPad app shows one small native ad from Google AdMob. The Mac app has none, because Google's SDK has no Mac version.

## Going live

Until these steps are done, every build shows Google's test ads, which earn nothing.

1. **Sign up** at [admob.google.com](https://admob.google.com) and fill in the payment details. Google pays once earnings pass $100, after checking tax details, identity and address.
2. **Add the app**: Apps → Add app → iOS. If it isn't in the App Store yet, say so and link the listing later. Copy the **app ID** (`ca-app-pub-…~…`).
3. **Create the ad unit**: in the app, Ad units → Add → **Native advanced**. Copy the **ad unit ID** (`ca-app-pub-…/…`).
4. **Create the consent message**: Privacy & messaging → European regulations → create and publish a message for the app. Without it nobody in the EEA, the UK or Switzerland can be asked, and they may get no ads. Do US state regulations too if the app is sold there. Leave the IDFA message off: it brings a tracking prompt the app is built to avoid.
5. **Put the two IDs in the project**: target FileTransfer → Build Settings → `ADMOB_APP_ID` and `ADMOB_NATIVE_UNIT_ID`, **Release only**. Leave Debug on the test IDs: tapping your own live ads can get the account closed.
6. **Publish `app-ads.txt`** at the root of the developer website linked from the App Store listing (`https://your-site/app-ads.txt`). AdMob shows the exact line under Apps → View all apps → app-ads.txt; it looks like this:

   ```
   google.com, pub-0000000000000000, DIRECT, f08c47fec0942fa0
   ```

7. **Update the App Store privacy answers** (App Store Connect → App Privacy) with what Google's SDK collects, all for third-party advertising or analytics:
   - linked to the user: coarse location, device ID, product interaction, advertising data
   - not linked: crash data, performance data, other diagnostic data

   Google's SDK marks the device ID as possibly used for tracking. This app never asks to track, so iOS doesn't give the SDK the advertising identifier, and requests are marked non-personalized. On that basis the tracking question can be answered No. That is our reading; Google has not confirmed it for this setup. Its current list is at [Apple App Store data disclosure](https://developers.google.com/admob/ios/privacy/data-disclosure).

   Mention ads in the privacy policy too.

Google limits ads for new apps until it has found the store listing and `app-ads.txt` and reviewed the app, so expect few ads at first.

## How it works

- `AdGate` (Domain) is what the app needs from an ad network. `AdMobService` implements it, and `AdMobCard` draws the ad inside Google's own view, which is how AdMob counts it. Another network means replacing those two.
- `AdBannerViewModel` never contacts the network for people who bought Remove Ads. For everyone else it asks for consent first, then loads an ad, and a new one every five minutes (`AdRefreshPolicy`).
- Every request is marked non-personalized (`npa=1`), Google's first-party ID and location collection are off, and only ads rated for everyone are allowed. Personalized ads would earn more, but need the tracking prompt and different privacy answers.
- The ✕ is a separate button beside the ad: Google forbids layouts that cause accidental taps.
- `SKAdNetworkItems` in `Info.plist` comes from [Google's list](https://developers.google.com/admob/ios/quick-start). Refresh it when updating the SDK.
