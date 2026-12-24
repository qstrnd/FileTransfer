import SwiftUI

/// Landscape: peers centred in the space given, as large as fits without scrolling
/// (see `PeerGridFit`). Scrolls only when there are too many.
struct FittedPeerGrid: View {
    var viewModel: SearchViewModel
    /// Space at the bottom to keep clear at rest; scrolled peers pass behind it.
    var bottomInset: CGFloat
    var topInset: CGFloat = 8

    private static let sideInset: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let area = CGSize(
                width: geo.size.width - 2 * Self.sideInset,
                height: max(0, geo.size.height - bottomInset - topInset)
            )
            let peers = viewModel.discoveredPeers
            let fit = PeerGridFit(count: peers.count, in: area)
            let height = max(area.height, fit.contentHeight)
            ScrollView {
                // Placed by position rather than in stacks, so a peer glides to
                // its new place when another one appears or leaves.
                ZStack {
                    ForEach(Array(zip(peers, fit.centers(width: area.width))), id: \.0.id) { peer, center in
                        cell(peer, size: fit.cellSize)
                            // Keeps neighbours' names apart; long ones shrink a little.
                            .frame(width: fit.columnWidth - 8)
                            .position(x: center.x, y: center.y + (height - fit.contentHeight) / 2)
                    }
                }
                .frame(width: area.width, height: height)
                .frame(maxWidth: .infinity)
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
                .animation(.spring(duration: 0.4), value: peers)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .mask { Color.black.ignoresSafeArea() }
    }

    private func cell(_ peer: Peer, size: CGFloat) -> some View {
        let state = viewModel.peerStates[peer] ?? .idle
        return PeerCell(
            peer: peer, state: state,
            onTap: { viewModel.select(peer) },
            onCancel: { viewModel.cancelConnect(to: peer) },
            onDisconnect: { viewModel.disconnect(from: peer) },
            isBrowserVisitor: viewModel.isBrowserVisitor(peer),
            size: size
        )
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}
