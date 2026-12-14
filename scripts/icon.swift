// Kvanta icon: black field, white open-notebook page with a faint grid,
// a hand-drawn-looking integral/K mark and one accent "quantum" dot.
import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }

// background: near-black vertical gradient
let bg = CGGradient(colorsSpace: cs, colors: [c(0.13, 0.13, 0.14), c(0.02, 0.02, 0.02)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])

// page card (slightly rotated)
ctx.saveGState()
ctx.translateBy(x: S / 2, y: S / 2)
ctx.rotate(by: -0.07)
let page = CGRect(x: -300, y: -370, width: 600, height: 740)
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: c(0, 0, 0, 0.6))
ctx.addPath(CGPath(roundedRect: page, cornerWidth: 46, cornerHeight: 46, transform: nil))
ctx.setFillColor(c(0.98, 0.98, 0.97)); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
// grid
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: page, cornerWidth: 46, cornerHeight: 46, transform: nil)); ctx.clip()
ctx.setStrokeColor(c(0, 0, 0, 0.07)); ctx.setLineWidth(3)
var x = page.minX + 50
while x < page.maxX { ctx.move(to: CGPoint(x: x, y: page.minY)); ctx.addLine(to: CGPoint(x: x, y: page.maxY)); x += 50 }
var y = page.minY + 50
while y < page.maxY { ctx.move(to: CGPoint(x: page.minX, y: y)); ctx.addLine(to: CGPoint(x: page.maxX, y: y)); y += 50 }
ctx.strokePath()
ctx.restoreGState()

// serif K
let font = CTFontCreateWithName("Georgia-Bold" as CFString, 560, nil)
let attr = NSAttributedString(string: "K", attributes: [kCTFontAttributeName as NSAttributedString.Key: font, kCTForegroundColorAttributeName as NSAttributedString.Key: c(0.05, 0.05, 0.05)])
let line = CTLineCreateWithAttributedString(attr)
let b = CTLineGetImageBounds(line, ctx)
ctx.textPosition = CGPoint(x: -b.width / 2 - b.minX - 20, y: -b.height / 2 - b.minY + 10)
CTLineDraw(line, ctx)

// pencil-stroke underline (ink swoosh)
ctx.setStrokeColor(c(0.05, 0.05, 0.05)); ctx.setLineWidth(16); ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: -210, y: -255))
ctx.addCurve(to: CGPoint(x: 220, y: -240), control1: CGPoint(x: -80, y: -290), control2: CGPoint(x: 90, y: -205))
ctx.strokePath()

// accent quantum dot with orbit
ctx.setStrokeColor(c(1.0, 0.42, 0.21, 0.9)); ctx.setLineWidth(9)
ctx.strokeEllipse(in: CGRect(x: 120, y: 150, width: 150, height: 150))
ctx.setFillColor(c(1.0, 0.42, 0.21))
ctx.fillEllipse(in: CGRect(x: 168, y: 198, width: 54, height: 54))
ctx.restoreGState()

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
