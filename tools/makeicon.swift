import AppKit
import CoreGraphics
import Foundation

// Renders the LoopbackMic app icon: a microphone whose grille is equalizer bars,
// on a dark squircle. Draws crisp at every requested pixel size.

func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(red: r/255, green: g/255, blue: b/255, alpha: a)
}

// green -> yellow -> red by height 0..1
func eqColor(_ h: Double) -> CGColor {
    let stops: [(Double, (Double,Double,Double))] = [
        (0.0, (40, 209, 124)),
        (0.5, (242, 201, 76)),
        (1.0, (235, 87, 87)),
    ]
    for i in 0..<(stops.count-1) {
        let (p0,c0) = stops[i], (p1,c1) = stops[i+1]
        if h <= p1 {
            let t = (h - p0) / max(0.0001, p1 - p0)
            return rgb(c0.0+(c1.0-c0.0)*t, c0.1+(c1.1-c0.1)*t, c0.2+(c1.2-c0.2)*t)
        }
    }
    return rgb(235,87,87)
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(_ ctx: CGContext, _ s: CGFloat) {
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // --- squircle background with vertical gradient ---
    let inset = s * 0.06
    let bg = CGRect(x: inset, y: inset, width: s - 2*inset, height: s - 2*inset)
    let corner = bg.width * 0.2237
    ctx.saveGState()
    ctx.addPath(roundedRect(bg, corner))
    ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [rgb(38, 46, 66), rgb(17, 20, 28)] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    // subtle top sheen
    let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [rgb(255,255,255,0.10), rgb(255,255,255,0)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: s*0.62), options: [])
    ctx.restoreGState()

    let cx = s/2

    // --- microphone body (capsule) ---
    let bodyW = s * 0.34
    let bodyH = s * 0.46
    let bodyBottom = s * 0.40
    let body = CGRect(x: cx - bodyW/2, y: bodyBottom, width: bodyW, height: bodyH)
    let bodyRadius = bodyW/2

    // light metal fill
    ctx.saveGState()
    ctx.addPath(roundedRect(body, bodyRadius))
    ctx.clip()
    let metal = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [rgb(236, 239, 245), rgb(198, 204, 218)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(metal, start: CGPoint(x: body.minX, y: body.maxY),
                           end: CGPoint(x: body.maxX, y: body.minY), options: [])
    ctx.restoreGState()

    // --- equalizer bars inside the capsule (the "grille") ---
    ctx.saveGState()
    ctx.addPath(roundedRect(body.insetBy(dx: bodyW*0.14, dy: bodyH*0.10), bodyRadius*0.6))
    ctx.clip()
    let heights: [Double] = [0.46, 0.74, 1.0, 0.62, 0.40]
    let n = heights.count
    let innerW = bodyW * 0.72
    let barGap = innerW * 0.06
    let barW = (innerW - barGap * CGFloat(n-1)) / CGFloat(n)
    let barBaseY = body.minY + bodyH * 0.16
    let barMaxH = bodyH * 0.62
    let startX = cx - innerW/2
    for i in 0..<n {
        let h = CGFloat(heights[i]) * barMaxH
        let x = startX + CGFloat(i) * (barW + barGap)
        let r = CGRect(x: x, y: barBaseY, width: barW, height: h)
        ctx.addPath(roundedRect(r, barW/2))
        ctx.setFillColor(eqColor(heights[i]))
        ctx.fillPath()
    }
    ctx.restoreGState()

    // --- mic holder arc (U bracket) + stem + base ---
    ctx.setStrokeColor(rgb(220, 225, 235))
    ctx.setLineCap(.round)
    let lw = s * 0.035
    ctx.setLineWidth(lw)
    let arcR = bodyW * 0.86
    let arcCy = body.minY + bodyH * 0.14
    ctx.addArc(center: CGPoint(x: cx, y: arcCy), radius: arcR,
               startAngle: .pi * 1.02, endAngle: .pi * 1.98, clockwise: false)
    ctx.strokePath()
    // stem
    let stemTop = arcCy - arcR
    let baseY = s * 0.20
    ctx.move(to: CGPoint(x: cx, y: stemTop))
    ctx.addLine(to: CGPoint(x: cx, y: baseY))
    ctx.strokePath()
    // base
    ctx.setLineWidth(lw * 1.15)
    ctx.move(to: CGPoint(x: cx - bodyW*0.42, y: baseY))
    ctx.addLine(to: CGPoint(x: cx + bodyW*0.42, y: baseY))
    ctx.strokePath()
}

func png(size: Int) -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high
    drawIcon(ctx, CGFloat(size))
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    return rep.representation(using: .png, properties: [:])!
}

// --- output ---
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let setDir = "\(outDir)/AppIcon.appiconset"
try? FileManager.default.createDirectory(atPath: setDir, withIntermediateDirectories: true)

// (pixelSize, filename)
let items: [(Int, String)] = [
    (16, "icon_16.png"), (32, "icon_16@2x.png"),
    (32, "icon_32.png"), (64, "icon_32@2x.png"),
    (128, "icon_128.png"), (256, "icon_128@2x.png"),
    (256, "icon_256.png"), (512, "icon_256@2x.png"),
    (512, "icon_512.png"), (1024, "icon_512@2x.png"),
]
for (px, name) in items {
    try! png(size: px).write(to: URL(fileURLWithPath: "\(setDir)/\(name)"))
}

// Preview for review
try! png(size: 512).write(to: URL(fileURLWithPath: "\(outDir)/preview.png"))

// Contents.json
let contents = """
{
  "images" : [
    { "idiom" : "mac", "size" : "16x16", "scale" : "1x", "filename" : "icon_16.png" },
    { "idiom" : "mac", "size" : "16x16", "scale" : "2x", "filename" : "icon_16@2x.png" },
    { "idiom" : "mac", "size" : "32x32", "scale" : "1x", "filename" : "icon_32.png" },
    { "idiom" : "mac", "size" : "32x32", "scale" : "2x", "filename" : "icon_32@2x.png" },
    { "idiom" : "mac", "size" : "128x128", "scale" : "1x", "filename" : "icon_128.png" },
    { "idiom" : "mac", "size" : "128x128", "scale" : "2x", "filename" : "icon_128@2x.png" },
    { "idiom" : "mac", "size" : "256x256", "scale" : "1x", "filename" : "icon_256.png" },
    { "idiom" : "mac", "size" : "256x256", "scale" : "2x", "filename" : "icon_256@2x.png" },
    { "idiom" : "mac", "size" : "512x512", "scale" : "1x", "filename" : "icon_512.png" },
    { "idiom" : "mac", "size" : "512x512", "scale" : "2x", "filename" : "icon_512@2x.png" }
  ],
  "info" : { "version" : 1, "author" : "xcode" }
}
"""
try! contents.write(toFile: "\(setDir)/Contents.json", atomically: true, encoding: .utf8)
print("Icons written to \(setDir)")
