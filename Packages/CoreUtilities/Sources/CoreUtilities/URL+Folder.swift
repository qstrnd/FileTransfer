import Foundation

nonisolated extension URL {
    /// Also for a document that is a folder underneath, like some of Pages'.
    public var isDirectory: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }

    /// What the user knows as a folder.
    public var isFolder: Bool {
        guard let values = try? resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }

    /// Of a file, or of everything in a folder. Takes a while for a large
    /// folder. Nil when there's nothing.
    public var sizeOnDisk: Int64? {
        let path = path(percentEncoded: false)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { return attributes[.size] as? Int64 }
        guard let files = FileManager.default.enumerator(at: self, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }
}
