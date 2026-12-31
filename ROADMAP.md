# Roadmap

A proposal for what to build next, based on the features in [docs/features.md](docs/features.md). Each item is ranked by:

- **Reach**: how many people it helps, and how often.
- **Fit**: how directly it serves the core job, which is getting something from this device to the one next to it.
- **Effort**: how much is new versus already in the code.

Items at the top make the core dependable or put it where people already share. Items further down widen the audience or add convenience.

## Now: make the core dependable

Nothing below matters if a transfer fails. These close the known gaps.

1. **Verify on real devices and fix what breaks.** An iPhone, a Mac and a simulator have been tested together. Left: two iPhones without a network, long transfers in the background, sending from other apps, folders, and the browser page on Android and Windows. The numbered list is in [TODO.md](TODO.md). Effort: small to medium, depending on what turns up.
2. ~~**Background transfers and Live Activity.** The most common way to break a big video transfer is switching apps. The code exists behind `backgroundTransferAndLiveActivity`; it needs stabilizing and real-device testing, then the flag turned on. Effort: medium, mostly testing.~~ Done: the flag is on, and a stalled reception is dropped after 2 minutes. Checked by unit tests only; the two-device test is in [docs/testing/cancel-retry-background.md](docs/testing/cancel-retry-background.md).
3. ~~**Cancel and retry.** Today a send can't be stopped, and a partial failure only says "Failed to send N items". Add Cancel to the sending alert and Retry for the failed items. Effort: small to medium; the HTTP sender already retries internally.~~ Done: Cancel stops the transfer and tells the receiver; a failed send offers Retry for the devices it failed for. Same test status as item 2.

~~**Replace Multipeer Connectivity.** Apple deprecated it in Xcode 27.~~ Done: finding and connecting use the Network framework, each device proves its identity with a key, and file uploads can be encrypted (Encrypt Files, off by default). Checked by tests with real connections on one machine and between simulators; real devices are next ([docs/connection-migration.md](docs/connection-migration.md)). It also lays the ground for item 5.

~~**Resume interrupted transfers.** A dropped connection made a 5 GB file start over, and a transfer had to finish within 10 minutes.~~ Done: both devices note what has arrived, also across restarts, and only the rest is sent. Checked by tests with real connections on one machine, including a 5 GB file interrupted twice; two real devices, and how long iOS lets a transfer run in the background, are next ([docs/testing/resumable-transfers.md](docs/testing/resumable-transfers.md)). Possible next steps: start a second send while one is still on (the engine can, the sending alert is in the way), and resume uploads from the web page.

~~**Split the code into modules.** Everything was one target, so nothing but review kept the layers apart.~~ Done: Swift packages for reusable Core modules, the domain, services and each feature; a wrong dependency no longer compiles. The map is in [docs/modules.md](docs/modules.md).

~~**Faster transfers.** Every file opened a connection of its own, and the main thread computed checksums.~~ Done and measured on one Mac over an imitated 100 MB/s Wi-Fi: 1000 small files take 2.5 s instead of 30, 300 photos 10 s instead of 13.5; one large file was already limited by the network. Left: the same on real devices.

~~**Several sends at once.** A sending alert covered the app until everything had arrived.~~ Done: sends run side by side and take turns, and a small capsule follows them. Measured like the item above: a 50 KB file sent while 300 photos were on their way took 0.2 s instead of 9.

~~**A sturdier connection.** A review compared finding, connecting and sending with Apple's guidance and common rules for such apps.~~ Done: a device is known by its key alone and announces nothing lasting, new keys live in the Secure Enclave, what other devices may ask for has limits, both routes share one way of sending that pauses, resumes and changes route midway, and a large file starts before its checksum is ready. Tested with damaged data and with networks that keep breaking. Left: [two iPhones and a Mac](docs/testing/two-iphones-and-a-mac.md).

~~**Versions that say when they don't fit.** An app that is already out can't learn this later, so it had to come before 1.0.~~ Done: devices compare versions when they connect, and both say which one needs an update. Tests keep version 2's messages as they are. The rules for changing the protocol are in [docs/protocol-versions.md](docs/protocol-versions.md). Checked by unit tests with real connections on one machine.

## Next: share from where people already are

Most sharing starts in another app (Photos, Files, Safari), not in FileTransfer.

4. ~~**Share extension.** "FileTransfer" in the system share sheet sends the selected items to a nearby device. This is the single biggest usage driver for a transfer app. The extension can't hold a connection itself, so it passes the items to the app through an App Group and opens it at a send screen. Effort: medium to large.~~ Done: the extension copies the items into an App Group and opens the app, which offers them in a card until they're sent or discarded. Checked in the simulator (Photos and Safari); a send to another device and the Mac build still need real hardware and a registered App Group (see TODO.md).
5. Dropped for now.
6. ~~**Links and quick resend.** Send a URL that opens in the receiver's browser, which is a frequent want ("open this on my Mac"). Add a "Send to <last device>" shortcut. Effort: small.~~ Done: a lone http(s) URL arrives as a link that opens on the receiver's tap (sent as text, so older versions show text), and the ⋯ menu got "Send to <device>", since taken out again (`TransferFeatureFlags.quickResend`): it was unclear there. Checked by unit tests, and the new link views rendered in light and dark mode; the two-device flow is in TODO.md.
7. ~~**Shortcuts and App Intents.** "Send clipboard to …" and "Send latest photo to …" for Shortcuts, Siri and the Action button. Builds on pasteboard sharing and auto-connect. Effort: medium.~~ Done, plus files, texts and the browser QR code. A shortcut leaves its items where the share extension does, and the app sends them once the named device is connected. Spoken phrases on a real device are next.

## Later: widen the audience and add convenience

8. ~~**Receive in a browser.** The app already runs an HTTP server for transfers. Serve a small page with a QR code so a non-Apple device (Android, Windows) on the same Wi-Fi can download or upload files. This opens the app to mixed households and offices without native apps. Effort: medium, plus security work (one-time links, expiry).~~ Done, both directions: the app serves a page with a QR code and a code to type, visitors appear as bubbles, and the page shows only what's shared with it unless the whole history is chosen. Built on Apple's Network framework and a self-contained page, no libraries. Checked by unit tests and with a desktop browser against the simulator; phones and other browsers are in TODO.md. Since then: uploads continue after an interruption, whole folders, JPEG copies of HEIC photos, full-size photos and playing videos. Encryption was looked into and left out: browsers can't trust a certificate for a local address without a warning, and a script that encrypts would itself arrive unprotected.
9. ~~**Folders.** Send a folder as one item (zipped on the way, unpacked on arrival) and keep its structure. Effort: small to medium.~~ Done: a folder is chosen, dropped or shared like a file, arrives as a folder and opens in the app. It travels as one archive, so it resumes and is checked like any file; older versions and browsers get the ZIP. Left: real devices (4.4 and 4.5 in [TODO.md](TODO.md)).
10. **Received files browser and search.** Opening a transfer now shows all its photos and documents in a viewer with thumbnails. Next: a view of everything received, grouped by type, and search across history. It becomes worth it as history grows with "Forever" retention. Effort: medium.
11. ~~**Home Screen widget and Control Center control.** Open straight to sending the clipboard or the latest photo. Effort: small, after 7.~~ Done, with the browser QR code as the third choice, and a device to send to in the widget's settings.
12. **Real ads: built, and the IDs are in.** Release builds on iPhone and iPad ask for live ads. Left: finishing the AdMob account, the consent message and the App Store privacy answers. Steps are in [docs/ads.md](docs/ads.md).
13. ~~**Connect Send Feedback.** A form in the menu instead of the web page. Effort: small.~~ Done. It takes up to 5 screenshots and one message a day, and arrives as an email through a small AWS service.

## Not planned

- **Contact sharing**: suspended. Revive it only if people ask for it; the code stays behind its flag.
- **Internet relay (sending to devices that aren't nearby)**: a different product with servers, accounts and cost. It conflicts with "no account, no internet".

## Open questions

- Is the main audience one person moving things between their own devices, or people sharing with others? The first favors Shortcuts (7); the second favors the share extension (4) and receiving in a browser (8).
- ~~Will the app launch with ads, a paid unlock, or free?~~ Free with ads, and Remove Ads as a one-time purchase.
