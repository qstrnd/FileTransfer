import SwiftUI

/// Portrait: peers at full size in two columns, the next row peeking out from
/// under the curtain as a hint to scroll. Landscape uses `FittedPeerGrid`.
struct SearchPeerGrid: View {
    var viewModel: SearchViewModel
    var cellSize: CGFloat = 100
    var columnsPerRow: Int = 2
    var topPadding: CGFloat
    /// Extra space below the last row, to keep it clear of the curtain peek.
    var bottomInset: CGFloat
    /// The y (in the grid's own space) of the hero's bottom edge. Peers
    /// scrolled above it fade out as they pass under the hero instead of
    /// being cut off at an edge.
    var fadeUnderHeroBottom: CGFloat
    /// The fade runs from fully hidden this far above the hero's bottom
    /// (around the circle's lower edge, above the name)…
    var heroFadeStartAboveBottom: CGFloat = 40
    /// …to fully shown this far below it, where the first row starts.
    var heroFadeEndBelowBottom: CGFloat = 24

    private var rows: [[Peer]] {
        stride(from: 0, to: viewModel.discoveredPeers.count, by: columnsPerRow).map { i in
            Array(viewModel.discoveredPeers[i..<min(i + columnsPerRow, viewModel.discoveredPeers.count)])
        }
    }

    var body: some View {
        scrollContent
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

    private var scrollContent: some View {
        ScrollView {
            LazyVStack(spacing: 32) {
                ForEach(rows, id: \.first?.id) { row in
                    peerRowView(row)
                }
            }
            .padding(.top, topPadding)
            .padding(.bottom, bottomInset)
        }
    }

    @ViewBuilder
    private func peerRowView(_ row: [Peer]) -> some View {
        HStack(spacing: 0) {
            if row.count == 1 {
                Spacer()
                peerCell(row[0])
                Spacer()
            } else {
                ForEach(0..<columnsPerRow, id: \.self) { col in
                    Group {
                        if col < row.count {
                            peerCell(row[col])
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func peerCell(_ peer: Peer) -> some View {
        let state = viewModel.peerStates[peer] ?? .idle
        let action: () -> Void = (state == .connected)
            ? { viewModel.disconnect(from: peer) }
            : { viewModel.connect(to: peer) }
        return PeerCell(peer: peer, state: state, onTap: action, size: cellSize)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}
