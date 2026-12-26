import Foundation

/// Whether to show the system's tracking prompt.
public nonisolated enum AdTrackingPolicy {
    /// Someone who has just refused personalized ads in the consent form isn't
    /// asked the same thing again.
    ///
    /// - Parameter gdprApplies: The consent form's `IABTCF_gdprApplies`, nil
    ///   when it never ran.
    /// - Parameter purposeConsents: Its `IABTCF_PurposeConsents`: one "0" or
    ///   "1" for each purpose, starting with purpose 1.
    public static func asksForTracking(gdprApplies: Int?, purposeConsents: String?) -> Bool {
        guard gdprApplies == 1 else { return true }
        let consents = Array(purposeConsents ?? "")
        // 1 store information, 3 build an ad profile, 4 use it to pick ads.
        return [1, 3, 4].allSatisfy { $0 <= consents.count && consents[$0 - 1] == "1" }
    }
}
