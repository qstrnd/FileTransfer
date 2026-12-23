import SwiftUI

/// Peers centred in the space given, as large as fits without scrolling
/// (see `PeerGridFit`). Scrolls only when there are too many.
struct FittedPeerGrid: View {
    var viewModel: SearchViewModel
    /// Space at the bottom to keep clear at rest; scrolled peers pass behind it.
    var bottomInset: CGFloat
    var topInset: CGFloat = 8
    /// Set when the grid extends up behind the hero: the y of the hero's
    /// bottom edge. Peers scrolled above it fade out under the hero instead of
    /// being cut off at an edge.
    var fadeUnderHeroBottom: CGFloat? = nil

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
        .mask { fadeMask }
    }

    /// Clear above the fade, opaque below the hero. Built from frames rather
    /// than gradient locations so the fade has a fixed length in points: from
    /// the circle's lower edge, above the name, to where the first row starts.
    @ViewBuilder
    private var fadeMask: some View {
        if let heroBottom = fadeUnderHeroBottom {
            VStack(spacing: 0) {
                Color.clear.frame(height: max(0, heroBottom - 40))
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 64)
                Color.black
            }
        } else {
            Color.black.ignoresSafeArea()
        }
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
