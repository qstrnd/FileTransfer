#if DEBUG
import UIKit

/// Sample photos and documents for scenario mode, drawn in code so the repo
/// holds no binary fixtures. Every file is drawn the same way on every run,
/// so snapshots stay stable.
@MainActor
enum ScenarioFiles {
    /// A fresh folder per call: received files are moved away by the app.
    static func folder(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Scenario", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// `count` photos: landscapes in different palettes.
    static func photos(_ count: Int, in folder: URL, startingAt first: Int = 0) -> [URL] {
        (0..<count).map { offset in
            let index = first + offset
            let url = folder.appendingPathComponent(String(format: "IMG_%04d.jpg", 2041 + index))
            try? landscape(palette: palettes[index % palettes.count]).jpegData(compressionQuality: 0.85)?.write(to: url)
            return url
        }
    }

    /// A one-page PDF titled with the file name, or for other extensions the
    /// same bytes (shown with a generic document icon).
    static func document(named name: String, in folder: URL) -> URL {
        let url = folder.appendingPathComponent(name)
        let title = (name as NSString).deletingPathExtension
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            UIColor.white.setFill()
            ctx.fill(page)
            UIColor(red: 0.16, green: 0.42, blue: 0.86, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: page.width, height: 120))
            (title as NSString).draw(
                at: CGPoint(x: 48, y: 44),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 30), .foregroundColor: UIColor.white]
            )
            UIColor(white: 0.85, alpha: 1).setFill()
            for line in 0..<14 {
                let width = line % 4 == 3 ? 300.0 : 516.0
                ctx.fill(CGRect(x: 48, y: 170 + Double(line) * 34, width: width, height: 12))
            }
        }
        try? data.write(to: url)
        return url
    }

    /// A trip: photos, a document and more photos in a folder of their own.
    static func trip(named name: String, itinerary: String, in folder: URL) -> URL {
        let trip = folder.appending(path: name), more = trip.appending(path: "Sintra")
        try? FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        _ = photos(4, in: trip)
        _ = photos(3, in: more, startingAt: 4)
        _ = document(named: itinerary, in: trip)
        return trip
    }

    // MARK: - Drawing

    private struct Palette {
        let sky: (UIColor, UIColor)
        let sun: UIColor
        let hills: (UIColor, UIColor)
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    private static let palettes: [Palette] = [
        Palette(sky: (rgb(255, 154, 98), rgb(255, 214, 140)), sun: rgb(255, 245, 200), hills: (rgb(120, 70, 110), rgb(70, 40, 80))),
        Palette(sky: (rgb(90, 170, 240), rgb(190, 230, 255)), sun: rgb(255, 255, 230), hills: (rgb(80, 160, 100), rgb(40, 110, 70))),
        Palette(sky: (rgb(40, 40, 110), rgb(120, 90, 180)), sun: rgb(240, 240, 255), hills: (rgb(30, 60, 90), rgb(15, 30, 55))),
        Palette(sky: (rgb(250, 200, 210), rgb(255, 235, 220)), sun: rgb(255, 120, 120), hills: (rgb(110, 150, 190), rgb(70, 100, 150))),
        Palette(sky: (rgb(120, 210, 200), rgb(230, 250, 240)), sun: rgb(255, 230, 120), hills: (rgb(210, 170, 110), rgb(160, 120, 70))),
    ]

    private static func landscape(palette: Palette) -> UIImage {
        let size = CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let sky = CGGradient(colorsSpace: space, colors: [palette.sky.0.cgColor, palette.sky.1.cgColor] as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            palette.sun.setFill()
            cg.fillEllipse(in: CGRect(x: 760, y: 180, width: 220, height: 220))
            for (color, base, amplitude) in [(palette.hills.0, 560.0, 90.0), (palette.hills.1, 680.0, 70.0)] {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: base))
                path.addCurve(
                    to: CGPoint(x: size.width, y: base - amplitude / 2),
                    controlPoint1: CGPoint(x: size.width * 0.3, y: base - amplitude * 2),
                    controlPoint2: CGPoint(x: size.width * 0.6, y: base + amplitude)
                )
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.close()
                color.setFill()
                path.fill()
            }
        }
    }
}
#endif
