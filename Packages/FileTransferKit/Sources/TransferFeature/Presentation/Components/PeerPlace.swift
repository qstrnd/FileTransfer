import CoreGraphics
import Domain

/// Where a device is shown in a grid.
struct PeerPlace: Identifiable {
    /// Stays the same while the device is on screen, see `SearchViewModel.placeID`.
    let id: Peer.ID
    let peer: Peer
    let center: CGPoint

    static func all(_ peers: [Peer], _ centers: [CGPoint], id: (Peer) -> Peer.ID) -> [PeerPlace] {
        zip(peers, centers).map { PeerPlace(id: id($0), peer: $0, center: $1) }
    }
}
