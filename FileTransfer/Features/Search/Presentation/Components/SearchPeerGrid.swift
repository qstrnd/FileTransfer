import SwiftUI

/// Portrait: peers at full size in two columns, the next row peeking out from
/// under the curtain as a hint to scroll. Landscape uses `FittedPeerGrid`.
struct SearchPeerGrid: View {
    var viewModel: SearchViewModel
    var cellSize: CGFloat = 100
    var topPadding: CGFloat
    /// Height of screen bottom the collapsed curtain covers. The last row can
    /// scroll clear of it.
    var curtainCover: CGFloat
    /// The y (in the grid's own space) of the hero's bottom edge. Peers
    /// scrolled above it fade out as they pass under the hero instead of
    /// being cut off at an edge.
    var fadeUnderHeroBottom: CGFloat
    /// The fade runs from fully hidden this far above the hero's bottom
    /// (around the circle's lower edge, above the name)…
    var heroFadeStartAboveBottom: CGFloat = 40
    /// …to fully shown this far below it, where the first row starts.
    var heroFadeEndBelowBottom: CGFloat = 24

    private let columnsPerRow = 2

    private var rows: [[Peer]] {
        stride(from: 0, to: viewModel.discoveredPeers.count, by: columnsPerRow).map { i in
            Array(viewModel.discoveredPeers[i..<min(i + columnsPerRow, viewModel.discoveredPeers.count)])
        }
    }

    var body: some View {
        GeometryReader { geo in
            scrollContent(spacing: PortraitPeerSpacing(
                cellSize: cellSize,
                width: geo.size.width,
                height: geo.size.height + geo.safeAreaInsets.bottom - topPadding - curtainCover
            ))
        }
        .mask { heroFadeMask(heroBottom: fadeUnderHeroBottom) }
    }

    /// Clear above the fade, opaque below the hero. Built from frames rather
    /// than gradient locations so the fade has a fixed length in points.
    private func heroFadeMask(heroBottom: CGFloat) -> some View {
        let fadeStart = max(0, heroBottom - heroFadeStartAboveBottom)
        return VStack(spacing: 0) {
            Color.clear.frame(height: fadeStart)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: heroFadeStartAboveBottom + heroFadeEndBelowBottom)
            Color.black
        }
        .allowsHitTesting(false)
    }

    private func scrollContent(spacing: PortraitPeerSpacing) -> some View {
        ScrollView {
            LazyVStack(spacing: spacing.rowGap) {
                ForEach(rows, id: \.first?.id) { row in
                    peerRowView(row, spacing: spacing)
                }
            }
            .padding(.top, topPadding)
            .padding(.bottom, curtainCover + 16)
            // The curtain's height changes as devices connect.
            .animation(.spring(duration: 0.4), value: spacing)
        }
    }

    /// A single peer sits in the middle.
    private func peerRowView(_ row: [Peer], spacing: PortraitPeerSpacing) -> some View {
        HStack(spacing: cellSize + spacing.columnGap - spacing.columnWidth) {
            ForEach(row) { peer in
                peerCell(peer).frame(width: spacing.columnWidth)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func peerCell(_ peer: Peer) -> some View {
        let state = viewModel.peerStates[peer] ?? .idle
        return PeerCell(
            peer: peer, state: state,
            onTap: { viewModel.select(peer) },
            onCancel: { viewModel.cancelConnect(to: peer) },
            onDisconnect: { viewModel.disconnect(from: peer) },
            isBrowserVisitor: viewModel.isBrowserVisitor(peer),
            size: cellSize
        )
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}
