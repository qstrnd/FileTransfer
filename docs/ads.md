# Ads

The iPhone and iPad app shows one small native ad from Google AdMob. The Mac app has none, because Google's SDK has no Mac version.

## Going live

Until these steps are done, every build shows Google's test ads, which earn nothing.

1. **Sign up** at [admob.google.com](https://admob.google.com) and fill in the payment details. Google pays once earnings pass $100, after checking tax details, identity and address.
2. **Add the app**: Apps → Add app → iOS. If it isn't in the App Store yet, say so and link the listing later. Copy the **app ID** (`ca-app-pub-…~…`).
3. **Create the ad unit**: in the app, Ad units → Add → **Native advanced**. Copy the **ad unit ID** (`ca-app-pub-…/…`).
4. **Create the consent message**: Privacy & messaging → European regulations → create and publish a message for the app. Without it nobody in the EEA, the UK or Switzerland can be asked, and they may get no ads. Do US state regulations too if the app is sold there. Leave the IDFA message off: the app shows Apple's tracking prompt itself, and the message would add a second screen before it.
5. **Put the two IDs in `Config/Ads.secret.xcconfig`**, which git ignores:

   ```
   ADMOB_APP_ID = ca-app-pub-…~…
   ADMOB_NATIVE_UNIT_ID = ca-app-pub-…/…
   ```

   `Config/Ads.xcconfig` reads it for **Release only**, and TestFlight shows test ads anyway (see below). Debug stays on the test IDs, because tapping your own live ads can get the account closed. Each checkout and worktree that makes a release needs its own copy: without the file, the build works but shows test ads. To see which IDs a build has, run `plutil -extract GADApplicationIdentifier raw <app>/Info.plist`; the test ID starts with `ca-app-pub-3940256099942544`.
6. **Publish `app-ads.txt`** at the root of the developer website linked from the App Store listing (`https://your-site/app-ads.txt`). AdMob shows the exact line under Apps → View all apps → app-ads.txt; it looks like this:

   ```
   google.com, pub-0000000000000000, DIRECT, f08c47fec0942fa0
   ```

7. **Update the App Store privacy answers** (App Store Connect → App Privacy) with what Google's SDK collects, all for third-party advertising or analytics:
   - linked to the user: coarse location, device ID, product interaction, advertising data
   - not linked: crash data, performance data, other diagnostic data

   Mark the **device ID** as used for tracking (answer Yes), and only that one. The app asks for permission with Apple's prompt, which is what Apple requires for a Yes. Google's current list is at [Apple App Store data disclosure](https://developers.google.com/admob/ios/privacy/data-disclosure).

   Mention ads in the privacy policy too.

Google limits ads for new apps until it has found the store listing and `app-ads.txt` and reviewed the app, so expect few ads at first.

## How it works

- **TestFlight shows Google's test ads**, although its builds have the live IDs: `AdMobService` reads from the app's receipt that it's a test version and asks for Google's test ad unit. Testers can tap those safely. Apple's reviewers get the same receipt, so they see test ads too. The App Store version always uses the live unit.
- `AdGate` (Domain) is what the app needs from an ad network. `AdMobService` implements it, and `AdMobCard` draws the ad inside Google's own view, which is how AdMob counts it. Another network means replacing those two.
- `AdBannerViewModel` never contacts the network for people who bought Remove Ads. For everyone else it asks for consent first, then loads an ad, and a new one every five minutes (`AdRefreshPolicy`).
- Google's consent form is a card on the permissions screen (`AdConsentGate`), below Apple's tracking prompt, and only there if Google says it's needed. The app doesn't look at the country itself: Google asks apps not to work it out in another way. The card stays afterwards, because the answer must be changeable. **It never shows until step 4 is done**: without a published message Google says no consent is needed. Someone who hasn't seen the screen gets the form before the first ad.
- Apple's tracking prompt appears once: in the last step of the first-launch story (`PermissionsViewModel`), which explains it first. For people who never saw that step, it appears after any consent form and before the first ad. If the user agrees, Google gets the advertising identifier (IDFA) and may personalize. If not, every request is marked non-personalized (`npa=1`) and Google's first-party ID stays off. Someone who has already refused personalized ads in the consent form isn't asked before the first ad (`AdTrackingPolicy`).
- Google's test app ID comes with an extra "Our app wants to stay free for you" screen before Apple's prompt. It goes away with the app's own ID, as long as AdMob's IDFA message stays off.
- `PrivacyInfo.xcprivacy` keeps `NSPrivacyTracking` false: it describes the app's own code. Setting it would mean listing tracking domains, and iOS blocks those for everyone who declines, ads included.
- Location collection is off, and only ads rated for everyone are allowed.
- The ✕ is a separate button beside the ad: Google forbids layouts that cause accidental taps.
- `SKAdNetworkItems` in `Info.plist` comes from [Google's list](https://developers.google.com/admob/ios/quick-start). Refresh it when updating the SDK.
