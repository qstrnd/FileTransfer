# CoreUI

Views and view helpers without any knowledge of an app. Depends on nothing but the system frameworks.

| Type | What it does |
|---|---|
| `PinnedWindow` | Shows a view above everything, sheets included. |
| `ToastCenter`, `ToastPresenting` | A queue of short messages. The app draws them. |
| `CardButtonStyle` | Capsule buttons for glass cards. |
| `EmojiKeyboard`, `EmojiGlyph` | A text field that opens on the emoji keyboard, and an emoji drawn centred. |
| `QRCodeView` | A QR code that cameras can read in dark mode too. |
| `WritingSheet` | A sheet for writing something and sending it, with room for a notice and extras. |
| `WebPageView` | A web page inside the app, with a button to close it. |
| `MosaicLayout` | Frames for a mosaic of up to four pictures. Pure geometry. |
| `FileTypeLabel` | A file's type as a coloured badge. |
| `PreviewRimView`, `PulsingRings`, `TapObserver` | A thin edge around pictures, rings that spread, and taps seen without taking them. |
| `PlaybackSound` | Lets a video the user started be heard in silent mode. |
| `\.freezesMotion` | Environment value: endless animations hold one frame, for screenshots. |

Texts are looked up in the app's own string catalog.
