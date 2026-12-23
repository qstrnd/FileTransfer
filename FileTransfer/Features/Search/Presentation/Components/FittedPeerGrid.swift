import SwiftUI

/// Peers centred in the space given, as large as fits without scrolling
/// (see `PeerGridFit`). Scrolls only when there are too many.
struct FittedPeerGrid: View {
    var viewModel: SearchViewModel
    /// Space at the bottom to keep clear at rest; scrolled peers pass behind it.
    var bottomInset: CGFloat

    private static let topInset: CGFloat = 8
    private static let sideInset: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let area = CGSize(
                width: geo.size.width - 2 * Self.sideInset,
                height: max(0, geo.size.height - bottomInset - Self.topInset)
            )
            let peers = viewModel.discoveredPeers
            let fit = PeerGridFit(count: peers.count, in: area)
            ScrollView {
                VStack(spacing: fit.rowSpacing) {
                    ForEach(rows(of: peers, columns: fit.columns), id: \.first?.id) { row in
                        HStack(spacing: 0) {
                            ForEach(row) { peer in
                                cell(peer, size: fit.cellSize)
                                    .frame(width: fit.columnWidth)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: area.height)
                .padding(.top, Self.topInset)
                .padding(.bottom, bottomInset)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private func rows(of peers: [Peer], columns: Int) -> [[Peer]] {
        stride(from: 0, to: peers.count, by: columns).map { Array(peers[$0..<min($0 + columns, peers.count)]) }
    }

    private func cell(_ peer: Peer, size: CGFloat) -> some View {
        let state = viewModel.peerStates[peer] ?? .idle
        return PeerCell(
            peer: peer, state: state,
            onTap: { state == .connected ? viewModel.disconnect(from: peer) : viewModel.connect(to: peer) },
            size: size
        )
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}
