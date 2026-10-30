import AppKit
import Foundation
let output=CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath:output,withIntermediateDirectories:true)
for scale in [16,32,64,128,256,512,1024] {
 let image=NSImage(size:NSSize(width:scale,height:scale))
 image.lockFocus()
 let s=CGFloat(scale)/1024
 let transform=NSAffineTransform();transform.scale(by:s);transform.concat()
 NSColor(srgbRed:0.12,green:0.24,blue:0.18,alpha:1).setFill()
 NSBezierPath(roundedRect:NSRect(x:0,y:0,width:1024,height:1024),xRadius:228,yRadius:228).fill()
 NSColor(srgbRed:0.86,green:0.91,blue:0.81,alpha:1).setStroke()
 let roof=NSBezierPath();roof.move(to:NSPoint(x:238,y:510));roof.line(to:NSPoint(x:512,y:756));roof.line(to:NSPoint(x:786,y:510));roof.lineWidth=52;roof.lineCapStyle = .round;roof.lineJoinStyle = .round;roof.stroke()
 let house=NSBezierPath();house.move(to:NSPoint(x:322,y:534));house.line(to:NSPoint(x:322,y:290));house.line(to:NSPoint(x:702,y:290));house.line(to:NSPoint(x:702,y:534));house.lineWidth=46;house.lineCapStyle = .round;house.lineJoinStyle = .round;house.stroke()
 let flame=NSBezierPath();flame.move(to:NSPoint(x:514,y:344));flame.curve(to:NSPoint(x:560,y:473),controlPoint1:NSPoint(x:632,y:364),controlPoint2:NSPoint(x:592,y:428));flame.curve(to:NSPoint(x:513,y:555),controlPoint1:NSPoint(x:516,y:488),controlPoint2:NSPoint(x:542,y:527));flame.curve(to:NSPoint(x:514,y:344),controlPoint1:NSPoint(x:440,y:462),controlPoint2:NSPoint(x:416,y:376));NSColor(srgbRed:0.86,green:0.91,blue:0.81,alpha:1).setFill();flame.fill()
 image.unlockFocus()
 let bitmap=NSBitmapImageRep(data:image.tiffRepresentation!)!
 let data=bitmap.representation(using:.png,properties:[:])!
 let name=scale==1024 ? "icon_512x512@2x.png":"icon_\(scale)x\(scale).png"
 if scale != 64 { try data.write(to:URL(fileURLWithPath:output).appendingPathComponent(name)) }
 if [32,64,256,512].contains(scale){try data.write(to:URL(fileURLWithPath:output).appendingPathComponent("icon_\(scale/2)x\(scale/2)@2x.png"))}
}
