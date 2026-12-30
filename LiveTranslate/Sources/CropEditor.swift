import AppKit
import SwiftUI

// All editing uses integral source pixels with a top-left origin. Zoom and pan never change the crop.
struct CropLayout {
    let bounds: CGRect
    let frame: CGRect
    let scale: CGFloat

    init(source: CGSize, viewport: CGSize, zoom: CGFloat, center: CGPoint) {
        let bounds = CGRect(origin:.zero,size:source)
        self.bounds = bounds
        let pad: CGFloat = 16
        let factor = min(max(1,viewport.width-2*pad)/source.width,
                         max(1,viewport.height-2*pad)/source.height) * zoom
        scale = factor
        func origin(_ focus:CGFloat, _ length:CGFloat, _ space:CGFloat) -> CGFloat {
            let span = length*factor
            if span <= space-2*pad { return (space-span)/2 }
            return max(space-pad-span, min(pad, space/2-focus*factor))
        }
        frame = CGRect(x:origin(center.x,source.width,viewport.width),
                       y:origin(center.y,source.height,viewport.height),
                       width:source.width*factor,height:source.height*factor)
    }
    func pixel(_ point:CGPoint) -> CGPoint {
        CGPoint(x:(point.x-frame.minX)/scale, y:(point.y-frame.minY)/scale)
    }
    func display(_ rect:CGRect) -> CGRect {
        CGRect(x:frame.minX+rect.minX*scale,y:frame.minY+rect.minY*scale,
               width:rect.width*scale,height:rect.height*scale)
    }
    func normalized(_ rect:CGRect) -> CGRect {
        CGRect(x:rect.minX/bounds.width,y:rect.minY/bounds.height,
               width:rect.width/bounds.width,height:rect.height/bounds.height)
    }
    enum Action: Equatable {
        case draw, move, pan, resize(Int,Int)
    }
    func action(at p:CGPoint, crop:CGRect) -> Action {
        let r = display(crop)
        func edge(_ value:CGFloat, _ a:CGFloat, _ b:CGFloat) -> Int {
            let d = min(abs(value-a),abs(value-b))
            // Keep the middle of even a very thin selection available for moving.
            if d > 7 || (value>a && value<b && d>(b-a)*0.28) { return 0 }
            return abs(value-a) < abs(value-b) ? -1 : 1
        }
        if r.insetBy(dx:-7,dy:-7).contains(p) {
            let x = edge(p.x,r.minX,r.maxX), y = edge(p.y,r.minY,r.maxY)
            if x != 0 || y != 0 {return .resize(x,y)}
            if r.contains(p) {return .move}
        }
        return .draw
    }
    func moved(_ r:CGRect, dx:CGFloat, dy:CGFloat) -> CGRect {
        CGRect(x:max(0,min(bounds.width-r.width,(r.minX+dx).rounded())),
               y:max(0,min(bounds.height-r.height,(r.minY+dy).rounded())),
               width:r.width,height:r.height)
    }
    func edited(_ action:Action, original r:CGRect, from a:CGPoint, to b:CGPoint) -> CGRect {
        let dx = ((b.x-a.x)/scale).rounded(), dy = ((b.y-a.y)/scale).rounded()
        switch action {
        case .draw:
            let start = pixel(a), end = pixel(b)
            let drawn = CGRect(x:min(start.x,end.x).rounded(), y:min(start.y,end.y).rounded(),
                               width:abs(start.x.rounded()-end.x.rounded()),
                               height:abs(start.y.rounded()-end.y.rounded())).intersection(bounds)
            return drawn.width >= 8 && drawn.height >= 6 ? drawn : r
        case .move:
            return moved(r,dx:dx,dy:dy)
        case .resize(let x,let y):
            let l = x < 0 ? max(0,min(r.maxX-8,r.minX+dx)) : r.minX
            let t = y < 0 ? max(0,min(r.maxY-6,r.minY+dy)) : r.minY
            let right = x > 0 ? min(bounds.width,max(l+8,r.maxX+dx)) : r.maxX
            let bottom = y > 0 ? min(bounds.height,max(t+6,r.maxY+dy)) : r.maxY
            return CGRect(x:l,y:t,width:right-l,height:bottom-t)
        case .pan: return r
        }
    }
}

@MainActor final class CropDraft: ObservableObject {
    @Published private(set) var image:CGImage
    @Published var rect:CGRect
    @Published var zoom:CGFloat = 1
    @Published var center:CGPoint
    var size:CGSize { CGSize(width:image.width,height:image.height) }
    var normalized:CGRect { layout(size).normalized(rect) }
    var midpoint:CGPoint { CGPoint(x:rect.midX,y:rect.midY) }

    init(image:CGImage, crop:CGRect) {
        self.image = image
        let box = JapaneseOCR.pixels(crop,in:image)
        rect = box.width >= 8 && box.height >= 6 ? box : JapaneseOCR.pixels(JapaneseOCR.suggested,in:image)
        center = CGPoint(x:CGFloat(image.width)/2,y:CGFloat(image.height)/2)
    }
    func layout(_ area:CGSize) -> CropLayout {
        CropLayout(source:size,viewport:area,zoom:zoom,center:center)
    }
    func update(_ next:CGImage) {
        let crop = normalized
        image = next
        rect = JapaneseOCR.pixels(crop,in:next)
        center = midpoint
    }
    func magnify(_ value:CGFloat) {
        zoom = min(8,max(0.5,value))
        center = midpoint
    }
    func reset() {
        rect = JapaneseOCR.pixels(JapaneseOCR.suggested,in:image)
        magnify(1)
    }
}

private struct CropSurface:NSViewRepresentable {
    @ObservedObject var draft:CropDraft
    func makeNSView(context:Context) -> CropCanvas { CropCanvas(draft) }
    func updateNSView(_ view:CropCanvas,context:Context) {
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for:view)
    }
}

final class CropCanvas:NSView {
    private let draft:CropDraft
    private var drag:(action:CropLayout.Action, start:CGPoint, rect:CGRect, layout:CropLayout)?
    private var layout:CropLayout { draft.layout(bounds.size) }
    override var isFlipped:Bool {true}
    override var acceptsFirstResponder:Bool {true}

    init(_ draft:CropDraft) {
        self.draft=draft
        super.init(frame:.zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("歌词框选画面")
    }
    required init?(coder:NSCoder){fatalError()}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            self.window?.makeFirstResponder(self)
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        let map = layout
        let r = map.display(draft.rect)
        NSColor(white:0.027,alpha:1).setFill()
        bounds.fill()
        let image = NSImage(cgImage:draft.image,size:draft.size)
        image.cacheMode = .never
        image.draw(in:map.frame,from:.zero,operation:.sourceOver,fraction:1,
                   respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high.rawValue])
        let mask = NSBezierPath(rect:map.frame)
        mask.appendRect(r)
        mask.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.46).setFill()
        mask.fill()
        let line = NSBezierPath(rect:r.insetBy(dx:-0.8,dy:-0.8))
        let mint = NSColor(calibratedRed:0.39,green:0.90,blue:0.79,alpha:1)
        NSColor.black.withAlphaComponent(0.8).setStroke()
        line.lineWidth = 3
        line.stroke()
        mint.setStroke()
        line.lineWidth = 1.5
        line.stroke()
        // Place handles outside the text. The image always has a draggable gutter.
        for i in -1...1 {
            for j in -1...1 where i != 0 || j != 0 {
                let x=r.midX + CGFloat(i)*(r.width/2+2), y=r.midY+CGFloat(j)*(r.height/2+2)
                let grip = NSBezierPath(roundedRect:CGRect(x:x-3.5,y:y-3.5,width:7,height:7),xRadius:2,yRadius:2)
                mint.setFill()
                grip.fill()
                NSColor.black.withAlphaComponent(0.75).setStroke()
                grip.stroke()
            }
        }
    }
    override func resetCursorRects() {
        let r=layout.display(draft.rect)
        func add(_ rect:CGRect,_ cursor:NSCursor) {
            let visible=rect.intersection(bounds)
            if !visible.isEmpty {addCursorRect(visible,cursor:cursor)}
        }
        add(bounds,.crosshair)
        add(r,.openHand)
        for x in [r.minX,r.maxX] { add(CGRect(x:x-5,y:r.minY-5,width:10,height:r.height+10),.resizeLeftRight) }
        for y in [r.minY,r.maxY] { add(CGRect(x:r.minX-5,y:y-5,width:r.width+10,height:10),.resizeUpDown) }
    }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow,from:nil)
        let action:CropLayout.Action
        if event.modifierFlags.contains(.option) {action = .pan}
        else if event.modifierFlags.contains(.shift) {action = .draw}
        else {action = layout.action(at:p,crop:draft.rect)}
        drag = (action,p,draft.rect,layout)
    }
    override func mouseDragged(with event:NSEvent) {
        guard let d = drag else {return}
        let p = convert(event.locationInWindow,from:nil)
        if d.action == .pan {
            pan(d.layout,dx:p.x-d.start.x,dy:p.y-d.start.y)
        } else {
            draft.rect=d.layout.edited(d.action,original:d.rect,from:d.start,to:p)
        }
    }
    override func mouseUp(with event:NSEvent) {
        mouseDragged(with:event)
        drag=nil
    }
    private func pan(_ map:CropLayout,dx:CGFloat,dy:CGFloat) {
        draft.center = map.pixel(CGPoint(x:bounds.midX-dx,y:bounds.midY-dy))
    }
    override func scrollWheel(with event:NSEvent) {
        guard drag == nil else {return}
        let factor:CGFloat = event.hasPreciseScrollingDeltas ? 1 : 16
        if event.modifierFlags.contains(.command) {
            zoom(by:exp(event.scrollingDeltaY*factor*0.008),event:event)
        } else {
            pan(layout,dx:event.scrollingDeltaX*factor,dy:event.scrollingDeltaY*factor)
        }
    }
    override func magnify(with event:NSEvent) {
        zoom(by:1+event.magnification,event:event)
    }
    private func zoom(by scale:CGFloat,event:NSEvent) {
        guard drag == nil else {return}
        let anchor = convert(event.locationInWindow,from:nil)
        let before = layout.pixel(anchor)
        draft.zoom = max(0.5,min(8,draft.zoom*scale))
        let factor = layout.scale
        draft.center=CGPoint(x:before.x+(bounds.midX-anchor.x)/factor,
                             y:before.y+(bounds.midY-anchor.y)/factor)
    }
    override func keyDown(with event:NSEvent) {
        let step:CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: draft.rect = layout.moved(draft.rect,dx:-step,dy:0)
        case 124: draft.rect = layout.moved(draft.rect,dx:step,dy:0)
        case 125: draft.rect = layout.moved(draft.rect,dx:0,dy:step)
        case 126: draft.rect = layout.moved(draft.rect,dx:0,dy:-step)
        default: super.keyDown(with:event)
        }
    }
}

struct CropEditor:View {
    @ObservedObject var draft:CropDraft
    let latest:() -> CGImage?
    let finish:(Bool) -> Void

    var body:some View {
        VStack(spacing:14) {
            HStack(spacing:12) {
                Label("精细框选",systemImage:"viewfinder").font(.system(size:16,weight:.semibold))
                Button {
                    if let next = latest() {draft.update(next)}
                } label:{
                    Label("取最新画面",systemImage:"arrow.clockwise")
                }.help("仅定格预览，识别和播放会继续")
                Spacer(minLength:6)
                Button { draft.magnify(draft.zoom-0.5) } label:{Image(systemName:"minus.magnifyingglass")}
                    .keyboardShortcut("-",modifiers:.command).disabled(draft.zoom <= 0.5).help("缩小")
                Slider(value:Binding(get:{draft.zoom},set:{draft.magnify($0)}),in:0.5...8)
                    .frame(minWidth:86, idealWidth:135, maxWidth:180).tint(accent)
                    .accessibilityLabel("画面缩放")
                Button { draft.magnify(draft.zoom+0.5) } label:{Image(systemName:"plus.magnifyingglass")}
                    .keyboardShortcut("=",modifiers:.command).disabled(draft.zoom >= 8).help("放大")
                Text(String(format:"%.1f×",draft.zoom)).monospacedDigit().frame(width:42)
                Button("适合窗口"){draft.magnify(1)}.keyboardShortcut("0",modifiers:.command)
            }.controlSize(.regular)
            CropSurface(draft:draft)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .clipShape(RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(.white.opacity(0.1)))
            HStack {
                Text("拖框内移动，拖边缘调大小。⇧ 拖动重画，⌥ 拖动画面。")
                Spacer()
                Text("\(Int(draft.rect.width)) × \(Int(draft.rect.height)) px").monospacedDigit().foregroundStyle(accent)
            }.font(.system(size:12)).foregroundStyle(muted)
            HStack(spacing:12) {
                Button("重置歌词区") {draft.reset()}
                Text("方向键微调 1 像素，按住 ⇧ 移动 10 像素").font(.system(size:12)).foregroundStyle(muted)
                Spacer()
                Button("取消"){finish(false)}.keyboardShortcut(.cancelAction)
                Button("应用选区"){finish(true)}
                    .buttonStyle(PillButton(fill:accent,strong:true)).keyboardShortcut(.defaultAction)
            }
        }.padding(18).foregroundStyle(.white).background(ink).preferredColorScheme(.dark)
    }
}
