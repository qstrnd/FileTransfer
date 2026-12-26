# CoreUtilities

Small, pure helpers for iOS, Mac Catalyst and macOS. Depends on nothing but the system frameworks.

| Type | What it does |
|---|---|
| `ByteRangeSet` | Which bytes of a file are there, and which are missing. Codable, and has a compact text form. |
| `ByteRange` | Reads an HTTP `Range` header. |
| `StreamingSHA256Hasher`, `Checksumming`, `HexCoding` | SHA-256 of large files in pieces, and hex text. |
| `StoredZip` | A ZIP of files, without compression, written while it's being sent. Its size is known in advance. |
| `SafeFileName` | Makes a name received from elsewhere safe to use on disk. |
| `PairingCode`, `AccessToken` | A 4-digit code with a limit on guessing, and unguessable tokens. |
| `SystemProgress` | Feeds a `Progress` the system shows, so it never looks finished too early. |
| `NameGenerator` | Friendly "adjective + animal" names, in 11 languages. |

Run the tests with `swift test`; no simulator needed.
