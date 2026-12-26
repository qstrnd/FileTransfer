@testable import FileTransfer
import Foundation
@testable import HowItWorksFeature
import Testing

struct StoryPlaybackTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test func chaptersFollowOneAnother() {
        for step in StoryStep.allCases {
            #expect(step.start < step.end)
            #expect((step.start...step.end).contains(step.still))
            if let next = step.next { #expect(step.end == next.start) }
        }
    }

    @Test func playsThenRestsThenPlaysAgain() {
        let playback = StoryPlayback(now: start)
        let length = StoryStep.find.end
        #expect(playback.frame(at: start).time == 0)
        #expect(playback.frame(at: after(2)).time == 2)
        #expect(playback.frame(at: after(length + 1)).time == length)
        #expect(playback.frame(at: after(length + 1)).opacity == 1)
        let again = playback.frame(at: after(length + StoryPlayback.rest + 1))
        #expect(abs(again.time - 1) < 0.0001)
    }

    @Test func fadesOnlyAroundTheCut() {
        let playback = StoryPlayback(now: start)
        let cycle = StoryStep.find.end + StoryPlayback.rest
        #expect(playback.frame(at: start).opacity == 1)
        #expect(playback.frame(at: after(cycle - 0.01)).opacity < 0.1)
        #expect(playback.frame(at: after(cycle + 0.01)).opacity < 0.1)
        #expect(playback.frame(at: after(cycle + 1)).opacity == 1)
    }

    /// Forward and back look the same: the scene never runs through the rest.
    @Test(arguments: [true, false])
    func movingFadesTheSceneOutAndTheNewOneIn(forward: Bool) {
        var playback = StoryPlayback(step: .connect, now: start)
        let moved = forward ? playback.advance(now: after(2)) : playback.goBack(now: after(2))
        #expect(moved)
        let target: StoryStep = forward ? .send : .find
        #expect(playback.step == target)
        let fade = StoryPlayback.fade
        #expect(playback.frame(at: after(2)) == .init(time: StoryStep.connect.start + 2, opacity: 1))
        let halfOut = playback.frame(at: after(2 + fade / 2))
        #expect(halfOut.time == StoryStep.connect.start + 2)
        #expect(abs(halfOut.opacity - 0.5) < 0.001)
        let halfIn = playback.frame(at: after(2 + fade * 1.5))
        #expect(abs(halfIn.time - target.start - fade / 2) < 0.001)
        #expect(abs(halfIn.opacity - 0.5) < 0.001)
        #expect(playback.frame(at: after(2 + fade * 2.1)).opacity == 1)
    }

    /// Continue tapped twice in a row neither jumps nor flashes.
    @Test func movingAgainDuringTheFadeGoesOnFadingOut() {
        var playback = StoryPlayback(now: start)
        _ = playback.advance(now: after(2))
        let between = after(2 + StoryPlayback.fade / 3)
        let before = playback.frame(at: between)
        _ = playback.advance(now: between)
        #expect(playback.step == .send)
        #expect(playback.frame(at: between) == before)
        #expect(playback.frame(at: after(2 + StoryPlayback.fade * 0.9)).opacity < 0.2)
    }

    @Test func stopsAtBothEnds() {
        var first = StoryPlayback(now: start)
        let firstMoved = first.goBack(now: start)
        #expect(!firstMoved)
        var last = StoryPlayback(step: .browser, now: start)
        let lastMoved = last.advance(now: start)
        #expect(!lastMoved)
        #expect(last.step == .browser)
    }
}

struct StoryPoseTests {
    /// Reduce Motion shows only these four frames, so each must tell its
    /// chapter alone.
    @Test func stillsShowWhatTheChapterIsAbout() throws {
        let find = StoryPose(at: StoryStep.find.still)
        #expect(find.mine.bubbles[.iPhone]?.layer.opacity == 1)
        #expect(find.other.bubbles[.me]?.layer.opacity == 1)
        #expect(find.mine.bubbles[.iPhone]?.connected == 0)

        let connect = StoryPose(at: StoryStep.connect.still)
        #expect(connect.request.opacity == 1)
        #expect(connect.tap.opacity > 0.9)

        let send = StoryPose(at: StoryStep.send.still)
        #expect(send.receivedPhoto.opacity == 1)
        #expect(send.receivedFile.opacity == 1)
        #expect(send.receivedText.opacity == 1)

        let browser = StoryPose(at: StoryStep.browser.still)
        #expect(browser.mine.bubbles[.android]?.layer.opacity == 1)
        #expect(browser.mine.bubbles[.pc]?.layer.opacity == 1)
        #expect(browser.mine.bubbles[.iPhone]?.layer.opacity == 0)
        #expect(browser.pagePhoto.opacity == 1)
        #expect(browser.other.layer.opacity == 0)
    }

    /// Without an ambient clock the same moment is always the same picture.
    @Test func stillsDoNotDependOnTheClock() {
        for step in StoryStep.allCases {
            #expect(StoryPose(at: step.still) == StoryPose(at: step.still))
            #expect(StoryPose(at: step.still).waves.allSatisfy { $0.opacity == 0 })
        }
    }

    @Test func everyValueStaysDrawable() {
        for tick in 0...600 {
            let time = Double(tick) / 20
            let pose = StoryPose(at: time, ambient: time)
            let layers = [pose.mine.layer, pose.other.layer, pose.android, pose.request, pose.page, pose.tap]
                + pose.waves + pose.mine.rings + Array(pose.flying.values)
                + pose.mine.bubbles.values.map(\.layer) + pose.other.bubbles.values.map(\.layer)
            for layer in layers {
                #expect((0...1).contains(layer.opacity), "opacity at \(time)")
                #expect(layer.scale > 0 && layer.scale < 3, "scale at \(time)")
            }
        }
    }
}
