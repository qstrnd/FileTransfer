@testable import Domain
@testable import FileTransfer
import SnapshotTesting
import Testing
@testable import TransferFeature
import UIKit

/// Every kind of history row, in the real history list. The list is as tall as
/// its rows, so one picture holds them all.
@MainActor
@Suite(
    .serialized,
    .exclusiveScreen,
    .enabled(if: SnapshotDevice.isPinned, "Snapshots run only on the \(SnapshotDevice.name) simulator"),
    .snapshots(record: SnapshotDevice.recordMode)
)
struct HistorySnapshotTests {
    enum Rows: String, CaseIterable, Sendable { case messages, photos, documents }

    @Test(arguments: Rows.allCases)
    func light(_ rows: Rows) async throws { try await assertRows(rows, style: .light) }

    @Test(arguments: Rows.allCases)
    func dark(_ rows: Rows) async throws { try await assertRows(rows, style: .dark) }

    @Test(arguments: [Rows.photos, .messages])
    func rightToLeft(_ rows: Rows) async throws { try await assertRows(rows, style: .light, rightToLeft: true) }

    /// An iPad's column: the mosaic stops growing.
    @Test func wide() async throws { try await assertRows(.photos, style: .light, width: 700) }

    /// A phone's column in landscape: the labels stay whole in small tiles.
    @Test func narrow() async throws { try await assertRows(.documents, style: .light, width: 340) }

    // MARK: - Rows

    private static let fox = Peer(displayName: "🦊 Clever Fox")
    private static let dolphin = Peer(displayName: "🐬 Swift Dolphin")
    private static let owl = Peer(displayName: "🦉 Wise Owl")

    private static func records(_ rows: Rows) -> [TransferRecord] {
        let folder = ScenarioFiles.folder("history-rows")
        var records: [TransferRecord] = []
        func add(_ peers: [Peer], _ direction: TransferDirection, _ type: TransferType, _ detail: String?, _ urls: [URL] = []) {
            // Minutes apart, newest first, all "today" (see `assertRows`).
            let date = Date.now.addingTimeInterval(-Double(records.count * 6 + 3) * 60)
            records.append(TransferRecord(
                peers: peers, date: date, direction: direction, type: type, detail: detail,
                attachmentURLs: urls, fileBytes: urls.isEmpty ? nil : Int64(urls.count) * 2_800_000
            ))
        }
        switch rows {
        case .messages:
            add([fox], .received, .text, "Dinner at 8? I'll bring dessert 🍰")
            add([dolphin], .sent, .text, "The train leaves at 9:40 from platform 4, so let's meet at the main entrance at 9:15. "
                + "I have both tickets, and there's a bakery next to the station if you want breakfast first.")
            add([owl], .received, .text, SampleText.link)
            add([fox, dolphin, owl], .sent, .text, "Photos from today are on their way")
            add([dolphin], .sent, .text, "Hi")
            add([fox], .received, .text, "Got them all, thank you! The one at the lake is my favorite")
        case .photos:
            for (index, count) in [1, 2, 3, 4, 10].enumerated() {
                let urls = ScenarioFiles.photos(count, in: folder, startingAt: index * 10 + index)
                add(index == 3 ? [fox, dolphin] : [dolphin], index % 2 == 0 ? .sent : .received, .photo, nil, urls)
            }
        case .documents:
            let names = ["Trip itinerary.pdf", "Quarterly review.key", "Budget.xlsx", "Photos.zip",
                         "Cover letter.pdf", "Notes.txt", "Song.mp3", "Contract.pdf"]
            for (index, count) in [1, 2, 3, 4, 8].enumerated() {
                let urls = names.prefix(count).map { ScenarioFiles.document(named: $0, in: folder) }
                add([owl], index % 2 == 0 ? .received : .sent, .file, nil, urls)
            }
            add([fox], .received, .file, nil, [ScenarioFiles.document(named: "Archive.zip", in: folder)])
        }
        return records
    }

    // MARK: - Rendering

    /// Room for the tallest set of rows. Taller windows aren't drawn: at 3x
    /// they pass the largest picture the simulator can render (8192 pixels).
    private static let windowHeight: CGFloat = 2600

    private func assertRows(
        _ rows: Rows, style: UIUserInterfaceStyle, rightToLeft: Bool = false, width: CGFloat = 402,
        fileID: StaticString = #fileID, filePath: StaticString = #filePath,
        testName: String = #function, line: UInt = #line, column: UInt = #column
    ) async throws {
        let now = Calendar.current.dateComponents([.hour, .minute], from: .now)
        try #require((now.hour ?? 0) * 60 + (now.minute ?? 0) >= 60,
                     "Snapshots can't be compared just after midnight: some rows would be from yesterday")
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "The test host has no window scene"
        )
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }

        let list = TransferCurtainViewController()
        list.thumbnailGate = HistoryThumbnailService()
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        if rightToLeft { window.traitOverrides.layoutDirection = .rightToLeft }
        window.frame = CGRect(x: 0, y: 0, width: width, height: Self.windowHeight)
        window.rootViewController = list
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        list.isPinnedExpanded = true
        list.update(history: Self.records(rows))
        // Thumbnails and layout settle. Counted polls, not a clock.
        for _ in 0..<150 { try? await Task.sleep(for: .milliseconds(20)) }

        let collection = list.collectionView
        let visible = CGRect(origin: .zero, size: CGSize(width: collection.bounds.width, height: collection.contentSize.height))
        try #require(collection.bounds.height >= visible.height, "Not every row fits: \(visible.height)")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        format.opaque = true
        // The whole rect: right to left, the list's own x axis is flipped.
        let origin = collection.convert(collection.bounds, to: window).origin
        var isDrawn = false
        let image = UIGraphicsImageRenderer(bounds: visible, format: format).image { _ in
            isDrawn = window.drawHierarchy(
                in: CGRect(x: -origin.x, y: -origin.y, width: window.bounds.width, height: window.bounds.height),
                afterScreenUpdates: true
            )
        }
        try #require(isDrawn, "The list wasn't drawn: origin \(origin), window \(window.frame)")
        assertSnapshot(
            of: image, as: .image(precision: 0.995, perceptualPrecision: 0.98),
            named: (style == .dark ? "dark" : "light") + (rightToLeft ? "-rtl" : "") + (width == 402 ? "" : width > 402 ? "-wide" : "-narrow"),
            fileID: fileID, file: filePath, testName: rows.rawValue, line: line, column: column
        )
    }
}
