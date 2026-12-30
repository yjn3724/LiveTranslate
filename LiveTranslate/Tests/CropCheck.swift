import AppKit
import SwiftUI

@main struct CropCheck {
    @MainActor static func main() throws {
        setbuf(stdout,nil)
        let _ = NSApplication.shared
        var failures=0
        func check(_ ok:Bool,_ what:String) {
            if !ok { failures += 1 }
            print(ok ? "PASS":"FAIL",what)
        }
        let image = Fixtures.image("明日は晴れです")
        let pixelCrop = CGRect(x:245,y:704,width:600,height:16)
        let base = CropLayout(source:CGSize(width:1280,height:720),viewport:CGSize(width:974,height:563),zoom:1,center:.zero)
        let draft=CropDraft(image:image,crop:base.normalized(pixelCrop))
        check(draft.rect == pixelCrop,"bottom 16 px round trip")
        for factor:CGFloat in [0.5,1,2.5,8] {
            draft.magnify(factor)
            let map=draft.layout(CGSize(width:904,height:451))
            let point=map.pixel(CGPoint(x:map.frame.midX,y:map.frame.maxY))
            let shown=map.display(draft.rect)
            check(abs(point.x-640)<0.00001 && abs(point.y-720)<0.00001 && shown.maxY <= 436 && JapaneseOCR.pixels(draft.normalized,in:image)==pixelCrop,"zoom and padding ×\(factor)")
            let top=CGPoint(x:shown.midX,y:shown.minY)
            let bottom=CGPoint(x:shown.midX,y:shown.maxY)
            check(map.action(at:top,crop:pixelCrop) == .resize(0,-1) && map.action(at:bottom,crop:pixelCrop) == .resize(0,1),"both thin edges ×\(factor)")
            check(map.action(at:CGPoint(x:shown.midX,y:shown.midY),crop:pixelCrop) == .move,"thin center moves ×\(factor)")
            let shrunk=map.edited(.resize(0,-1),original:pixelCrop,from:top,to:CGPoint(x:top.x,y:top.y+map.scale*4))
            check(shrunk.height==12 && shrunk.maxY==720,"resize 4 source pixels ×\(factor)")
        }
        let initial=CGRect(x:202,y:541,width:738,height:150)
        let box=base.display(initial)
        let result=base.edited(.draw,original:pixelCrop,from:CGPoint(x:box.maxX,y:box.maxY),to:CGPoint(x:box.minX,y:box.minY))
        check(result==initial,"reverse draw in letterboxed viewport")
        check(base.edited(.draw,original:initial,from:.zero,to:CGPoint(x:2300,y:1000))==base.bounds,"draw clips to image")
        let clamped=base.moved(pixelCrop,dx:5000,dy:200)
        check(clamped.maxX==1280 && clamped.maxY==720 && clamped.size==pixelCrop.size,"move clamps at source edges")
        let minBox=base.edited(.resize(1,1),original:pixelCrop,from:CGPoint(x:880,y:380),to:.zero)
        check(minBox.size==CGSize(width:8,height:6),"corner cannot invert")
        let bilingual=bottomCaptions()
        let line=CGRect(x:450,y:685,width:380,height:35)
        let bottomDraft=CropDraft(image:bilingual,crop:base.normalized(line))
        bottomDraft.magnify(3)
        if !CommandLine.arguments.contains("--geometry-only") {
            let hit=try JapaneseOCR.read(image,crop:base.normalized(initial))
            check(hit.text.contains("晴れ"),"Vision uses the same origin as the selection")
            let one=try JapaneseOCR.read(bilingual,crop:bottomDraft.normalized,preferKana:false)
            check(one.text=="次の駅で降ります","only the bottom Japanese row reaches Vision with kana filtering off")
        }
        let session=Session()
        session.preview=image
        session.active=true
        session.ready=true
        session.liveState="正在识别 · Safari"
        session.setCrop(draft.normalized)
        check(JapaneseOCR.pixels(session.crop,in:image)==pixelCrop,"apply a selection under 2.5 percent tall")
        draft.reset()
        check(JapaneseOCR.pixels(session.crop,in:image)==pixelCrop,"unapplied changes stay local")
        let canvas=CropCanvas(draft)
        canvas.frame=CGRect(x:0,y:0,width:820,height:490)
        let win=NSWindow(contentRect:canvas.frame,styleMask:.titled,backing:.buffered,defer:false)
        win.contentView=canvas
        let map=draft.layout(canvas.frame.size)
        let outer=CGRect(x:50,y:408,width:1100,height:305)
        draft.rect=outer
        func sendDrag(_ a:CGPoint,_ b:CGPoint,_ flags:NSEvent.ModifierFlags=[]) {
            func mouse(_ type:NSEvent.EventType,_ p:CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:canvas.convert(p,to:nil),modifierFlags:flags,timestamp:0,windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            }
            canvas.mouseDown(with:mouse(.leftMouseDown,a))
            canvas.mouseDragged(with:mouse(.leftMouseDragged,b))
            canvas.mouseUp(with:mouse(.leftMouseUp,b))
        }
        let small=map.display(initial)
        sendDrag(CGPoint(x:small.minX,y:small.minY),CGPoint(x:small.maxX,y:small.maxY),.shift)
        check(draft.rect==initial,"Shift-drag redraws inside selection")
        let mid=CGPoint(x:small.midX,y:small.midY)
        sendDrag(mid,CGPoint(x:mid.x+map.scale*7,y:mid.y-map.scale*8))
        check(draft.rect==initial.offsetBy(dx:7,dy:-8),"native drag moves by exact delta")
        let before=draft.rect
        let top=map.display(before)
        sendDrag(CGPoint(x:top.midX,y:top.minY),CGPoint(x:top.midX,y:top.minY+map.scale*8))
        check(draft.rect.maxY==before.maxY && draft.rect.minY==before.minY+8,"native edge drag keeps opposite edge fixed")
        for flags:NSEvent.ModifierFlags in [[],.shift] {
            canvas.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:win.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:126)!)
        }
        check(draft.rect.minY==before.minY+8-11,"pixel nudging with and without Shift")
        draft.magnify(4)
        let prev=draft.rect, oldFrame=draft.layout(canvas.frame.size).frame
        sendDrag(mid,CGPoint(x:mid.x+40,y:mid.y),.option)
        check(draft.rect==prev && abs(draft.layout(canvas.frame.size).frame.minX-oldFrame.minX-40)<0.01,"pan leaves the crop unchanged")
        if CommandLine.arguments.contains("--render") {
            session.setCrop(base.normalized(initial))
            let main=MainView(s:session,edit:{_ in})
            try render(main,668,680,"main")
            try render(main,1060,836,"expanded")
            try render(main,668,480,"short")
            draft.rect=initial
            draft.magnify(1.5)
            let editor=CropEditor(draft:draft,latest:{image},finish:{_ in})
            try render(editor,1010,658,"editor")
            try render(editor,675,375,"compact")
            try render(CropEditor(draft:bottomDraft,latest:{bilingual},finish:{_ in}),1000,540,"bilingual")
        }
        if failures > 0 {exit(1)}
    }

    @MainActor static func bottomCaptions() -> CGImage {
        let ctx=CGContext(data:nil,width:1280,height:720,bitsPerComponent:8,bytesPerRow:0,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
        ctx.draw(Fixtures.image(""),in:CGRect(x:0,y:0,width:1280,height:720))
        let style:[NSAttributedString.Key:Any]=[.font:NSFont(name:"HiraginoSans-W6",size:24)!, .foregroundColor:NSColor.white]
        for (row,text) in ["次の駅で降ります","我在下一站下车"].enumerated() {
            let label = text as NSString
            label.draw(at:CGPoint(x:(1280-label.size(withAttributes:style).width)/2,y:CGFloat(1+row*36)),withAttributes:style)
        }
        return ctx.makeImage()!
    }

    @MainActor static func render<V:View>(_ view:V,_ width:CGFloat,_ height:CGFloat,_ name:String) throws {
        let bounds=CGRect(x:0,y:0,width:width,height:height)
        let win=NSWindow(contentRect:bounds,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        let host=NSHostingController(rootView:view)
        host.sizingOptions=[]
        win.contentViewController=host
        win.setContentSize(bounds.size)
        win.appearance=NSAppearance(named:.darkAqua)
        win.contentView!.layoutSubtreeIfNeeded()
        let ns=host.view
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(width),pixelsHigh:Int(height),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        rep.size=bounds.size
        ns.cacheDisplay(in:ns.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/crop-"+name+".png"))
        print("RENDER",name,ns.bounds)
    }
}
