import Domain
import SwiftUI

/// Portrait: peers at full size in two columns. The first row sits halfway
/// between the hero and the curtain, the next one peeks out from under the
/// curtain as a hint to scroll. Landscape uses `FittedPeerGrid`.
struct SearchPeerGrid: View {
    var viewModel: SearchViewModel
    var cellSize: CGFloat = 100
    /// Height of screen bottom the collapsed curtain covers. The last row can
    /// scroll clear of it.
    var curtainCover: CGFloat
    /// The y (in the grid's own space) of the hero's bottom edge, its name
    /// included. Peers scrolled above it fade out as they pass under the hero
    /// instead of being cut off at an edge.
    var heroBottom: CGFloat
    /// The fade runs from fully hidden this far above the hero's bottom
    /// (around the circle's lower edge, above the name)…
    var heroFadeStartAboveBottom: CGFloat = 40
    /// …to fully shown this far below it, or where the first row starts if
    /// that's closer.
    var heroFadeEndBelowBottom: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let spacing = PortraitPeerSpacing(
                cellSize: cellSize,
                width: geo.size.width,
                height: geo.size.height + geo.safeAreaInsets.bottom - heroBottom - curtainCover
            )
            scrollContent(width: geo.size.width, spacing: spacing)
                .mask { heroFadeMask(endBelowBottom: min(heroFadeEndBelowBottom, spacing.topGap)) }
        }
    }

    /// Clear above the fade, opaque below the hero. Built from frames rather
    /// than gradient locations so the fade has a fixed length in points.
    private func heroFadeMask(endBelowBottom: CGFloat) -> some View {
        let fadeStart = max(0, heroBottom - heroFadeStartAboveBottom)
        return VStack(spacing: 0) {
            Color.clear.frame(height: fadeStart)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: heroFadeStartAboveBottom + endBelowBottom)
            Color.black
        }
        .allowsHitTesting(false)
    }

    private func scrollContent(width: CGFloat, spacing: PortraitPeerSpacing) -> some View {
        let peers = viewModel.peersConnectedFirst
        return ScrollView {
            // Placed by position rather than in rows, so a peer glides to its
            // new place when it connects, or when another appears or leaves.
            ZStack {
                ForEach(PeerPlace.all(peers, spacing.centers(count: peers.count, width: width), id: viewModel.placeID)) { place in
                    let (peer, center) = (place.peer, place.center)
                    peerCell(peer)
                        .frame(width: spacing.columnWidth)
                        .position(center)
                }
            }
            .frame(width: width, height: spacing.contentHeight(count: peers.count))
            .animation(.spring(duration: 0.4), value: peers)
            .padding(.top, heroBottom + spacing.topGap)
            .padding(.bottom, curtainCover + 16)
            // The curtain's height changes as devices connect.
            .animation(.spring(duration: 0.4), value: spacing)
        }
    }

    private func peerCell(_ peer: Peer) -> some View {
        let state = viewModel.peerStates[peer] ?? .idle
        return PeerCell(
            peer: peer, state: state,
            onTap: { viewModel.select(peer) },
            onCancel: { viewModel.cancelConnect(to: peer) },
            onDisconnect: { viewModel.askToDisconnect(from: [peer]) },
            isBrowserVisitor: viewModel.isBrowserVisitor(peer),
            isTrusted: viewModel.devices.isTrusted(peer),
            onTrust: viewModel.canTrust(peer) ? { viewModel.devices.startTrusting(peer) } : nil,
            size: cellSize
        )
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}
