@testable import FileTransfer
import Testing
@testable import TransferFeature

struct DocumentPlaceholderSymbolTests {
    @Test(arguments: [
        ("zip", "doc.zipper"),
        ("mp3", "waveform"),
        ("mov", "film"),
        ("swift", "chevron.left.forwardslash.chevron.right"),
        ("json", "curlybraces"),
        ("txt", "doc.text"),
        ("pdf", "doc.richtext"),
        ("xlsx", "tablecells"),
    ])
    func knownKinds(ext: String, symbol: String) {
        #expect(DocumentCardView.symbolName(forExtension: ext) == symbol)
    }

    @Test func meaninglessDataFallsBackToGenericDocument() {
        #expect(DocumentCardView.symbolName(forExtension: "") == "doc")
        #expect(DocumentCardView.symbolName(forExtension: "qzx9") == "doc")
    }
}
