# CoreNetworking

A small HTTP server on Apple's Network framework, device certificates and local address lookups. Depends on CoreUtilities.

| Type | What it does |
|---|---|
| `HTTPServerConnection` | One connection to an HTTP/1.1 server: reads requests, streams bodies, answers with data, files, ranges or a ZIP. |
| `HTTPRequestHead` | Parses the head of a request. |
| `DeviceCertificate` | A private key kept in the Keychain, with a self-signed certificate for TLS. Devices recognise each other by the key's fingerprint. |
| `LocalAddress`, `InterfaceAddresses` | The address other devices on the same Wi-Fi or hotspot can reach. |
| `NetworkNameLookup` | What the local network calls the device at an address. |
| `BackgroundSessionCompletionStore` | Holds the completion handler of a background `URLSession` until its events are handled. |

```swift
let me = DeviceCertificate.load(service: "com.example.app.identity", name: "Example")
```

Run the tests with `swift test`; no simulator needed.
