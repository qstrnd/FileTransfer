import Testing
import UIKit
@testable import FileTransfer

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

    private func viewer(_ names: [String], at index: Int = 0, showsGrid: Bool = false) -> HistoryViewerController {
        let viewer = HistoryViewerController(
            urls: names.map { URL(fileURLWithPath: "/tmp/\($0)") }, index: index, showsGrid: showsGrid,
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
}
