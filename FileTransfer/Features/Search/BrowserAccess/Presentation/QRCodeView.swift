import CoreImage.CIFilterBuiltins
import SwiftUI

/// A QR code on its white card.
struct QRCodeView: View {
    let text: String
    let size: CGFloat

    var body: some View {
        // The quiet zone around the code is part of the standard; cameras need it.
        let margin = size * 0.08
        Group {
            if let image = Self.image(for: text) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
            }
        }
        .foregroundStyle(Color(uiColor: .qrCodeForeground))
        .frame(width: size - margin * 2, height: size - margin * 2)
        .padding(margin)
        .background(Color(uiColor: .qrCodeBackground), in: RoundedRectangle(cornerRadius: size * 0.1, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(Text("QR code"))
        .accessibilityAddTraits(.isImage)
    }

    private static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
