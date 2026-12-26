import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Photos in a form every browser can show and every computer can open.
nonisolated enum PagePhotos {
    private static let previewSize = 2048

    static func isHEIC(_ name: String) -> Bool {
        ["heic", "heif"].contains((name as NSString).pathExtension.lowercased())
    }

    /// The name a photo has once it's a JPEG.
    static func jpegName(_ name: String) -> String {
        isHEIC(name) ? (name as NSString).deletingPathExtension + ".jpg" : name
    }

    /// Large enough for a computer's screen. Nil for anything but a photo.
    @concurrent
    static func preview(of url: URL) async -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: previewSize,
              ] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The photo in full size as a JPEG in `folder`, with its date, place and
    /// orientation. The original if it can't be converted.
    @concurrent
    static func jpeg(of url: URL, in folder: URL) async -> URL {
        let file = folder.appendingPathComponent(jpegName(url.lastPathComponent))
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return file }
        // Written elsewhere first, so a second request can't find half a file.
        let draft = folder.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let destination = CGImageDestinationCreateWithURL(draft as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return url }
            CGImageDestinationAddImageFromSource(
                destination, source, CGImageSourceGetPrimaryImageIndex(source),
                [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return url }
            _ = try FileManager.default.replaceItemAt(file, withItemAt: draft)
            return file
        } catch {
            try? FileManager.default.removeItem(at: draft)
            return url
        }
    }
}
