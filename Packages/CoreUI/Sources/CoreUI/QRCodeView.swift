import CoreImage.CIFilterBuiltins
import SwiftUI

/// A QR code on its white card.
public struct QRCodeView: View {
    public let text: String
    public let size: CGFloat

    public init(text: String, size: CGFloat) {
        self.text = text
        self.size = size
    }

    public var body: some View {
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

extension UIColor {
    /// Behind a QR code: white in both appearances, since many cameras can't
    /// read a code that is light on dark.
    static var qrCodeBackground: UIColor {
        UIColor { _ in .white }
    }
    static var qrCodeForeground: UIColor {
        UIColor { _ in .black }
    }
}
