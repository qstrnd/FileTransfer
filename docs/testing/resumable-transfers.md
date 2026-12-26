# Testing interrupted transfers on two devices

Automated tests (`ResumableTransferTests`) run two complete transfer stacks on
one machine and close either side midway. What they can't cover is real Wi-Fi,
and what iOS does with an app in the background. Both devices need this version.

Use a video of 1 GB or more, so there's time to interrupt it.

| # | Do this | Expect |
|---|---|---|
| 1 | Send the video. Turn off Wi-Fi and Bluetooth on the receiver at about a third, and on again after 20 seconds. | The sender says "Paused", then goes on from a third. The video arrives and plays. |
| 2 | Swipe the receiving app away midway, then open it and connect. | As above. |
| 3 | Swipe the sending app away midway, then open it and connect. | The sending capsule comes back by itself, about where it was. |
| 4 | Lock the sender midway for 5 minutes. | iOS shows its progress on the Lock Screen and the transfer goes on. If iOS stops it, it continues on unlocking. |
| 5 | Lock the receiver midway for 5 minutes. | As above. |
| 6 | Leave both apps open and don't touch them. | Neither screen turns off before the transfer is done. |
| 7 | Disconnect the receiver midway and tap Cancel on the sender. Connect again. | Nothing more arrives. |
| 8 | Send from two devices to a third at once. | Both arrive, one alert after the other. |
| 9 | Send from an iPhone to a Mac and back at the same time. | Both arrive. |

To run the 5 GB test again (needs 15 GB of free space):

```bash
TEST_RUNNER_FT_LARGE_FILE_MB=5120 xcodebuild test -project FileTransfer.xcodeproj -scheme UnitTests \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData \
  -only-testing:FileTransferTests/ResumableTransferTests CODE_SIGNING_ALLOWED=NO
```
