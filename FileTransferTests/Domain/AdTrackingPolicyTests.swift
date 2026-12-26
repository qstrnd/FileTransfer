@testable import AdsFeature
@testable import FileTransfer
import Testing

struct AdTrackingPolicyTests {
    @Test(arguments: [nil, 0])
    func asksWhereNoConsentFormIsNeeded(gdprApplies: Int?) {
        #expect(AdTrackingPolicy.asksForTracking(gdprApplies: gdprApplies, purposeConsents: nil))
    }

    @Test(arguments: [("11110000000", true), ("1111", true), ("00000000000", false), ("11100000000", false), ("111", false), ("", false)])
    func followsTheConsentForm(purposes: String, asks: Bool) {
        #expect(AdTrackingPolicy.asksForTracking(gdprApplies: 1, purposeConsents: purposes) == asks)
    }

    @Test func anUnansweredFormMeansNoPrompt() {
        #expect(AdTrackingPolicy.asksForTracking(gdprApplies: 1, purposeConsents: nil) == false)
    }
}
