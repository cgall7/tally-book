import AppKit
import Foundation

// Rebuild all macOS representations from the approved leather-book master.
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
// Package the PNG representations directly so generation also works without iconutil.
func bigEndianBytes(_ value: UInt32) -> Data {
 var number = value.bigEndian
 return withUnsafeBytes(of: &number) { Data($0) }
}
var chunks = Data()
for (kind, file) in [("icp4", "icon_16x16.png"), ("icp5", "icon_32x32.png"), ("icp6", "icon_32x32@2x.png"), ("ic07", "icon_128x128.png"), ("ic08", "icon_256x256.png"), ("ic09", "icon_512x512.png"), ("ic10", "icon_512x512@2x.png")] {
 let png = try Data(contentsOf: URL(fileURLWithPath: output).appendingPathComponent(file))
 chunks.append(Data(kind.utf8)); chunks.append(bigEndianBytes(UInt32(png.count + 8))); chunks.append(png)
}
var icns = Data("icns".utf8)
icns.append(bigEndianBytes(UInt32(chunks.count + 8))); icns.append(chunks)
try icns.write(to: URL(fileURLWithPath: output).deletingLastPathComponent().appendingPathComponent("TallyBook.icns"))
