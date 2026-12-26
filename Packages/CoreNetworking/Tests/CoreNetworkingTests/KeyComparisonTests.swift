@testable import CoreNetworking
import Foundation
import Testing

struct KeyComparisonTests {
    private let a = Data(repeating: 1, count: 32), b = Data(repeating: 2, count: 32)

    @Test func theCodeHasSixDigitsAndDependsOnEverything() {
        let code = KeyComparison.code(askingKey: "fox", answeringKey: "owl", askingNonce: a, answeringNonce: b)
        #expect(code.count == 6 && code.allSatisfy(\.isNumber))
        #expect(code == KeyComparison.code(askingKey: "fox", answeringKey: "owl", askingNonce: a, answeringNonce: b))
        #expect(code != KeyComparison.code(askingKey: "fox", answeringKey: "cat", askingNonce: a, answeringNonce: b))
        #expect(code != KeyComparison.code(askingKey: "fox", answeringKey: "owl", askingNonce: b, answeringNonce: b))
        #expect(code != KeyComparison.code(askingKey: "fox", answeringKey: "owl", askingNonce: a, answeringNonce: a))
    }

    @Test func aCommitmentFitsOneNumberAndOneKey() {
        let commitment = KeyComparison.commitment(to: a, askingKey: "fox")
        #expect(commitment != KeyComparison.commitment(to: b, askingKey: "fox"))
        #expect(commitment != KeyComparison.commitment(to: a, askingKey: "cat"))
        #expect(KeyComparison.makeNonce() != KeyComparison.makeNonce())
        #expect(KeyComparison.makeNonce().count == KeyComparison.nonceLength)
    }
}
