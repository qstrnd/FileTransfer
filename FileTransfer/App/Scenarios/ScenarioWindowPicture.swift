#if DEBUG
import UIKit

/// For scripts that take App Store screenshots of a settled scenario.
///
/// - `-FTTellSettled <path>` creates that file once the screen is ready. The
///   script then takes the Simulator's screenshot.
/// - `-FTSaveWindow <path>` saves the window there and quits. For the Mac,
///   where a picture of another app's window needs the Screen Recording
///   permission.
enum ScenarioWindowPicture {
    static func saveIfAsked() async {
        let settled = UserDefaults.standard.string(forKey: "FTTellSettled")
        let picture = UserDefaults.standard.string(forKey: "FTSaveWindow")
        guard settled != nil || picture != nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        // The Mac greys out the buttons of a window that isn't in front.
        scene.traitOverrides.activeAppearance = .active
        // Thumbnails, and alerts in their own windows, take a moment.
        try? await Task.sleep(for: .seconds(3))
        if let settled { FileManager.default.createFile(atPath: settled, contents: nil) }
        if let picture {
            try? drawing(of: scene).write(to: URL(fileURLWithPath: picture))
            exit(0)
        }
    }

    private static func drawing(of scene: UIWindowScene) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(bounds: scene.windows.first?.bounds ?? .zero, format: format).pngData { _ in
            for window in scene.windows.sorted(by: { $0.windowLevel < $1.windowLevel }) where !window.isHidden {
                window.drawHierarchy(in: window.frame, afterScreenUpdates: true)
            }
        }
    }
}
#endif
