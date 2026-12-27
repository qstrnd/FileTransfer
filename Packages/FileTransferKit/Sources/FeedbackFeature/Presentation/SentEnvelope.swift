import CoreUI
import SwiftUI

/// The thank-you drawing: a letter slips into its envelope, then gets a
/// checkmark.
struct SentEnvelope: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.freezesMotion) private var freezesMotion
    @State private var isLetterIn = false
    @State private var isChecked = false

    private static let size = CGSize(width: 180, height: 164)

    var body: some View {
        ZStack(alignment: .topLeading) {
            back
            letter.offset(y: isLetterIn ? 0 : -46)
            front
            check
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .onAppear(perform: play)
        // The words below say the same.
        .accessibilityHidden(true)
    }

    private func play() {
        guard !reduceMotion, !freezesMotion else {
            isLetterIn = true
            isChecked = true
            return
        }
        withAnimation(.spring(duration: 0.6, bounce: 0.15).delay(0.15)) { isLetterIn = true }
        withAnimation(.spring(duration: 0.45, bounce: 0.45).delay(0.6)) { isChecked = true }
    }

    /// The inside and the open flap.
    private var back: some View {
        Path { path in
            path.move(to: CGPoint(x: 14, y: 62))
            path.addLine(to: CGPoint(x: 90, y: 14))
            path.addLine(to: CGPoint(x: 166, y: 62))
            path.addLine(to: CGPoint(x: 166, y: 110))
            path.addLine(to: CGPoint(x: 14, y: 110))
            path.closeSubpath()
        }
        .fill(Color.envelopeInside)
    }

    private var letter: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.letterPaper)
                .strokeBorder(Color.letterLine.opacity(0.6), lineWidth: 1.5)
            VStack(alignment: .leading, spacing: 10) {
                Capsule().frame(width: 48, height: 6)
                Capsule().frame(width: 84, height: 6)
            }
            .foregroundStyle(Color.letterLine)
            .padding(16)
        }
        .frame(width: 116, height: 96)
        .offset(x: 32, y: 22)
    }

    private var front: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 14, y: 62))
                path.addLine(to: CGPoint(x: 90, y: 114))
                path.addLine(to: CGPoint(x: 166, y: 62))
                path.addArc(tangent1End: CGPoint(x: 166, y: 152), tangent2End: CGPoint(x: 90, y: 152), radius: 12)
                path.addArc(tangent1End: CGPoint(x: 14, y: 152), tangent2End: CGPoint(x: 14, y: 62), radius: 12)
                path.closeSubpath()
            }
            .fill(LinearGradient(colors: [.envelopeLight, .envelopeDeep], startPoint: .topLeading, endPoint: .bottomTrailing))
            Path { path in
                path.move(to: CGPoint(x: 18, y: 148))
                path.addLine(to: CGPoint(x: 72, y: 102))
                path.move(to: CGPoint(x: 162, y: 148))
                path.addLine(to: CGPoint(x: 108, y: 102))
            }
            .stroke(Color.letterPaper.opacity(0.45), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }

    /// The checkmark of "Sent!" after a transfer.
    private var check: some View {
        Image(systemName: "checkmark.circle.fill")
            .resizable()
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.letterPaper, .green)
            .frame(width: 52, height: 52)
            .scaleEffect(isChecked ? 1 : 0.01)
            .opacity(isChecked ? 1 : 0)
            .offset(x: 128, y: 112)
    }
}

#Preview { SentEnvelope() }
