import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Redraws a picture as a small JPEG. That also drops what a photo says about
/// the place and the camera it was taken with.
public final class ScreenshotService: ScreenshotGate {
    /// Five of these fit into one message to the service.
    nonisolated static let byteLimit = 800_000

    public init() {}

    public func prepared(_ picture: Data) async -> Data? {
        await Self.shrunk(picture)
    }

    @concurrent
    private nonisolated static func shrunk(_ picture: Data) async -> Data? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil) else { return nil }
        for (side, quality) in [(2400, 0.8), (2000, 0.7), (1600, 0.6), (1200, 0.5), (900, 0.4)] {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ] as CFDictionary
            let data = NSMutableData()
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                  let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(target) else { return nil }
            if data.length <= byteLimit { return data as Data }
        }
        return nil
    }
}
