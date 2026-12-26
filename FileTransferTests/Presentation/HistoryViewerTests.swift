@testable import Domain
@testable import FileTransfer
import Testing
@testable import TransferFeature
import UIKit

/// The frame around an open history item. Quick Look itself is off here: its
/// process draws and handles touches out of a test's reach.
@MainActor
struct HistoryViewerTests {
    private struct NoThumbnails: HistoryThumbnailGate {
        func thumbnail(for url: URL) async -> Data? { nil }
        func prefetch(_ urls: [URL]) {}
    }

    private final class SavingSpy: MediaSavingGate {
        func saveToGallery(_ items: [ReceivedMediaItem]) async -> Bool { true }
        func saveToFiles(_ items: [ReceivedMediaItem]) {}
        func share(_ items: [ReceivedMediaItem]) {}
    }

    private func viewer(
        _ names: [String], at index: Int = 0, firstImage: UIImage? = nil, showsGrid: Bool = false
    ) -> HistoryViewerController {
        let viewer = HistoryViewerController(
            urls: names.map { URL(fileURLWithPath: "/tmp/\($0)") }, index: index, firstImage: firstImage, showsGrid: showsGrid,
            gate: NoThumbnails(), saving: SavingSpy(), showsLivePreview: false
        )
        viewer.loadViewIfNeeded()
        return viewer
    }

    private func menuTitles(_ viewer: HistoryViewerController) -> [String] {
        viewer.navigationItem.rightBarButtonItems?.first?.menu?.children.map(\.title) ?? []
    }

    @Test func namesTheOpenItemAndItsPlace() {
        let viewer = viewer(["a.jpg", "b.pdf", "c.mov"], at: 1)
        #expect(viewer.navigationItem.title == "b.pdf")
        #expect(viewer.navigationItem.subtitle == "2 of 3")
        viewer.open(2)
        #expect(viewer.index == 2)
        #expect(viewer.navigationItem.title == "c.mov")
        #expect(viewer.navigationItem.subtitle == "3 of 3")
    }

    @Test func aSingleItemHasNoCountAndNoGridButton() {
        let viewer = viewer(["a.jpg"])
        #expect(viewer.navigationItem.subtitle == nil)
        #expect(viewer.navigationItem.rightBarButtonItems?.count == 1)
    }

    @Test func choosingFromTheGridClosesIt() {
        let viewer = viewer(["a.jpg", "b.jpg"], showsGrid: true)
        #expect(viewer.navigationItem.title == "2 items")
        viewer.open(1)
        #expect(viewer.navigationItem.title == "b.jpg")
        // The open item again: only the grid closes.
        viewer.showGrid(true)
        viewer.open(1)
        #expect(viewer.navigationItem.title == "b.jpg")
    }

    private func picture(_ width: CGFloat, by height: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { _ in }
    }

    /// Where Quick Look draws it, or the picture jumps once that has loaded.
    @Test(arguments: [CGSize(width: 90, height: 160), CGSize(width: 40, height: 160), CGSize(width: 160, height: 90)])
    func aPictureStartsAsLargeAsFitsTheWholeScreen(size: CGSize) {
        let viewer = viewer(["a.jpg", "b.jpg"], firstImage: picture(size.width, by: size.height))
        viewer.additionalSafeAreaInsets = UIEdgeInsets(top: 100, left: 0, bottom: 30, right: 0)
        viewer.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        viewer.view.layoutIfNeeded()
        let frame = viewer.placeholder.frame
        #expect(abs(frame.midX - 200) < 1 && abs(frame.midY - 400) < 1)
        #expect(abs(frame.width - 400) < 1 || abs(frame.height - 800) < 1)
        #expect(frame.width < 401 && frame.height < 801)
    }

    @Test func onlyVideosAndSoundsHaveAPlayButton() {
        let viewer = viewer(["a.jpg", "b.mov", "c.m4a", "d.pdf"])
        let shows = (0..<4).map { index in
            viewer.open(index)
            return !viewer.playButton.isHidden
        }
        #expect(shows == [false, true, true, false])
    }

    @Test func onlyPhotosAndVideosCanGoToTheGallery() {
        #expect(menuTitles(viewer(["a.heic"])) == ["Share", "Save to Gallery", "Save to Files"])
        #expect(menuTitles(viewer(["a.mov"])) == ["Share", "Save to Gallery", "Save to Files"])
        #expect(menuTitles(viewer(["a.pdf"])) == ["Share", "Save to Files"])
    }

    // MARK: - Photos and videos

    private func zoomingPicture(_ size: CGSize = CGSize(width: 400, height: 300)) -> ZoomingPicture {
        let picture = ZoomingPicture(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        picture.image = self.picture(size.width, by: size.height)
        picture.layoutIfNeeded()
        return picture
    }

    @Test func aDoubleTapZoomsInWhereItWasAndBackOut() {
        let picture = zoomingPicture()
        #expect(picture.imageView.frame == CGRect(x: 0, y: 250, width: 400, height: 300))
        picture.toggleZoom(at: CGPoint(x: 300, y: 150), animated: false)
        picture.layoutIfNeeded()
        #expect(picture.isZoomedIn)
        // The tapped point is in the middle now.
        let middle = picture.convert(CGPoint(x: 300, y: 150), from: picture.imageView)
        #expect(abs(middle.x - picture.bounds.midX) < 2 && abs(middle.y - picture.bounds.midY) < 2)
        picture.toggleZoom(at: .zero, animated: false)
        picture.layoutIfNeeded()
        #expect(!picture.isZoomedIn)
        #expect(abs(picture.imageView.frame.midY - 400) < 1)
    }

    @Test func aSharperPictureKeepsTheZoom() {
        let picture = zoomingPicture()
        picture.toggleZoom(at: CGPoint(x: 200, y: 150), animated: false)
        let scale = picture.zoomScale
        picture.image = self.picture(4000, by: 3000)
        picture.layoutIfNeeded()
        #expect(picture.zoomScale == scale)
        #expect(abs(picture.imageView.bounds.width - 400) < 1)
    }

    @Test func aVideoDoesNotZoom() {
        let picture = zoomingPicture()
        picture.canZoom = false
        picture.toggleZoom(at: .zero, animated: false)
        #expect(!picture.isZoomedIn)
    }

    @Test func aTapHidesEverythingAroundThePicture() {
        let viewer = viewer(["a.jpg", "c.mov"], at: 1)
        let screen = UINavigationController(rootViewController: viewer)
        viewer.setHidesControls(true, animated: false)
        #expect(screen.isNavigationBarHidden && viewer.playButton.alpha == 0 && viewer.prefersStatusBarHidden)
        viewer.setHidesControls(false, animated: false)
        #expect(!screen.isNavigationBarHidden && viewer.playButton.alpha == 1 && !viewer.prefersStatusBarHidden)
    }

    @Test(arguments: [
        ("a.jpg", true), ("a.HEIC", true), ("a.dng", true), ("a.mov", true),
        ("a.svg", false), ("a.tiff", false), ("a.pdf", false), ("a.mp3", false), ("a", false),
    ])
    func onlyPhotosAndVideosGetPagesOfTheirOwn(name: String, isShown: Bool) {
        #expect(HistoryPicturePage.canShow(URL(fileURLWithPath: "/tmp/\(name)")) == isShown)
    }
}
