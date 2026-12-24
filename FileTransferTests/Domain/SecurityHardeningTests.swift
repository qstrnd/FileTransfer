import Foundation
import Testing
@testable import FileTransfer

struct SafeFileNameTests {
    @Test(arguments: [
        ("../../Library/Preferences/x.plist", "_.._Library_Preferences_x.plist"),
        ("/etc/passwd", "_etc_passwd"),
        ("..", nil),
        (".hidden", "hidden"),
        ("a\u{0}b\nc.txt", "abc.txt"),
        ("C:\\evil.exe", "C__evil.exe"),
        ("   ", nil),
        ("Report 2026.pdf", "Report 2026.pdf"),
        ("Фото 🦊.heic", "Фото 🦊.heic"),
    ] as [(String, String?)])
    func sanitize(raw: String, expected: String?) {
        #expect(SafeFileName.sanitize(raw) == expected)
    }

    @Test func longNamesKeepTheirExtension() throws {
        let name = try #require(SafeFileName.sanitize(String(repeating: "a", count: 500) + ".pdf"))
        #expect(name.count == SafeFileName.maxLength)
        #expect(name.hasSuffix(".pdf"))
    }

    @Test func extensions() {
        #expect(SafeFileName.sanitizeExtension("HEIC") == "heic")
        #expect(SafeFileName.sanitizeExtension("../x") == "bin")
        #expect(SafeFileName.sanitizeExtension("") == "bin")
        #expect(SafeFileName.sanitizeExtension("verylongextension") == "bin")
    }

    @Test func identifiers() {
        #expect(SafeFileName.isSafeIdentifier("3F2A9C0B1D4E4F5A8B7C6D5E4F3A2B1C"))
        #expect(SafeFileName.isSafeIdentifier(UUID().uuidString))
        #expect(!SafeFileName.isSafeIdentifier("../x"))
        #expect(!SafeFileName.isSafeIdentifier(""))
        #expect(!SafeFileName.isSafeIdentifier("a/b"))
    }
}

struct PeerSuppliedNameTests {
    private func headers(transferID: String = "abc123", ext: String = "jpg",
                         name: String? = nil, total: String = "1") -> [String: String] {
        var h = [
            TransferHTTPHeaders.transferID: transferID,
            TransferHTTPHeaders.payload: "file",
            TransferHTTPHeaders.index: "0",
            TransferHTTPHeaders.total: total,
            TransferHTTPHeaders.ext: ext,
            TransferHTTPHeaders.sha256: String(repeating: "0", count: 64),
            TransferHTTPHeaders.senderID: UUID().uuidString,
            TransferHTTPHeaders.senderNameHex: HexCoding.encode("🦊 Fox"),
        ]
        if let name { h[TransferHTTPHeaders.nameHex] = HexCoding.encode(name) }
        return h
    }

    @Test func httpHeadersStripPathTraversal() throws {
        let decoded = try #require(TransferHTTPHeaders.decode(headers(ext: "../../x", name: "../../evil.txt")))
        #expect(decoded.item.fileName == "_.._evil.txt")
        #expect(decoded.item.fileExtension == "bin")
    }

    @Test func httpHeadersRejectUnsafeTransferIDAndHugeBatches() {
        #expect(TransferHTTPHeaders.decode(headers(transferID: "../x", name: "a.txt")) == nil)
        #expect(TransferHTTPHeaders.decode(headers(name: "a.txt", total: "999999")) == nil)
    }

    @Test func mpcResourceNamesAreSanitized() throws {
        let unsafe = FileTransferResource(transferID: "abc", index: 0, total: 1, fileName: "../../evil.txt").name
        let parsed = try #require(FileTransferResource(parsing: unsafe))
        #expect(parsed.fileName == "_.._evil.txt")
        #expect(FileTransferResource(parsing: "file_.._0_1_6869") == nil)
    }
}

struct UploadTokenAuthorizerTests {
    @Test func onlyTheIssuedTokenFromThatPeerIsAuthorized() {
        let auth = UploadTokenAuthorizer()
        let peer = UUID(), other = UUID()
        let token = auth.issueToken(for: peer)
        #expect(token.count == 64)
        #expect(auth.isAuthorized(token: token, from: peer))
        #expect(!auth.isAuthorized(token: token, from: other))
        #expect(!auth.isAuthorized(token: nil, from: peer))
        #expect(!auth.isAuthorized(token: String(repeating: "0", count: 64), from: peer))
    }

    @Test func reissuingInvalidatesTheOldToken() {
        let auth = UploadTokenAuthorizer()
        let peer = UUID()
        let old = auth.issueToken(for: peer)
        let new = auth.issueToken(for: peer)
        #expect(old != new)
        #expect(!auth.isAuthorized(token: old, from: peer))
        #expect(auth.isAuthorized(token: new, from: peer))
    }

    @Test func revokeClearsBothDirections() {
        let auth = UploadTokenAuthorizer()
        let peer = UUID()
        let token = auth.issueToken(for: peer)
        auth.storeOutboundPass(UploadPass(token: "theirs", serverKey: "key"), for: peer)
        auth.revoke(peerDeviceID: peer)
        #expect(!auth.isAuthorized(token: token, from: peer))
        #expect(auth.outboundPass(for: peer) == nil)
    }
}
