import CoreGraphics
import Testing
@testable import TransferFeature

struct ToastAnchorTests {
    private func frame(_ anchor: ToastAnchor, _ width: CGFloat, _ height: CGFloat, safeAreaTop: CGFloat, isMac: Bool = false) -> CGRect {
        anchor.frame(in: CGSize(width: width, height: height), safeAreaTop: safeAreaTop, titleBarIsFree: isMac)
    }

    @Test func `on the Mac a toast sits right above the hero, beside the history`() {
        let frame = frame(ToastAnchor(heroTop: CGPoint(x: 490, y: 90)), 1560, 1000, safeAreaTop: 42, isMac: true)
        #expect(frame.midX == 490)
        #expect(frame.minY == 28)
        #expect(frame.minX >= 0)
    }

    @Test func `on iPad it stays below the time`() {
        let frame = frame(ToastAnchor(heroTop: CGPoint(x: 330, y: 72)), 1210, 834, safeAreaTop: 24)
        #expect(frame.midX == 330)
        #expect(frame.minY == 24)
    }

    @Test(arguments: [true, false])
    func `it stays below the sends`(isMac: Bool) {
        let frame = frame(ToastAnchor(topInset: 50, heroTop: CGPoint(x: 330, y: 90)), 1210, 834, safeAreaTop: 24, isMac: isMac)
        #expect(frame.minY == 78)
    }

    @Test func `a hero in the right column keeps the toast inside the window`() {
        let frame = frame(ToastAnchor(heroTop: CGPoint(x: 720, y: 150)), 951, 669, safeAreaTop: 0)
        #expect(frame.midX == 720)
        #expect(frame.maxX == 951)
        #expect(frame.minY == 88)
    }

    @Test func `with one column it's in the middle, below what is at the top`() {
        let frame = frame(ToastAnchor(topInset: 50), 402, 874, safeAreaTop: 62)
        #expect(frame == CGRect(x: 0, y: 112, width: 402, height: 160))
    }

    @Test func `on a phone on its side the sends take no space from a toast`() {
        #expect(frame(ToastAnchor(topInset: 50), 874, 402, safeAreaTop: 0).minY == 0)
    }
}
