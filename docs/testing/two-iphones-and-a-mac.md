# Testing the connection on two iPhones and a Mac

Automated tests run complete transfer stacks on one machine, over real
connections, and break them on purpose. What they can't show is real Wi-Fi, two
iPhones without a network, and what iOS does in the background. Every device
needs the same version: older ones don't see this one.

Use a video of 1 GB or more where one is mentioned.

| # | Do this | Expect |
|---|---|---|
| 1 | Open the app on all three. Connect each to the others. | Every device shows the other two once, with the right names. |
| 2 | Close and reopen each app in turn. | They connect again by themselves within seconds. |
| 3 | Change the name on one while connected, and on one while it's away. | The others show the new name, and still know the device. |
| 4 | Send the video from iPhone to Mac and from Mac to iPhone at once. | Both arrive and play. The first bytes arrive within about a second. |
| 5 | Turn off Wi-Fi in Settings on both iPhones, turn it on again without joining a network, then send the video from one to the other. | It arrives over the direct connection. |
| 6 | As 5, and walk out of range midway for 20 seconds. | The sender says "Paused", then goes on where it was. |
| 7 | Start sending on a shared network, then have the receiver leave that network midway, with Wi-Fi still on. | It goes on over the direct connection, where it was. |
| 8 | Use a guest Wi-Fi that keeps devices apart. | Devices find each other directly, and a transfer works. |
| 9 | Lock the sender midway for 5 minutes, on a shared network. | The transfer goes on, or continues on unlocking. |
| 10 | Choose Forget on one device while the other is midway through sending and away. | Nothing more arrives, and the other has to ask again. |
| 11 | Restart an iPhone and send to it before unlocking it. | It isn't there. After unlocking and opening the app, it's the same device as before. |
| 12 | Three devices: disconnect one. | The other two stay connected. |

Interrupting a transfer in more ways is in [resumable-transfers.md](resumable-transfers.md).
