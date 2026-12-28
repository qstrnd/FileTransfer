# Versions of the protocol

Two devices rarely update on the same day, so an app has to talk to older and newer ones. When it can't, both devices say which of them needs an update.

## How it works

Each side introduces itself when a connection opens (`PeerIntroduction`, in `hello` and `accepted`): its `version`, the oldest version it still talks to (`minimumVersion`), and what it can do (`abilities`). `PeerIntroduction.compatibility(with:)` compares the two. The asked device does so before it shows a request, and answers `incompatible` with its own introduction. So the asking one can work out the same result. It also compares when it gets `accepted`, because apps from before the check accept anyone. A missing `minimumVersion` means the device talks to all.

## What to change when

| Change | Do |
|---|---|
| A new message, JSON key or upload header that older apps can skip | Nothing: unknown ones are skipped. A new key must be optional |
| Something new that only works if the other side knows it | Add a `PeerAbility`, and use it only when the other device `has` it |
| A change an ability can't express, while this app still handles older ones | Raise `currentVersion`, and look at the other side's `version` |
| The app no longer handles an older version | Raise `oldestSupportedVersion` to the oldest it does. Everyone below it has to update, so this is the last resort |

`oldestSupportedVersion` is never higher than `currentVersion`.

`FrozenProtocolTests` has the messages and upload headers of version 2 written down. When one fails, the change breaks apps people have. Make the change in one of the ways above; the written-down text goes only when `oldestSupportedVersion` is above 2.

## What can never change

These carry the check itself. A device that doesn't get this far can't say why:

- the ALPN `filetransfer/2` (`PeerChannel`). The number in it is not the protocol version
- the Bonjour type `_ft-nearby._udp`, under which devices find each other, and what its entries look like (`DeviceAnnouncement` and the name)
- the shape of `hello`, `accepted` and `incompatible`: the length in front, the JSON keys and their types. New optional keys are fine
- how a device proves its key, because an introduction without one isn't read

The Bonjour type `_ftdata._tcp` stays as well. It carries no introduction, only finds the upload server: with another one, older apps would send everything over the connection and lose uploads in the background.
