# CoreSystem

What an iPhone, iPad or Mac app often asks of the system, behind protocols. Two products:

- **CoreSystemInterfaces**: only the protocols. Depends on nothing. Import it wherever something is needed.
- **CoreSystem**: the implementations. Import it only where the app is put together. Depends on CoreSystemInterfaces, CoreUtilities and [DeviceKit](https://github.com/devicekit/DeviceKit).

| Protocol | Implementation |
|---|---|
| `HapticsGate` | `HapticFeedbackService` |
| `BackgroundTimeGate` | `BackgroundActivityKeeper`: keeps the app running while work goes on (continued processing, or about 30 seconds without it) |
| `LocalNetworkAccessGate` | `LocalNetworkAccessChecker`: whether the user allowed local network access, which iOS has no API for |
| `NetworkPathMonitoring` | `SystemNetworkPathMonitor` |
| `TrackingPermissionGate` | `TrackingPermissionService` |
| `LinkHandlingGate` | `SystemLinkHandler` |
| none | `ScreenAwakeKeeper`, `DeviceInfo` |

What the app adds to its Info.plist:

- `LocalNetworkAccessChecker(serviceType:)`: the type in `NSBonjourServices`, and `NSLocalNetworkUsageDescription`.
- `BackgroundActivityKeeper(description:)`: the task prefix with `*` in `BGTaskSchedulerPermittedIdentifiers`.
- `TrackingPermissionService`: `NSUserTrackingUsageDescription`.
