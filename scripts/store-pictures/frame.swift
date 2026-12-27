// Draws one App Store picture: a caption above a screenshot in a frame.
// Used by scripts/store-pictures.sh.
import AppKit
// frame shot.png out.png W H shotWidth top corner bezel fontSize lang caption
let a = CommandLine.arguments
let W = Double(a[3])!, H = Double(a[4])!, sw = Double(a[5])!, top = Double(a[6])!, corner = Double(a[7])!, bezel = Double(a[8])!, fs = Double(a[9])!
let img = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: a[1])))!
let sh = sw * Double(img.pixelsHigh) / Double(img.pixelsWide)
let cg = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
func c(_ h: Int) -> CGColor { CGColor(srgbRed: Double(h>>16&255)/255, green: Double(h>>8&255)/255, blue: Double(h&255)/255, alpha: 1) }
cg.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [c(0x3A74CB), c(0x5B95E8)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: H), end: .zero, options: [])
let y = H - top - sh, r = CGRect(x: (W - sw)/2, y: y, width: sw, height: sh)
let outer = r.insetBy(dx: -bezel, dy: -bezel)
cg.saveGState(); cg.setShadow(offset: CGSize(width: 0, height: -20), blur: 70, color: CGColor(gray: 0, alpha: 0.35))
cg.setFillColor(CGColor(gray: bezel > 0 ? 0.03 : 1, alpha: 1)); cg.addPath(CGPath(roundedRect: outer, cornerWidth: corner + bezel, cornerHeight: corner + bezel, transform: nil)); cg.fillPath(); cg.restoreGState()
cg.saveGState(); cg.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)); cg.clip(); cg.interpolationQuality = .high
cg.draw(img.cgImage!, in: r); cg.restoreGState()
let ps = NSMutableParagraphStyle(); ps.alignment = .center; ps.lineHeightMultiple = 0.98
if a[10].hasPrefix("ar") { ps.baseWritingDirection = .rightToLeft }
if ["ja","ko","zh"].contains(where: a[10].hasPrefix) { ps.lineBreakStrategy = [.pushOut, .hangulWordPriority] }
var size = fs
var s: NSAttributedString; var b: CGRect
let maxW = W * 0.88, maxH = top - bezel - fs * 0.9
repeat { s = NSAttributedString(string: a[11], attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: ps, NSAttributedString.Key("NSLanguage"): a[10]] as [NSAttributedString.Key: Any]); b = s.boundingRect(with: NSSize(width: maxW, height: 9999), options: [.usesLineFragmentOrigin]); size -= 2 } while b.height > maxH || a[11].split(separator: " ").contains { NSAttributedString(string: String($0), attributes: [.font: NSFont.systemFont(ofSize: size + 2, weight: .bold)]).size().width > maxW }
let mid = H - (top - bezel) / 2 - fs * 0.1
s.draw(with: NSRect(x: (W - maxW)/2, y: mid - b.height/2, width: maxW, height: b.height), options: [.usesLineFragmentOrigin])
try! NSBitmapImageRep(cgImage: cg.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
