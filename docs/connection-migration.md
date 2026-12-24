# Moving off Multipeer Connectivity

Status: planned, not built. Proven in a throwaway program on one Mac (2026-12-24); peer-to-peer Wi-Fi between real devices is untested.

## Why

Xcode 27 deprecates all of Multipeer Connectivity ("Use Network Framework instead"). It still works, but it won't get fixes, and it has cost us crashes and dropped Mac ↔ iPhone connections. Apple's guide is [TN3213](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework).

Two gaps close along the way:

- **Files on the same Wi-Fi are sent unencrypted.** They go over plain `http://` (`PeerEndpoint.baseURL`), and so does the upload token. Only text and control messages use Multipeer's encryption.
- **A device's identity isn't proven.** A modified app could announce a known device's ID and be let in without a request (see "Multipeer identity" in TODO.md).

No version is on the App Store yet, so there are no public users to keep compatible with.

## Target

| Job | Today | After |
|---|---|---|
| Finding devices | Multipeer browser and advertiser | Bonjour through `NetworkBrowser` / `NetworkListener`, with peer-to-peer Wi-Fi on |
| Asking to connect, text, pings | `MCSession`, one per device | One QUIC connection per device |
| Files on the same Wi-Fi | HTTP upload, unencrypted | The same upload over HTTPS |
| Files without a shared Wi-Fi | `MCSession.sendResource` | A QUIC stream per file |
| Proof of identity | None | A key per device, checked on every connection |

HTTP uploads stay because a background `URLSession` is what lets a transfer continue while the app is suspended. A QUIC connection stops then.

Not chosen: Wi-Fi Aware (needs its own pairing step, and doesn't cover the Mac app), and third-party libraries (Apple's framework covers it).

## Identity

- On first launch the app makes a P-256 key, keeps it in the Keychain, and wraps it in a self-signed certificate. No library is needed: about 40 lines, and `SecIdentityCreate` is public from iOS 11.2.
- Both sides must present their certificate. The key's fingerprint is saved when the user first accepts a device; from then on that device connects without a request only if the fingerprint matches.
- Devices accepted before the change have no saved key, so they ask once more.
- The device ID is still announced over Bonjour, as today, as a hint for whom to call. It no longer grants anything.

## Steps

Each is its own pull request. Multipeer stays the default until step 5.

1. **Make room.** `HybridNearbyService`, `HTTPTransferSendCoordinator` and `TransferTransport` name Multipeer directly; put a gate there. Key peers by device ID instead of display name (`Peer.id`), so two devices with the same name no longer collide. Nothing visible changes.
2. **Identity and messages.** The key, the certificate, and a versioned message format: hello, accept, decline, cancel, text, ping, abandon, upload token. Unit tests only.
3. **The new connection**, behind `TransferFeatureFlags.networkConnections` (off). Two real instances talk to each other in tests, then two simulators run the full flow.
4. **Encrypt uploads.** HTTPS with the same identity. To prove first: a background upload has to accept our own certificate while the app is suspended. If it can't, encrypt the file contents with a key sent over the QUIC connection instead.
5. **Real devices.** A TestFlight build with the flag on, checked with the list below.
6. **Remove Multipeer**: the service, `PeerRegistry`, and `_ft-demo` from `Info.plist`.

## What the test program showed

Two separate programs on one Mac, over QUIC with both identities checked:

- Found, connected and accepted in under 0.1 s once both were running.
- A 500 MB file arrived intact, and a text sent meanwhile was answered in 11 ms. (Speed says nothing about Wi-Fi: both ends were the same machine.)
- A device that declines, and one with the wrong key, don't get in. After a refused key the system keeps retrying on every interface without reporting a failure, so the app must cancel the attempt and set its own time limit.
- The Mac's firewall silently holds incoming connections until its prompt is answered. A hang on a Mac may be just that.

## Real-device checks

- Two iPhones with Wi-Fi on but no shared network, then with one on mobile data. This is what Multipeer does today and simulators can't show.
- iPhone ↔ Mac, both directions, with a file over 1 GB. Mac transfers have failed before.
- Three devices: disconnect one, the others stay.
- Lock the sender mid-transfer; walk out of range and back; decline; cancel.
- Browsing while sending. Apple warns that a running search slows peer-to-peer Wi-Fi and says to stop it before connecting, while [another project](https://github.com/realitydeslab/netcode-transport-network-framework) reports that stopping too early prevents the connection. Measure both.
