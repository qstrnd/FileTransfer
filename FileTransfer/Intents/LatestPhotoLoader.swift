import Foundation
import Photos

/// The newest photo or video in the library, in its original format.
enum LatestPhotoLoader {
    /// A copy in a folder of its own, which the caller deletes.
    static func load() async throws -> URL {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw SendIntentError.photosNotAllowed }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: options).firstObject else { throw SendIntentError.noPhotos }
        let resources = PHAssetResource.assetResources(for: asset)
        // As the user sees it: the edited version, if there is one.
        let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = wanted.lazy.compactMap({ type in resources.first { $0.type == type } }).first else {
            throw SendIntentError.noPhotos
        }
        // An edited photo's own name is "FullSizeRender"; the original's says more.
        let original = resources.first { $0.type == wanted.last }?.originalFilename ?? resource.originalFilename
        let ext = (resource.originalFilename as NSString).pathExtension
        let name = ((original as NSString).deletingPathExtension as NSString).appendingPathExtension(ext) ?? original
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Latest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent((name as NSString).lastPathComponent)
        let request = PHAssetResourceRequestOptions()
        request.isNetworkAccessAllowed = true   // It may only be in iCloud.
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: request)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return url
    }
}
