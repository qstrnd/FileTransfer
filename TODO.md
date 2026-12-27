# TODO

What's left before the App Store release, and what waits for later. What to build next is in [ROADMAP.md](ROADMAP.md).

## Test on real devices

Every device needs the newest version: 32 and later can't see older ones. Finding each other, reconnecting after a restart, sending to two devices at once and going on after a restart midway have been checked on an iPhone, a Mac and a simulator. Use a video of 1 GB or more where it says "the video".

**1. Two iPhones, most important**

- [ ] 1.1 Turn Wi-Fi off in Settings and on again on both, without joining a network. Send the video: it arrives over the direct connection.
- [ ] 1.2 As 1.1, and walk away midway for 20 seconds: "Paused", then it goes on where it was.
- [ ] 1.3 Start on the same Wi-Fi, then have the receiver leave it midway with Wi-Fi still on: it goes on over the direct connection.
- [ ] 1.4 On a guest Wi-Fi that keeps devices apart, they still find each other and a transfer works.
- [ ] 1.5 Restart one and don't unlock it: the other doesn't see it. After unlocking and opening the app it's the same device as before.

**2. Background and Cancel: an iPhone and any second device**

- [ ] 2.1 Lock the sender midway for 5 minutes: progress on the Lock Screen and in the Dynamic Island, and it goes on, or continues on unlocking.
- [ ] 2.2 The same with the receiver.
- [ ] 2.3 Don't touch either device: no screen turns off before the transfer is done.
- [ ] 2.4 Swipe the sending app away midway and open it again: the send comes back by itself.
- [ ] 2.5 Cancel midway: the receiver says so and keeps nothing. Sending again works.
- [ ] 2.6 While A sends to B, close A and choose Forget for A on B. Open A: nothing more arrives, and A has to ask.
- [ ] 2.7 Change the name on one while connected, and while it's away: the other shows the new name and connects without asking.

**3. Sending from other apps: iPhone**

- [ ] 3.1 Share sheet from Photos, Files, Safari (a link) and Notes (selected text, which arrives as a message).
- [ ] 3.2 Send a link and open it in the browser on the other device.
- [ ] 3.3 Widget in both sizes and on the Lock Screen: Send Clipboard, then with a device chosen in Edit Widget.
- [ ] 3.4 The three Control Center buttons.
- [ ] 3.5 Siri: "Send my clipboard to <device> with FileTransfer", in English and one other language.
- [ ] 3.6 Send Latest Photo on the Action button.
- [ ] 3.7 A shortcut that sends a file.

**4. iPhone and Mac**

- [ ] 4.1 The video both ways at once.
- [ ] 4.2 Share a file from Finder: FileTransfer is listed and opens with it.
- [ ] 4.3 Drop files onto the Mac app.
- [ ] 4.4 A folder each way, chosen in Files on the iPhone and dropped onto the Mac app: it arrives with its subfolders and dates, opens from the history and saves to Files.
- [ ] 4.5 A folder of 1 GB or more, closing the receiving app midway: it goes on where it was.

**5. Browser: an Android phone and a Windows PC**

- [ ] 5.1 Scan the QR code with an Android phone. Photos, a large video and a PDF both ways, and Download all.
- [ ] 5.2 Type the address and code on a Windows PC, and the same.
- [ ] 5.3 Lock the iPhone and come back: the page says it's away, then reconnects.
- [ ] 5.4 Over Personal Hotspot.
- [ ] 5.5 With another iPhone's browser.

More detail on the connection, interruptions and the background is in [docs/testing](docs/testing).

## Ads

- [ ] In AdMob: finish the payment profile and publish the European consent message ([docs/ads.md](docs/ads.md)). Until then few or no ads appear.
- [ ] Put `app-ads.txt` on the website. The app ID and ad unit ID are in: release builds read them from a file git ignores.
- [ ] After the release: link the app to its listing in AdMob.

## App Store release

- [ ] Enter the name, subtitle, keywords, description and promotional text, in every language of the app.
- [ ] Take and upload the screenshots (`scripts/appstore-screenshots.sh`).
- [ ] Usage statistics: create the TelemetryDeck account, accept its data processing agreement, put the two keys in `Config/Usage.secret.xcconfig` ([docs/usage-statistics.md](docs/usage-statistics.md)), and answer App Privacy: **Product Interaction**, for analytics, not linked to the user
- [ ] Answer App Privacy: **Customer support** and **Photos or videos** (the feedback form and its screenshots), and **Device ID** (the random ID that limits it), for app functionality, not linked to the user and not used for tracking, and what Google's ads collect ([docs/ads.md](docs/ads.md)), and set the privacy policy, support and marketing URLs.
- [ ] Set the EU trader status.
- [ ] Add Remove Ads to version 1.0's In-App Purchases section. It's ready to submit. For local testing, select `FileTransfer.storekit` under Edit Scheme → Run → Options → StoreKit Configuration.

## Translations

- [ ] Have a native speaker check the Arabic (`scripts/l10n/translations_ar.py`) and the names in `NameGenerator+Localized.swift`, for the other languages too.
- The contact history cell isn't mirrored for right-to-left. Contact sharing is suspended; mirror it like `HistoryMosaicView` if it comes back.

## Left as is, on purpose

- **Data at rest**: received files use iOS's default protection (`completeUntilFirstUserAuthentication`). Stricter `.complete` would break receiving while the phone is locked.
