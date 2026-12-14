import AppKit
import Foundation

// Rebuild macOS and iPhone icons from the approved leather-book master.
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/TallyBook.iconset"
let master = URL(fileURLWithPath: output).deletingLastPathComponent().appendingPathComponent("Brand/BrandedBook.png")
guard let artwork = NSImage(contentsOf: master) else { fatalError("Missing branded-book master: \(master.path)") }
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
for scale in [16, 32, 64, 128, 256, 512, 1024] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: scale, pixelsHigh: scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    let inset = CGFloat(scale) * 0.045
    artwork.draw(in: NSRect(x: inset, y: inset, width: CGFloat(scale) - inset * 2, height: CGFloat(scale) - inset * 2),
                 from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    let data = bitmap.representation(using: .png, properties: [:])!
    let directory = URL(fileURLWithPath: output)
    if scale != 64 {
        let name = scale == 1024 ? "icon_512x512@2x.png" : "icon_\(scale)x\(scale).png"
        try data.write(to: directory.appendingPathComponent(name))
    }
    if [32, 64, 256, 512].contains(scale) {
        try data.write(to: directory.appendingPathComponent("icon_\(scale/2)x\(scale/2)@2x.png"))
    }
}
// Preserve the point size and scale of all ten representations, including Retina.
let directory = URL(fileURLWithPath: output, isDirectory: true)
let resources = directory.deletingLastPathComponent()
let pack = Process()
pack.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", directory.path, "-o", resources.appendingPathComponent("TallyBook.icns").path]
try pack.run()
pack.waitUntilExit()
guard pack.terminationStatus == 0 else { fatalError("Could not package TallyBook.icns") }

// Fill the iPhone tile with parchment and let the system apply the corner mask.
let mobile = resources.deletingLastPathComponent().appendingPathComponent("iOS/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: mobile, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let tile = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                     space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let parchment = CGGradient(colorSpace: space, colorComponents: [1, 0.96, 0.87, 1, 0.85, 0.72, 0.55, 1],
                           locations: [0, 1], count: 2)!
tile.drawLinearGradient(parchment, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 400, y: 0),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
tile.interpolationQuality = .high
tile.draw(artwork.cgImage(forProposedRect: nil, context: nil, hints: nil)!,
          in: CGRect(x: 80, y: 80, width: 864, height: 864))
let image = NSBitmapImageRep(cgImage: tile.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: mobile.appendingPathComponent("AppIcon.png"))
