# FileTransfer

FileTransfer sends text, photos, videos and files between nearby Apple devices: iPhone, iPad and Mac. Any other device on the same Wi-Fi, such as an Android phone or a Windows PC, can join from its web browser. It needs no account, no internet and no cables. (The free version loads a small ad when there is internet.) Devices find each other on the local network or over peer-to-peer Wi-Fi and Bluetooth, and the person receiving approves each connection.

Each device appears as an emoji and a name. Open the app on two devices, tap the other device's bubble, and once it accepts, pick what to send.

## Features

### Core

**Finding devices**
- Nearby devices running the app appear automatically as bubbles around your own (no pairing or sign-in). In portrait the first row sits halfway between your own bubble and the history below, or the ad above it. It works on a shared Wi-Fi network and, with Wi-Fi on, directly between devices without one.
- The list shows only devices that are online. It rescans every 20 seconds, so a device whose app was closed disappears even if the system never reported it leaving. A device that changed its name replaces its old entry.
- What a device announces to find others changes every time and says nothing lasting about it, so it can't be recognized by that later. The name you chose is visible to devices nearby while the app is open.
- If the app can't confirm Local Network access, it explains why no devices appear and links to Settings.

**Connecting**
- Tap a bubble to ask that device to connect. It shows a connection request to accept or decline. A declined request shakes the bubble and shows a lock.
- Devices that have connected before connect right away, without a request. Each device proves who it is with its own key, so another device can't pass itself off as one you know, and two devices with the same name are never mixed up. A device whose key has changed counts as a new one and has to ask. With Auto-connect off, a device asks every time.
- While a request waits for an answer, the × badge cancels it. The prompt on the other device closes, and a message there says who canceled.
- Connect to several devices at once and send to all of them in one go. Each connection is independent: disconnecting one device never drops the others.
- Disconnect one device with its minus badge, or all of them with Disconnect All. The same badge cancels a request that is still waiting. While something is being sent or received, the app asks first.
- Connected devices move to the front, in the top row.
- **Known Devices** (in the ⋯ menu) lists every device you've connected to, and when it was last here. Forget a device there; a forgotten one has to ask again, and can't finish what it was sending.
- Auto-connect (in the ⋯ menu: Known Devices, the default, or Off) reconnects to devices you've connected to before when the app launches or comes back to the foreground, and shows "Connections are restored". A device outside the choice asks first.
- Devices with different versions of the app connect as long as the versions fit. If one is too old for the other, both devices say which one needs an update, before anyone is asked and before anything is sent.
- When someone disconnects, the other device shows it at once, also in the middle of a transfer. A keepalive ping notices a device that went away without saying so.
- Close or leave the app and come back, also in the middle of a transfer: the devices connect again within seconds and the transfer goes on.
- Connections last for as long as you stay in the app: opening a photo, a picker, How It Works or your profile doesn't end them. Change your emoji or name while connected, and the other devices see the new one at once.

**Sending**
- **Text**: write a message and send it. The recipient can select and copy it.
- **Links**: a message (or pasteboard) that is just a web address arrives as a link, with **Open in Browser**, Copy and Share. It opens only when the recipient taps Open, and only http and https links open. Older app versions show it as plain text.
- **Gallery**: photos and videos from the photo library, in their original format, including Live Photos.
- **Files**: any document from the Files app, with its original name.
- **Whole folders**: choose a folder in the Files picker (open it and tap Open), drop it on the app, or share it to FileTransfer. It arrives as a folder, with everything in it and its dates. It travels packed as one file, so it continues after an interruption like any other; earlier versions of the app get it as a ZIP.
- **Pasteboard**: send what's on the clipboard (text, images or files) in one tap. The button is enabled only when there's something to send.
- **Drag and drop**: drop images or documents onto the app (iPad and Mac) to send them to the connected devices.
- **Share sheet**: choose FileTransfer in another app's share sheet (Photos, Files, Safari and others, or FileTransfer itself) to send photos, videos, files, links or text. The app opens with the items in a glass card at the top of the curtain, in place of the share buttons; select devices and tap Send, or Discard. Anything open in the app closes and the curtain returns to its usual height, so the card is always in view and covers neither your bubble nor the devices. Items not sent within a day, or replaced by a newer share, are deleted.
- **Shortcuts and Siri**: send the clipboard, your latest photo, files or a text from the Shortcuts app, or show the browser QR code. Clipboard, latest photo and browser sharing work without setup, also with Siri, Spotlight and the Action button: "Send my clipboard to Clever Fox with FileTransfer". The app opens, connects to the device you named and sends; if it isn't nearby yet, the items wait for it for 10 minutes. Without a device, or when it declines, you choose in the app. Sending the latest photo is the only thing that asks to see your photo library.
- **Widget and controls** (iPhone and iPad): a Home Screen and Lock Screen widget, and buttons for Control Center and the Action button, open the app with the clipboard or your latest photo ready to send, or with the browser QR code. In the widget's settings you can pick a device you've connected to; otherwise you choose in the app.
- Progress shows how much has arrived on the other device, per item and in bytes. If some items fail, the app says how many. If the other device's confirmation gets lost on the way, the app asks it what has arrived, so a finished send doesn't look stuck.
- **Cancel** stops a send in progress and tells the receiving devices, which discard what they got. If a send fails, **Retry** sends it again to the devices that didn't get all of it.
- **Interrupted transfers continue**: if the connection drops, or either app is closed, a photo, video or file goes on from where it stopped once the two devices are connected again. Meanwhile the send says "Paused". Files of many gigabytes are fine: each device keeps track of what has arrived, and only the missing pieces are sent. Every piece and the finished file are checked, so a damaged piece is sent again by itself. Unfinished transfers are deleted after a day, or when the sender cancels.
- **A large file starts right away**: it's on its way while its checksum is still being computed. The other device hands it over only once the checksum has arrived and matches.
- **Fast with many files**: hundreds of photos follow each other on the same few connections, and the first is on its way while the rest is still prepared.
- **Several transfers at once**: start another send while one is running, to the same or other devices, receive from several devices, and send while you receive. Each goes on independently, and a small file doesn't wait for a large send to finish.
- **Sending stays out of the way**: a capsule at the edge of the screen shows the progress of everything on its way while you go on using the app. Tap it for a list of the sends, each with its own progress, **Cancel**, and **Retry** if it failed. It opens by itself when one fails.
- **Background transfers**: a transfer goes on for as long as the system allows when you switch apps or lock the phone, with progress, percentage and size on the Lock Screen and in the Dynamic Island (Live Activity). If the system stops it, it continues when you open the app again. While the app is open, the screen stays on until the transfer is done.
- Large transfers go over a local HTTP or HTTPS upload between the devices, with retries. When that isn't possible, or stops working midway, the same transfer goes on over the devices' own connection where it was, with the same checks. Every upload needs a token from the encrypted session, and received file names are sanitized.
- **Encrypt Files** (in the ⋯ menu, off by default) encrypts photos and files between two devices with the app on the same Wi-Fi. It's enough when one of the two has it on, and older versions of the app always encrypt. When it's off, others on the same Wi-Fi could read what's sent, but not change it or send something themselves. Texts, and everything sent without a shared Wi-Fi, are always encrypted. A browser has no encryption either way.

**Receiving**
- An alert shows who sent what, with the same previews as the history: a mosaic of photos, videos or documents, or the text in a bubble. Tap an item to open it in Quick Look. A received link shows its site and address.
- Save photos and videos to Photos, save files to Files, share them to other apps, or copy text.
- A folder opens in the app: look through it and its subfolders, open any file, or share it whole. "Save to Files" keeps it a folder.
- "Keep in History" in the alert changes how long all transfers are kept, or leaves out just this one.
- A toast shows what's arriving: how many items, or the percentage for a single large one. On the Mac, iPad in landscape and the open foldable it sits above your own bubble, clear of the history. Transfers that arrive together are announced one after the other.
- If nothing arrives for 2 minutes, the app says the sender paused, keeps what's there and continues when more comes. If the sender cancels, what arrived is deleted.

**Browser access** (devices without the app)
- The QR code button on your bubble (next to ⋯ on iPhone in landscape) opens a page on your local network and shows its QR code, address and a 4-digit code. Scanning the QR code lets a browser in directly; typing the address asks for the code. Until then the page doesn't say whose it is. Nothing to install, no internet needed. The link can be shared too, also once someone has joined; **Stop sharing** appears from then on.
- A visitor appears as a bubble with a globe badge and an emoji and a name (they can change it). The name is what the local network calls the device ("Annas iPhone"), when it knows; otherwise the kind of device ("iPhone", "Windows PC"). Send to it like to any device, with everything the app can send. What the visitor sends arrives like any other transfer.
- The page shows the exchange like the app's history: messages, links, photo mosaics and files, with single downloads and **Download all** as a ZIP. A folder downloads as a ZIP of its own. Photos open full size and videos play right in the page. Visitors send files (chosen, dropped or pasted), whole folders and text. While the page is in the background, its tab counts what's new. It adapts to phones and computers and to light and dark mode, and speaks the app's languages.
- **Uploads survive a bad connection**: when the Wi-Fi drops or the app is away, an upload waits and then continues where it stopped, for up to 15 minutes. Four files travel at a time.
- **Save photos as JPEG** converts iPhone photos (HEIC) for devices that can't open them. It's on by default everywhere but on Apple devices, and keeps date, place and orientation.
- **What they can see**: only what you send while they're connected (the default), or your whole history, for your own devices. The whole history is shared only until you stop, unless the page opens with the app.
- Remove a visitor at any time; the QR code and the code change, so the old ones no longer work. Five wrong codes in a row lock code entry for 30 seconds, then longer.
- **Turn on when the app opens** starts the page with the app. Otherwise it turns off by itself after 10 minutes if nobody joins.
- The page works while FileTransfer is open. When you leave the app, the page says you're away, and it reconnects when you're back.
- The connection is plain HTTP on the local network, so browsers label it "Not secure": use it on a network you trust.

**Transfer history**
- The curtain at the bottom lists past transfers by day (Today, Yesterday, dates), with the devices involved. Photos and documents show as a mosaic: one large item across the top and up to three below it. If there are more, the last tile says how many ("+7") and opens the first hidden one. Messages sit in a bubble as wide as their text; a long one opens with "more", and the ⋯ button beside it has Copy, Share and Send to the connected devices. A long press on the words selects them and offers Copy All, one beside them copies the message, and a tap anywhere else clears the selection. Links show with a link symbol and open on a tap; a long press offers Copy and Share.
- Tap a photo or document to open it, with small pictures of everything in that transfer in a row below. Swipe, tap a small picture, or see them all in a grid. When a transfer has only photos and videos, tap one to hide everything around it, and double tap or pinch a photo to zoom. The bar shows the name and place ("2 of 8") and has Share, Save to Gallery and Save to Files. Videos and sounds play in the system's player, with sound also in silent mode. On Mac it opens in Quick Look.
- Send a past transfer again to the devices you're connected to now, or delete it (after a confirmation).
- Keep history Off, for 1 week, 1 month (default) or forever. Old entries are cleaned up automatically. Turning it off asks whether to delete the past transfers too.
- The curtain has three positions: minimized (buttons only), the middle (shows the latest transfer) and fully open. Drag its top, or just swipe the list: up opens the curtain and then scrolls, down from the top of the list closes it again.

### Supplementary

**Identity**
- On first launch a short animated story shows what the app is for, in four steps: two devices find each other, one connects to the other, a photo, a file and a message are sent, and an Android phone and a PC join from a browser. A fifth step says why the app needs the local network and what ad tracking is for, asks the system's two questions one after the other, and shows whether each is on or off, with a way to Settings. People who bought Remove Ads and the Mac app aren't asked about tracking. Skip goes straight to that step, "How It Works" in the ⋯ menu plays it again, "Permissions" below it opens that step alone, and with Reduce Motion on each step is a still picture.
- After that you choose an emoji and a name, or let the app generate one ("Cunning Fox"). Generated names are in the app's language.
- The app suggests your device's model name, and on Mac its computer name. Change your profile any time from the ⋯ menu.

**Platforms and layout**
- iPhone, iPad and Mac (Mac Catalyst).
- Portrait and landscape. In landscape the history has its own column next to the devices (up to half the screen on iPhone): open on iPhone, iPad and Mac, and pulled up when you want it on an open iPhone Duo. There, nearby devices are sized and arranged to fit the space, and scroll only when there are too many. On iPhone in landscape the share buttons are smaller, so more of the history fits.
- iPhone Duo: the outer screen keeps clear of the camera column, and the inner screen uses the wide layout.
- Light and dark mode.
- Liquid Glass throughout: device bubbles, share buttons, Sent, Received and file type labels, dialogs, and the transfer sheet, which turns opaque as it opens so the history stays readable. Photo and document previews have a lit glass rim.
- A Liquid Glass app icon, a file on a colourful disc with a glass transfer badge, that adapts to the light, dark, tinted and clear Home Screen styles.

**Languages**
- English, German, Spanish, French, Italian, Portuguese (Brazil), Russian, Japanese, Korean, Chinese (Simplified) and Arabic, with a right-to-left layout.

**Feedback**
- Haptics for taps, connections, disconnections and transfer results.
- Toasts for connections, disconnections and copying.

**Usage statistics**
- The app counts a few events, such as a sent photo or a browser that joined, to show which features are used. There's no ID of a person or device, and never content, names, addresses or exact sizes. It goes to TelemetryDeck in Germany, behind an interface that another service can take over. What is counted is listed in [docs/usage-statistics.md](docs/usage-statistics.md).
- "Anonymous Usage Data" on the Permissions screen turns it on and off. In most EU and EEA countries it starts off. Nothing is counted before that screen is left.
- The privacy policy describes it. Builds without the service's keys count nothing.

**Ratings and feedback**
- The app asks for an App Store rating with Apple's own prompt, two seconds after a transfer succeeds and only when nothing else is on screen. It waits for 5 successful transfers on 3 different days and a week of use, skips days with a failed or cancelled transfer, and asks at most once per version and every 120 days. iOS may decide not to show it. TestFlight builds never do.
- The ⋯ menu has **Privacy Policy**, which opens the policy inside the app in the app's language (in the browser on the Mac), and **Send Feedback**, a form built like the one for sharing a text.
- Feedback goes out with up to 5 screenshots, the app version, device type and system version. Screenshots are redrawn as small JPEGs, together at most 4 MB, without the place or camera of a photo. A draft, screenshots included, is kept until it's sent.
- One message a day: after sending, a letter slips into its envelope and the form says thank you; for 24 hours it takes a new draft but says when that can be sent. The service decides by its own clock, so changing the device's date doesn't help. When the service takes no more for the day, the form says so and keeps everything.
- The service behind it is one file, [infra/feedback/template.yaml](infra/feedback/template.yaml), set up as a CloudFormation stack in AWS (Frankfurt). It emails the text with links to the screenshots, which are deleted after 30 days. Per day it takes 1 message from an app, 10 from an address, 200 in all and 100 MB of screenshots; it keeps apps and addresses only as hashes. `python3 infra/feedback/test_feedback.py` tests its code without AWS.

**Monetization**
- On iPhone and iPad, one small ad above the curtain, at the bottom of the screen while the history is open (under the devices in landscape), from Google AdMob, labelled as an ad. It only appears when one has loaded: offline there's no ad and no empty space. The Mac app has no ads.
- iOS asks once whether the app may track. Only people who agree get personalized ads; for everyone else ads are requested as non-personalized. Where the law requires it, Google's consent form comes after that; someone who refused there before being asked about tracking isn't asked. Google decides that by where the user is (the EEA, the UK, Switzerland and some US states). The form has a card of its own among the permissions, which also reopens it to change the answer.
- A one-time Remove Ads purchase, with the same question on the ✕ beside the ad and in the ⋯ menu, above Restore Purchases. People who bought it never contact the ad network.
- Debug builds and TestFlight show Google's test ads. The App Store version shows live ones when the app's AdMob IDs are there, in a file git ignores (see [docs/ads.md](docs/ads.md)).

### Built but switched off

This is in the code but disabled in `Packages/FileTransferKit/Sources/Domain/TransferFeatureFlags.swift`:

- **Contact sharing**: suspended and no longer supported.

## Development

- Requires Xcode 27 and iOS 26 or later. Open `FileTransfer.xcodeproj` and run the `FileTransfer` scheme.
- The code is split into Swift packages: reusable Core modules, the domain, services and one module per feature. [docs/modules.md](docs/modules.md) has the map.
- Architecture rules (MVVM with ports and adapters, layer boundaries, colors, concurrency) are in [AGENTS.md](AGENTS.md). Read them before changing code.
- CI runs the unit tests on every pull request and push to `main`, with Xcode 27.3, and must pass before merging. `scripts/test.sh` runs the same tests locally when that's quicker.
- **Snapshot tests**: `scripts/snapshots.sh` compares every screen state with reference images, on two dedicated iOS 27.3 simulators the script creates:
  - "FileTransfer Snapshots" (iPhone 17 Pro): every scenario but `quickResend` and `historyOff` in light mode, and the busiest in dark mode (`FileTransferTests/Snapshots/__Snapshots__`).
  - "FileTransfer Snapshots Duo" (iPhone Duo): every scenario closed, half open and open (`FileTransferUITests/__Snapshots__`). These are UI tests, as only UI tests can move the hinge, so they take a few minutes.

  Anywhere else they're skipped. After an intended UI change, `scripts/snapshots.sh --record` re-records them (`--record-changed` only those that differ); check the new images in the diff.
- **Scenario mode** (Debug builds only): launch with `-FTScenario <name>` and the app runs on scripted devices instead of the network: fixed names, connections, history and incoming events, and no ads except a made-up one in `advertisement`. Scenarios are `storyFind`, `storyConnect`, `storySend`, `storyBrowser`, `storyPermissions`, `onboarding`, `searching`, `nearby`, `connected`, `receivedText`, `receivedLink`, `receivedPhotos`, `invitation`, `disconnecting`, `knownDevices`, `sending`, `sendingPaused`, `sendingSeveral`, `quickResend`, `historyOff`, `sharedItems`, `sharedItemsWaiting`, `browserAccess`, `browserVisitor`, `browserManage`, `permissions`, `feedback` and `advertisement` (see `App/Scenarios/AppScenario.swift`). The snapshot tests use the same scenarios.
- **App Store screenshots**: `scripts/appstore-screenshots.sh` takes them with fastlane snapshot in every app language on iPhone 17 Pro Max and iPad Pro 13-inch (or `scripts/appstore-screenshots.sh en-US ja` for some languages). Each one is a UI test in `FileTransferUITests/AppStoreScreenshots.swift` that launches a scenario. They land in `fastlane/screenshots/` and aren't committed. A full run takes about an hour.
- **App Store listing**: the texts are in `fastlane/metadata/`, one folder per language. `scripts/store-pictures.sh` makes the captioned pictures for iPhone, iPad and Mac (captions in `scripts/store-pictures/captions.json`; the app tells the script when a scenario's screen is ready). They land in `fastlane/store/` and aren't committed. `fastlane ios listing` puts the texts into App Store Connect and `scripts/store-pictures/upload.rb 1.0` the pictures. Both need `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_FILE`, and neither submits for review.
- Translations are generated from `scripts/l10n/` with `build_catalogs.py`; don't edit the string catalogs by hand.
- Open items are in [TODO.md](TODO.md), and planned features in [ROADMAP.md](ROADMAP.md).
