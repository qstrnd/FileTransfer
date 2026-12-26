@testable import CoreUtilities
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import ShareHandoff
import Testing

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
