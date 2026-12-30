import AppKit
@main struct Icon {
    static func main() throws {
        let out=URL(fileURLWithPath:".build/LiveTranslate.iconset")
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        for side in [16,32,128,256,512] {
            for scale in 1...2 {
                let pixels=side*scale
                let bm=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bm)
                let factor=CGFloat(pixels)/512
                NSGraphicsContext.current!.cgContext.scaleBy(x:factor,y:factor)
                let base=NSBezierPath(roundedRect:NSRect(x:45,y:45,width:422,height:422),xRadius:97,yRadius:97)
                NSGradient(starting:NSColor(red:0.04,green:0.53,blue:0.71,alpha:1),ending:NSColor(red:0.43,green:0.98,blue:0.79,alpha:1))!.draw(in:base,angle:64)
                let frame=NSRect(x:98,y:149,width:316,height:237)
                let bubble=NSBezierPath(roundedRect:frame,xRadius:56,yRadius:56)
                let tip=NSBezierPath()
                tip.move(to: NSPoint(x:156,y:160));tip.line(to:NSPoint(x:159,y:100));tip.line(to:NSPoint(x:239,y:160));tip.close()
                NSColor(red:0.033,green:0.077,blue:0.148,alpha:1).setFill()
                bubble.fill();tip.fill()
                for (offset,h) in [51,117,87,148,65].enumerated() {
                    let rect=NSRect(x:CGFloat(153+45*offset),y:267-CGFloat(h)/2,width:26,height:CGFloat(h))
                    NSColor(red:0.45,green:0.95,blue:0.85,alpha:1).setFill()
                    NSBezierPath(roundedRect:rect,xRadius:13,yRadius:13).fill()
                }
                NSGraphicsContext.restoreGraphicsState()
                let name="icon_\(side)x\(side)"+(scale==2 ? "@2x.png":".png")
                try bm.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(name))
            }
        }
    }
}
