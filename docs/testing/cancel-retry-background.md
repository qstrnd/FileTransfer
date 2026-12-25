# Testing Cancel, Retry and background transfers

How to check, on two devices, what unit tests can't: that Cancel, Retry and background transfers work between two real app instances. Roadmap items 2 and 3 shipped with unit tests only; run this before relying on them, and record the result in TODO.md.

## Setup

You need two devices, called **Sender** and **Receiver** below.

- **Simulators** cover the app logic. They share the Mac's network, so they can't show Wi-Fi or local-network permission problems.
- **Real iPhones** are what matters most for background transfers. The flag was switched off in July 2026 without a recorded reason, and no one had tried two real phones with it on. Do at least tests 1–3 on real devices.

Steps:

1. Build the `FileTransfer` scheme from `main` (or the branch under test) and install it on both devices. Check that `backgroundTransferAndLiveActivity` is `true` in `Core/Domain/TransferFeatureFlags.swift`.
2. On simulators, add a large test file to the Sender, so a transfer takes long enough to interrupt:
   - Photos: `xcrun simctl addmedia <sender-udid> big.mov` (a video of 300 MB or more).
   - Files: drag a large file onto the simulator window. It lands in the Files app.
   - Make a file of any size with `mkfile -n 500m big.bin`.
3. Open the app on both devices, tap the Receiver's bubble on the Sender, and accept on the Receiver.
4. To watch what happens, stream the app's log on each device:
   ```bash
   xcrun simctl spawn <udid> log stream --predicate 'subsystem == "com.qstrnd.FileTransfer"' --level info
   ```
   On a real device, use Console.app and filter by the subsystem `com.qstrnd.FileTransfer`. Useful categories:
   - `HTTPTransfer`: batches, retries, fallback, "cancelling …".
   - `UploadClient`: each upload starting and finishing.
   - `HybridTransfer`: "stop deferred", "deferred stop completing".
   - `Nearby`: finding, connecting and the direct file path.

Send over HTTPS, the normal path, by connecting the devices first and waiting a few seconds before sending. The upload token travels over the connection, and until it arrives files go over the connection too. The log line `route … → http` confirms HTTP.

## 1. Sender goes to the background

1. On the Sender, send the large file.
2. When the progress bar passes about 10%, go to the Home Screen on the Sender. Leave the Receiver in the app.
3. Expected:
   - The Sender shows a Live Activity on the Lock Screen (and in the Dynamic Island on supported iPhones) with the progress going up.
   - The Receiver's toast keeps counting, and the received alert appears when the transfer finishes.
   - The Receiver does **not** show the Sender as disconnected while the file is arriving.
4. Open the app on the Sender again. The alert says "Sent!", or is gone if it already finished. The transfer is in history.
5. Repeat with the Sender locked instead of on the Home Screen.

## 2. Receiver goes to the background

1. On the Sender, send the large file.
2. When it passes about 10%, go to the Home Screen on the **Receiver**.
3. Come back within about 20 seconds. Expected: the transfer finishes normally. The Receiver's toast shows "Keep the app open" the whole time.
4. Repeat, but stay away for over a minute. Expected:
   - The Receiver is suspended, and the Sender's upload fails after its retries. The Sender shows "Failed to send 1 items" with Close, plus Retry while the Receiver still counts as connected.
   - When the Receiver comes back, its "receiving" toast doesn't stay forever. It goes away within about 2 minutes with "<Sender> stopped sending", or sooner if the Sender's "abandoned" message got through.

## 3. Cancel

1. Send the large file and tap **Cancel** halfway.
2. Expected on the Sender:
   - The alert closes and the device stays connected.
   - The log shows `cancelling …`, and no further `upload start` lines for that item.
   - The send isn't in history. If you sent to two devices and one had already received everything, the record stays.
3. Expected on the Receiver:
   - Within a second or two, the receiving toast is replaced by "<Sender> stopped sending".
   - Nothing half-received appears in history or in an alert.
4. Send again right away. It works normally. Cancel must not leave either side stuck.

## 4. Retry

1. Start a send to the Receiver, then make it fail. Either force-quit the app on the Receiver mid-transfer, or turn its Wi-Fi off on a real device.
2. Expected on the Sender:
   - "Failed to send N items". The alert stays open; it doesn't close by itself.
   - Close is shown. Retry is shown only while the Receiver is still connected. After a force-quit, it disappears once the disconnect is noticed.
3. Reopen the app on the Receiver and reconnect. On the Sender, Retry needs a fresh failure to a connected device, so do this:
   1. Send to two devices.
   2. Make one of them fail by going to its Home Screen for over a minute.
   3. Bring it back and reconnect while the failed alert is still open.
   4. Tap **Retry**.
4. Expected: only the failed device receives the batch again, in full. The other doesn't receive a second copy. History has one record, not two.

## 5. Live Activity (receiving side)

1. Send several photos, so the transfer has a few items.
2. Lock the Receiver right after it starts. Locking for only a few seconds keeps it within the time iOS allows.
3. Expected: a "Receiving" Live Activity shows the item count and ends as finished. If the Sender cancels, it ends as failed and doesn't stay on the Lock Screen.

## Recording the result

Note in TODO.md, under "Needs real devices":
- the date;
- which devices or simulators were used;
- which tests passed;
- anything that broke, with the log lines around it.

If background transfers misbehave on real devices, set `backgroundTransferAndLiveActivity` to `false`. The app then falls back to "keep the app open" and the 5-second grace period. Cancel and Retry work either way.
