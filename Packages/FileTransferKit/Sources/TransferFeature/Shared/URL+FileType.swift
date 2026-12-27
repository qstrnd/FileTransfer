import CoreUI
import CoreUtilities
import Foundation

extension URL {
    /// What the file type's label, colours and symbol are chosen by.
    nonisolated var fileType: String { isFolder ? .folderFileType : pathExtension.uppercased() }
}
