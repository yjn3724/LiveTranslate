import AppKit

enum Fixtures {
    static let screen = ["夜空に小さな光が見える","風に揺れる青い花","明日もここで会いましょう"]
    static func image(_ text:String,index:Int=0) -> CGImage {
        let w=1280, h=720
        let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
        let b=NSRect(x:0,y:0,width:w,height:h)
        NSGradient(starting:NSColor(calibratedRed:0.03,green:0.09,blue:0.26,alpha:1),ending:NSColor(calibratedRed:0.12,green:0.55,blue:0.66,alpha:1))!.draw(in:b,angle:25)
        for i in 0..<72 {
            NSColor(white:1,alpha:CGFloat(1+i%5)/24).setFill()
            let size=Double(6 + i*13%45)
            ctx.fillEllipse(in:CGRect(x:Double((i*753 + index*9)%w),y:Double(i*329%h),width:size,height:size))
        }
        let label="LIVE  /  日本語テスト"
        (label as NSString).draw(at:NSPoint(x:42,y:630),withAttributes:[.font:NSFont.systemFont(ofSize:24,weight:.semibold),.foregroundColor:NSColor.white])
        let style:[NSAttributedString.Key:Any]=[.font:NSFont(name:"HiraginoSans-W6",size:48) ?? NSFont.systemFont(ofSize:48),.foregroundColor:NSColor.white,.strokeWidth:-3,.strokeColor:NSColor.black]
        let tw=(text as NSString).size(withAttributes:style).width
        (text as NSString).draw(at:NSPoint(x:(1280-tw)/2,y:100),withAttributes:style)
        let im=ctx.makeImage()!
        NSGraphicsContext.restoreGraphicsState()
        return im
    }
}
