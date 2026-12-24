import Foundation
import Testing
import UIKit
@testable import FileTransfer

@MainActor
struct HistoryCellTests {
    private func record(_ type: TransferType, detail: String? = nil, files: [String] = []) -> TransferRecord {
        TransferRecord(
            peers: [Peer(displayName: "🦊 Fox")], date: .now, direction: .received, type: type, detail: detail,
            attachmentURLs: files.map { URL(fileURLWithPath: "/tmp/\($0)") }, fileBytes: 1_000
        )
    }

    /// The size the list gives the cell, by the same call the list makes.
    private func height(of cell: UICollectionViewCell) -> CGFloat {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        attributes.frame = CGRect(x: 0, y: 0, width: 402, height: 200)
        return cell.preferredLayoutAttributesFitting(attributes).frame.height
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @Test func moreShowsTheWholeText() throws {
        let cell = HistoryTextCell(frame: CGRect(x: 0, y: 0, width: 402, height: 200))
        cell.configure(with: record(.text, detail: String(repeating: "A long message. ", count: 30)))
        let collapsed = height(of: cell)
        var resizes = 0
        cell.onSizeChange = { resizes += 1 }

        let more = try #require(descendants(of: cell).compactMap { $0 as? UIButton }.first { $0.configuration?.title == "more" })
        #expect(!more.isHidden)
        more.sendActions(for: .primaryActionTriggered)

        #expect(resizes == 1)
        #expect(height(of: cell) > collapsed + 50)
    }

    @Test func theBubbleIsAsWideAsItsText() throws {
        func bubbleWidth(_ text: String) throws -> CGFloat {
            let cell = HistoryTextCell(frame: CGRect(x: 0, y: 0, width: 402, height: 200))
            cell.configure(with: record(.text, detail: text))
            _ = height(of: cell)
            cell.layoutIfNeeded()
            let text = try #require(descendants(of: cell).first { $0 is UITextView })
            return try #require(text.superview?.superview).frame.width
        }
        let short = try bubbleWidth("Hi")
        let medium = try bubbleWidth("See you at eight")
        let long = try bubbleWidth(String(repeating: "A long message. ", count: 30))
        #expect(short < 60)
        #expect(short < medium && medium < long)
        #expect(long > 300)
    }

    @Test func filesAreNamedAndPhotosCounted() {
        #expect(HistoryMosaicCell.title(for: record(.file, files: ["a.pdf"])) == "a.pdf")
        let two = HistoryMosaicCell.title(for: record(.file, files: ["a.pdf", "b.key"]))
        #expect(two.contains("a.pdf") && two.contains("b.key"))
        let many = HistoryMosaicCell.title(for: record(.file, files: ["a.pdf", "b.key", "c.zip", "d.txt"]))
        #expect(many.contains("a.pdf") && many.contains("3"))
        #expect(HistoryMosaicCell.title(for: record(.photo, files: ["1.jpg", "2.jpg", "3.jpg"])).contains("3"))
    }

    /// Ten items: three tiles for themselves, and the fourth stands for seven.
    @Test func theLastTileStandsForEverythingHidden() {
        let mosaic = HistoryMosaicView()
        mosaic.show((0..<10).map { URL(fileURLWithPath: "/tmp/\($0).jpg") }, as: .photo, using: NoThumbnails())
        #expect(mosaic.subviews.count == 4)
        #expect(mosaic.subviews.last?.tag == 3)
        #expect(mosaic.subviews.last?.accessibilityLabel?.contains("7") == true)
        #expect(mosaic.subviews.first?.accessibilityLabel == "0.jpg")
    }
}

nonisolated private struct NoThumbnails: HistoryThumbnailGate {
    func thumbnail(for url: URL) async -> Data? { nil }
    func prefetch(_ urls: [URL]) {}
}
