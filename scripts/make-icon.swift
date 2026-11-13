import AppKit
import Foundation
let output=CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath:output,withIntermediateDirectories:true)
for scale in [16,32,64,128,256,512,1024] {
 let image=NSImage(size:NSSize(width:scale,height:scale))
 image.lockFocus()
 let s=CGFloat(scale)/1024
 let transform=NSAffineTransform();transform.scale(by:s);transform.concat()
 // Standard macOS optical bounds; render architecture boldly at Dock sizes.
 let tile = NSBezierPath(roundedRect:NSRect(x:48,y:48,width:928,height:928),xRadius:208,yRadius:208)
 NSGradient(starting:NSColor(srgbRed:0.13,green:0.19,blue:0.22,alpha:1),ending:NSColor(srgbRed:0.045,green:0.075,blue:0.07,alpha:1))!.draw(in:tile,angle:90)
 func polygon(_ points:[NSPoint],_ color:NSColor) {
   let p=NSBezierPath(); p.move(to:points[0]); for point in points.dropFirst(){p.line(to:point)}; p.close();color.setFill();p.fill()
 }
 let wall=NSColor(srgbRed:0.22,green:0.27,blue:0.27,alpha:1)
 let roof=NSColor(srgbRed:0.055,green:0.085,blue:0.095,alpha:1)
 let trim=NSColor(srgbRed:0.39,green:0.43,blue:0.40,alpha:1)
 let ledWhite=NSColor(srgbRed:0.90,green:0.95,blue:0.94,alpha:1)
 polygon([NSPoint(x:182,y:298),NSPoint(x:182,y:593),NSPoint(x:342,y:759),NSPoint(x:502,y:593),NSPoint(x:502,y:298)],wall)
 polygon([NSPoint(x:476,y:298),NSPoint(x:476,y:558),NSPoint(x:680,y:758),NSPoint(x:858,y:558),NSPoint(x:858,y:298)],wall)
 polygon([NSPoint(x:395,y:568),NSPoint(x:395,y:674),NSPoint(x:661,y:674),NSPoint(x:749,y:568)],roof)
 for (x,y,w,h) in [(238.0,431.0,192.0,163.0),(588.0,394.0,174.0,166.0),(452.0,307.0,84.0,162.0)] {
   let r=NSRect(x:x,y:y,width:w,height:h)
   NSGraphicsContext.saveGraphicsState()
   let glow=NSShadow();glow.shadowColor=ledWhite.withAlphaComponent(0.38);glow.shadowBlurRadius=22;glow.set()
   ledWhite.setFill();NSBezierPath(roundedRect:r,xRadius:3,yRadius:3).fill()
   NSGraphicsContext.restoreGraphicsState()
   roof.setFill();NSRect(x:x+w/2-6,y:y,width:12,height:h).fill()
   if w>100 { NSRect(x:x,y:y+h/2-5,width:w,height:10).fill() }
 }
 for points in [[NSPoint(x:155,y:580),NSPoint(x:342,y:778),NSPoint(x:525,y:580)],[NSPoint(x:479,y:556),NSPoint(x:680,y:778),NSPoint(x:882,y:556)]] {
   let p=NSBezierPath();p.move(to:points[0]);p.line(to:points[1]);p.line(to:points[2]);p.lineWidth=27;p.lineJoinStyle = .round;trim.setStroke();p.stroke()
 }
 trim.setFill();NSBezierPath(roundedRect:NSRect(x:168,y:276,width:697,height:22),xRadius:11,yRadius:11).fill()
 image.unlockFocus()
 let bitmap=NSBitmapImageRep(data:image.tiffRepresentation!)!
 let data=bitmap.representation(using:.png,properties:[:])!
 let name=scale==1024 ? "icon_512x512@2x.png":"icon_\(scale)x\(scale).png"
 if scale != 64 { try data.write(to:URL(fileURLWithPath:output).appendingPathComponent(name)) }
 if [32,64,256,512].contains(scale){try data.write(to:URL(fileURLWithPath:output).appendingPathComponent("icon_\(scale/2)x\(scale/2)@2x.png"))}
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
