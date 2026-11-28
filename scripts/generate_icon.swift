import AppKit
import Foundation

let args = CommandLine.arguments
let outputPath = args.count > 1 ? args[1] : "Resources/AppIcon.icns"

func renderIconPNG(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(pixelSize)
    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.20, alpha: 1.0),
        NSColor(calibratedRed: 0.19, green: 0.24, blue: 0.38, alpha: 1.0)
    ])
    gradient?.draw(in: bgPath, angle: -55)

    NSColor.white.withAlphaComponent(0.18).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.012)
    bgPath.stroke()

    let barWidth = rect.width * 0.76
    let barHeight = rect.height * 0.22
    let barRect = NSRect(
        x: rect.midX - barWidth * 0.5,
        y: rect.midY + rect.height * 0.06,
        width: barWidth,
        height: barHeight
    )
    let barPath = NSBezierPath(roundedRect: barRect, xRadius: barHeight * 0.5, yRadius: barHeight * 0.5)
    NSColor.white.withAlphaComponent(0.16).setFill()
    barPath.fill()

    let dotSize = barHeight * 0.36
    let spacing = dotSize * 1.65
    for i in -1...1 {
        let cx = barRect.midX + CGFloat(i) * spacing - dotSize * 0.5
        let cy = barRect.midY - dotSize * 0.5
        let dotRect = NSRect(x: cx, y: cy, width: dotSize, height: dotSize)
        NSColor(calibratedRed: 0.42, green: 0.76, blue: 1.0, alpha: 1.0).setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }

    let drawerWidth = rect.width * 0.58
    let drawerHeight = rect.height * 0.18
    let drawerRect = NSRect(
        x: rect.midX - drawerWidth * 0.5,
        y: rect.midY - rect.height * 0.24,
        width: drawerWidth,
        height: drawerHeight
    )
    let drawerPath = NSBezierPath(roundedRect: drawerRect, xRadius: drawerHeight * 0.42, yRadius: drawerHeight * 0.42)
    NSColor.white.withAlphaComponent(0.92).setFill()
    drawerPath.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (ostype, px) in chunks {
    if let png = renderIconPNG(pixelSize: px) {
        body.append(contentsOf: ostype.utf8)
        appendUInt32BE(UInt32(8 + png.count), to: &body)
        body.append(png)
    }
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try icns.write(to: outURL)
print("Generated \(outputPath) (\(icns.count) bytes)")
