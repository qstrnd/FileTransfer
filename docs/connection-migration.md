# Moving off Multipeer Connectivity

Status: built (2026-12-24), Multipeer is gone. Tested with real connections on one machine; peer-to-peer Wi-Fi and background uploads between real devices are untested.

## Why

Xcode 27 deprecates all of Multipeer Connectivity ("Use Network Framework instead"). It still works, but it won't get fixes, and it had cost us crashes and dropped Mac ↔ iPhone connections. Apple's guide is [TN3213](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework).

Two gaps closed along the way:

- **Files on the same Wi-Fi were sent unencrypted.** They went over plain `http://` (`PeerEndpoint.baseURL`), and so did the upload token. Only text and control messages used Multipeer's encryption.
- **A device's identity wasn't proven.** A modified app could announce a known device's ID and be let in without a request.

No version was on the App Store, so there were no public users to keep compatible with: a build with the new connection and an older one don't see each other.

## Target

| Job | Before | Now |
|---|---|---|
| Finding devices | Multipeer browser and advertiser | Bonjour through `NetworkBrowser` / `NetworkListener`, with peer-to-peer Wi-Fi on |
| Asking to connect, text, pings | `MCSession`, one per device | One QUIC connection per device |
| Files on the same Wi-Fi | HTTP upload, unencrypted | The same upload over HTTPS |
| Files without a shared Wi-Fi | `MCSession.sendResource` | The same upload, on a QUIC stream |
| Proof of identity | None | A key per device, checked on every connection |

HTTP uploads stay because a background `URLSession` is what lets a transfer continue while the app is suspended. A QUIC connection stops then.

Not chosen: Wi-Fi Aware (needs its own pairing step, and doesn't cover the Mac app), and third-party libraries (Apple's framework covers it).

## Identity

- On first launch the app makes a P-256 key in the Secure Enclave (in the Keychain where there's none, and on devices that had one there already), and wraps it in a self-signed certificate. No library is needed: about 40 lines, and `SecIdentityCreate` is public from iOS 11.2.
- Both sides must present their certificate. The key's fingerprint is saved when the user first accepts a device; from then on that device connects without a request only if the fingerprint matches.
- The device ID is worked out from the key, so a device can't claim another's.
- Bonjour announces a random value and a tag that only devices knowing the ID can recognize. Both are new at every start. A device not met before is known by its ID once it's connected.
- Nothing tells devices apart by name.

## How it fits together

- `NetworkNearbyService` finds devices and holds one `PeerLink` per device. `PeerChannel` reads and writes `PeerMessage`s and uploads on the QUIC connection.
- The device that asks opens the control stream and says hello. Texts keep their order there; every upload gets a stream of its own. It's the request the HTTPS server gets, and `HTTPConnectionHandler` answers both (`UploadConnection`), so storing, checking and resuming exist once.
- A wrong key is refused right after the connection is made, not during the handshake: refusing it there makes the system retry on every interface without saying so.
- If two devices ask each other at once, both keep the connection opened by the one with the higher ID, and nobody sees a request.
- `HTTPFileTransferServer` serves HTTPS with the same key. The uploading side compares it with the one proved on the connection. The expected key is stored in the upload task, because the system can start the app in the background just to ask about it.

- Before iOS 26.4 the system stops the app when a stream is released after its connection ended. `PeerChannel.using` and `letGo` avoid that. So after a change to the connection, also run the connection tests on an iOS 26.0 simulator, once with `-test-iterations 3`: they can't fail on the version CI uses.

If background uploads turn out to fail on real devices because of that question, the way out is to encrypt the file contents with a key sent over the connection, and upload over HTTP.

## Files without encryption

With Encrypt Files off (the default since 2026-12-29), the server also listens on a second port without TLS. It isn't announced on the network: connected devices get the port in `plainUploads`, before their token. A sender uses it only when its own setting is off as well, so one device that wants encryption is enough, and older versions never use it.

The token never goes over that port. Each request carries an `X-FT-Proof` instead: a keyed hash of its headers and length, which cover the checksums. So others on the network can read the files, but can't change them unnoticed or upload anything. The receiver's answers aren't signed: someone who can change traffic could make a sender believe a file arrived.

Measured on a Mac over loopback, one connection with the same checksum work (1 GB, four alternating rounds): 1,120 to 1,180 MB/s with TLS, 1,760 without. Both are far above what Wi-Fi carries, so a slow transfer probably has another reason. Not measured between real devices.

## What the test program showed

Two separate programs on one Mac, over QUIC with both identities checked:

- Found, connected and accepted in under 0.1 s once both were running.
- A 500 MB file arrived intact, and a text sent meanwhile was answered in 11 ms. (Speed says nothing about Wi-Fi: both ends were the same machine.)
- A device that declines, and one with the wrong key, don't get in. After a refused key the system keeps retrying on every interface without reporting a failure, so the app must cancel the attempt and set its own time limit.
- The Mac's firewall silently holds incoming connections until its prompt is answered. A hang on a Mac may be just that.

## Real-device checks

See [testing/two-iphones-and-a-mac.md](testing/two-iphones-and-a-mac.md). Also measure browsing while sending: Apple warns that a running search slows peer-to-peer Wi-Fi and says to stop it before connecting, while [another project](https://github.com/realitydeslab/netcode-transport-network-framework) reports that stopping too early prevents the connection.
