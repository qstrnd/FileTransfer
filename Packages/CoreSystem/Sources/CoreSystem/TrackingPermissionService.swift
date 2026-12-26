// The Mac app has no ads, so it never asks.
#if !targetEnvironment(macCatalyst)
import AppTrackingTransparency
import CoreSystemInterfaces

public final class TrackingPermissionService: TrackingPermissionGate {
    public init() {}

    public var answer: PermissionAnswer { Self.answer(for: ATTrackingManager.trackingAuthorizationStatus) }

    public func ask() async -> PermissionAnswer {
        Self.answer(for: await ATTrackingManager.requestTrackingAuthorization())
    }

    private static func answer(for status: ATTrackingManager.AuthorizationStatus) -> PermissionAnswer {
        switch status {
        case .notDetermined: .notAsked
        case .authorized: .on
        // Restricted: Screen Time or a profile has decided already.
        case .denied, .restricted: .off
        @unknown default: .off
        }
    }
}
#endif
