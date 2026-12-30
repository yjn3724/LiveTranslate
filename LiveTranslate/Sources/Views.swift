import SwiftUI
import AppKit
import AVFoundation

let accent=Color(red:0.39,green:0.90,blue:0.79)
let muted=Color(red:0.66,green:0.71,blue:0.81)
let ink=Color(red:0.055,green:0.074,blue:0.115)
private let panel=Color(red:0.095,green:0.121,blue:0.176)

extension View {
    func card(_ tint:Color=panel) -> some View {
        background(RoundedRectangle(cornerRadius:15).fill(tint))
        .overlay(RoundedRectangle(cornerRadius:15).stroke(.white.opacity(0.08),lineWidth:1))
    }
}

struct PillButton:ButtonStyle {
    var fill:Color
    var strong=false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.semibold))
            .foregroundStyle(strong ? ink : .white)
            .padding(.horizontal,16).frame(height:39)
            .background(RoundedRectangle(cornerRadius:11).fill(fill))
            .opacity(enabled ? (configuration.isPressed ? 0.65:1) : 0.36)
    }
}
struct WaveLogo:View {
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:13).fill(LinearGradient(colors:[accent,Color(red:0.22,green:0.75,blue:0.88)],startPoint:.topLeading,endPoint:.bottomTrailing))
            HStack(spacing:3.3) {
                ForEach([11,23,16,28,12],id:\.self) { h in
                    Capsule().fill(ink).frame(width:3.3,height:CGFloat(h))
                }
            }
        }.frame(width:45,height:45)
    }
}
struct ModeBar:View {
    @ObservedObject var session:Session
    var body:some View {
        HStack(spacing:4) {
            ForEach(ListeningMode.allCases,id:\.self) { option in
                let selected=option==session.mode
                Button {session.changeMode(option)} label:{
                    Label(option.rawValue,systemImage:option.icon).font(.system(size:13,weight:.medium))
                        .frame(maxWidth:.infinity).frame(height:34)
                        .background(RoundedRectangle(cornerRadius:9).fill(selected ? accent.opacity(0.16):.clear))
                        .foregroundStyle(selected ? accent:muted)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(4).background(.black.opacity(0.22),in:RoundedRectangle(cornerRadius:12))
    }
}

struct RegionView:View {
    @ObservedObject var s:Session
    let edit: (CGImage) -> Void
    private func relative(_ value:DragGesture.Value,_ frame:CGRect)->CGRect {
        let a=value.startLocation, b=value.location
        let r=CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y)).intersection(frame)
        guard !r.isNull else {return .zero}
        return CGRect(x:(r.minX-frame.minX)/frame.width,y:(r.minY-frame.minY)/frame.height,width:r.width/frame.width,height:r.height/frame.height)
    }
    var body:some View {
        GeometryReader { geo in
            let box=CGRect(origin:.zero,size:geo.size)
            ZStack {
                Color.black.opacity(0.34)
                if let image=s.preview {
                    let frame=AVMakeRect(aspectRatio:CGSize(width:image.width,height:image.height),insideRect:box)
                    let crop=s.dragging ?? s.crop
                    let r=CGRect(x:frame.minX+frame.width*crop.minX,y:frame.minY+frame.height*crop.minY,width:frame.width*crop.width,height:frame.height*crop.height)
                    Image(decorative:image,scale:1).resizable().aspectRatio(contentMode:.fit)
                    if s.mode != .voice {
                        Path { p in p.addRect(frame);p.addRect(r) }.fill(Color.black.opacity(0.32),style:FillStyle(eoFill:true))
                        Rectangle().stroke(accent,style:StrokeStyle(lineWidth:1.7,dash:[6,3]))
                            .frame(width:r.width,height:r.height).position(x:r.midX,y:r.midY)
                    }
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture(count:2) { if s.mode != .voice { edit(image) } }
                        .gesture(DragGesture(minimumDistance:4)
                        .onChanged { v in if s.mode != .voice {s.dragging=relative(v,frame)} }
                        .onEnded { v in
                            if s.mode != .voice {s.setCrop(relative(v,frame))}
                            s.dragging=nil
                        })
                } else {
                    VStack(spacing:12) {
                        Image(systemName:"macwindow.on.rectangle").font(.system(size:32,weight:.light)).foregroundStyle(accent)
                        Text("选择播放窗口后，画面会显示在这里").font(.system(size:13,weight:.medium))
                        Text("在预览上拖动，框住日文歌词").font(.system(size:12)).foregroundStyle(muted)
                    }
                }
            }
        }.clipped().clipShape(RoundedRectangle(cornerRadius:11))
    }
}

struct Monitor:View {
    @ObservedObject var s:Session
    func meter(_ name:String,_ strength:Double,_ color:Color) -> some View {
        HStack(spacing:10) {
            Text(name).foregroundStyle(muted)
            GeometryReader {g in
                Capsule().fill(.white.opacity(0.07))
                Capsule().fill(color).frame(width:max(1,g.size.width * min(1,strength)))
            }.frame(height:5)
        }.font(.system(size:12))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("声音检测").font(.system(size:13,weight:.semibold))
                Spacer()
                Text(s.active ? s.scene.rawValue : "待机").foregroundStyle(accent).font(.system(size:12))
            }
            meter("音量",s.level,accent)
            meter("讲话",s.scores.speech,.cyan)
            meter("歌声",s.scores.singing,.purple)
            meter("音乐",s.scores.music,.orange)
            Divider()
            HStack {Text("画面识别");Spacer();Text(s.ocrTime.map{"\($0) ms"} ?? "—").monospacedDigit()}
            HStack {Text("文本翻译");Spacer();Text(s.cached ? "缓存" : s.mtTime.map{"\($0) ms"} ?? "—").monospacedDigit()}
        }.font(.system(size:12)).foregroundStyle(muted).padding(16)
    }
}

struct MainView:View {
    @ObservedObject var s:Session
    let edit: (CGImage) -> Void
    var body:some View {
        ViewThatFits(in:.vertical) {
            dashboard
            ScrollView { dashboard }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .background(LinearGradient(colors:[Color(red:0.078,green:0.104,blue:0.156),ink],startPoint:.topLeading,endPoint:.bottomTrailing))
        .preferredColorScheme(.dark)
    }
    private var dashboard:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:13) {
                WaveLogo()
                VStack(alignment:.leading,spacing:4) {
                    Text("LiveTranslate").font(.system(size:21,weight:.bold,design:.rounded))
                    Text("日语  →  简体中文").font(.system(size:12)).foregroundStyle(muted)
                }
                Spacer()
                HStack(spacing:7) {
                    Circle().fill(s.ready ? accent : Color.orange).frame(width:7,height:7)
                    Text(s.ready ? "离线翻译已就绪" : "等待翻译语言包").font(.system(size:12))
                }.padding(.horizontal,12).padding(.vertical,7).background(.white.opacity(0.06),in:Capsule())
                Button {s.settings.toggle()} label:{ Image(systemName:"slider.horizontal.3").font(.system(size:16)).padding(9) }
                    .buttonStyle(.plain).help("字幕外观").accessibilityLabel("字幕外观")
                    .popover(isPresented:$s.settings,arrowEdge:.bottom){Appearance(s:s)}
            }
            ModeBar(session:s)
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Circle().fill(s.active ? accent:muted).frame(width:7,height:7)
                        Text(s.filePlaying && s.active ? "静音回放 · " + time(s.playbackTime) + " / " + time(s.fileLength) : s.liveState).lineLimit(1).font(.system(size:12,weight:.medium))
                        Spacer()
                        Button {
                            if let image = s.preview { edit(image) }
                        } label: {
                            Label("精细框选",systemImage:"plus.magnifyingglass")
                                .font(.system(size:12,weight:.semibold)).fixedSize()
                        }.buttonStyle(.plain).foregroundStyle(accent)
                            .disabled(s.mode == .voice || s.preview == nil)
                            .help("放大画面并调整歌词范围，也可以双击预览")
                        Button {s.setCrop(JapaneseOCR.suggested)} label: {
                            Image(systemName:"arrow.counterclockwise").frame(width:22,height:18)
                        }.buttonStyle(.plain).foregroundStyle(muted)
                            .disabled(s.mode == .voice).help("重置歌词区").accessibilityLabel("重置歌词区")
                    }
                    RegionView(s:s,edit:edit).frame(minHeight:179,idealHeight:179,maxHeight:.infinity)
                }.padding(13).card()
                Monitor(s:s).frame(width:207).frame(maxHeight:.infinity).card()
            }.frame(minHeight:232,idealHeight:232,maxHeight:.infinity)
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Label("字幕预览",systemImage:"captions.bubble").font(.system(size:13,weight:.semibold))
                    if let kind=s.channel {
                        Text(kind.rawValue + (s.provisional ? " · 草稿":"")).font(.system(size:11)).foregroundStyle(accent)
                    }
                    Spacer()
                    if s.mode != .voice {
                        Toggle(isOn:$s.fastLyrics) {
                            Label("快歌",systemImage:"forward.fill").font(.system(size:12,weight:.medium))
                        }
                        .toggleStyle(.switch).controlSize(.small).tint(accent)
                        .help("每秒最多读取 8 帧，加快歌词换行。会增加本机负载。")
                        .accessibilityLabel("快歌模式")
                        Divider().frame(height:15).padding(.horizontal,4)
                    }
                    Toggle("悬浮字幕",isOn:$s.showOverlay).toggleStyle(.switch).controlSize(.small).font(.system(size:12))
                        .onChange(of:s.showOverlay){s.onOverlayChange()}
                }
                Spacer(minLength:0)
                if s.japanese.isEmpty {
                    Text(s.active ? "正在等待日语对白或歌词…" : "听到日语，或识别到画面歌词后显示字幕")
                        .font(.system(size:15,weight:.medium)).foregroundStyle(muted).frame(maxWidth:.infinity)
                } else {
                    Text(s.japanese).font(.system(size:14)).foregroundStyle(muted).lineLimit(2)
                        .minimumScaleFactor(0.8).textSelection(.enabled)
                    Text(s.chinese.isEmpty ? (s.ready ? "翻译中…" : "仅显示日文 · 等待语言包") : s.chinese)
                        .font(.system(size:19,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.7)
                        .foregroundStyle(s.overlayColor).textSelection(.enabled)
                }
                Spacer(minLength:0)
            }.frame(height:112).padding(.horizontal,17).padding(.vertical,10).card()
            if !s.ready {
                HStack {
                    Text("请在系统设置的「语言与地区 → 翻译语言」下载日文和简体中文。")
                        .font(.system(size:12)).foregroundStyle(.orange)
                    Spacer()
                    Button("重新检测"){ Task {await s.refresh()} }.controlSize(.small)
                }
            }
            HStack(spacing:10) {
                if s.active || s.busy {
                    Button {s.stop()} label:{Label(s.busy ? "取消" : "停止",systemImage:"stop.fill").frame(minWidth:100)}
                        .buttonStyle(PillButton(fill:Color(red:0.89,green:0.27,blue:0.32)))
                } else {
                    Button {s.startPicker()} label:{Label("选择窗口并开始",systemImage:"rectangle.on.rectangle")}
                        .buttonStyle(PillButton(fill:accent,strong:true))
                    Button {s.selectVideo()} label:{Label("本地视频",systemImage:"film")}
                        .buttonStyle(PillButton(fill:.white.opacity(0.10))).help("读取视频原始画面与音轨，在应用内静音测试")
                    Button {s.launch(filter:nil)} label:{Label("画面自检",systemImage:"play.circle")}
                        .buttonStyle(PillButton(fill:.white.opacity(0.10)))
                        .disabled(s.mode == .voice)
                        .help("在自动或歌词模式下测试日文画面与翻译，无需共享窗口。")
                }
                Spacer()
                Button {s.detail.toggle()} label:{Label("诊断",systemImage:"waveform.path.ecg.rectangle")}
                    .buttonStyle(.plain).foregroundStyle(muted)
                    .popover(isPresented:$s.detail) { diagnostics }
            }
            if !s.filename.isEmpty && !s.active && !s.busy {
                HStack {
                    Text(s.filename).lineLimit(1).truncationMode(.middle).frame(maxWidth:240,alignment:.leading)
                    Spacer()
                    Text("起点")
                    TextField("分:秒",text:$s.fileStart).frame(width:68)
                    Button("从这里重播"){s.runFile()}
                    Button {s.currentFile=nil;s.filename="";s.fileStart=""} label:{Image(systemName:"xmark.circle")}
                        .buttonStyle(.plain).help("移除本次视频引用")
                }.font(.system(size:12)).foregroundStyle(muted)
            }
            HStack(spacing:7){
                Image(systemName:s.notice.isEmpty ? "lock.shield" : "info.circle")
                Text(s.notice.isEmpty ? hint : s.notice)
                    .lineLimit(2).fixedSize(horizontal:false,vertical:true)
            }.font(.system(size:12)).foregroundStyle(s.notice.isEmpty ? muted : accent)
        }.foregroundStyle(.white).padding(22)
    }

    func time(_ sec:Double)->String { String(format:"%02d:%02d",Int(sec)/60,Int(sec)%60) }
    var hint:String {
        if s.filePlaying {return "直接读取本地音轨，不会外放。双击预览可放大框选日文。"}
        if s.warming {return "正在预热日文识别，首次使用可能需要一点时间。"}
        if s.busy && !s.demo {return "在目标窗口左上角的共享菜单里选择「共享此窗口」。"}
        if s.active && !s.demo {return "双击预览可放大框选歌词。仅采集选定窗口及所属应用声音，请静音同一浏览器的其他标签页。"}
        return "本机处理，不录麦克风，不保存直播音视频和字幕。"
    }

    var diagnostics:some View {
        VStack(alignment:.leading,spacing:13) {
            Text("本机诊断").font(.headline)
            Text("日语转写  \(s.speechAvailable ? "可用" : "未就绪")     OCR  \(s.warm ? "已预热" : "准备中")     翻译  \(s.ready ? "可用" : "未就绪")")
            Divider()
            Text("语音识别原文").foregroundStyle(.secondary)
            Text(s.asrRaw.isEmpty ? "—" : s.asrRaw).lineLimit(5).textSelection(.enabled)
            Text("歌词区逐帧识别（稳定后上屏）").foregroundStyle(.secondary)
            Text(s.ocrRaw.isEmpty ? "—" : s.ocrRaw).lineLimit(3).textSelection(.enabled)
            Text("掌声或欢呼  \(Int(s.scores.applause*100))%      已确认字幕  \(s.count) 条")
            Text("耗时仅计算单次识别或翻译，不含等待断句。").font(.caption).foregroundStyle(.secondary)
        }.frame(width:350,alignment:.leading).padding(20)
    }
}

struct Appearance:View {
    @ObservedObject var s:Session
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            Text("悬浮字幕").font(.headline)
            Toggle("双语画面只取最像日文的一行",isOn:$s.kanaFilter)
                .onChange(of:s.kanaFilter){s.setCrop(s.crop)}
            Text("双语片源建议开启。两行日文或纯汉字歌词可关闭后重新框选。").font(.caption).foregroundStyle(.secondary)
            Toggle("同时显示日文原文",isOn:$s.showSource)
            Toggle("鼠标穿透",isOn:$s.passThrough)
            Text("关闭穿透后可拖动字幕窗口").font(.caption).foregroundStyle(.secondary)
            if NSScreen.screens.count>1 {
                Picker("显示器",selection:$s.screenIndex) {
                    Text("跟随控制台").tag(0)
                    ForEach(Array(NSScreen.screens.enumerated()),id:\.offset) { index,display in
                        Text(display.localizedName).tag(index+1)
                    }
                }
            }
            Picker("位置",selection:$s.position) {Text("顶部").tag(0);Text("底部").tag(1)}.pickerStyle(.segmented)
            Picker("译文颜色",selection:$s.colorIndex) {Text("白色").tag(0);Text("暖黄").tag(1);Text("薄荷").tag(2)}.pickerStyle(.segmented)
            Toggle("译文使用衬线字体",isOn:$s.serif)
            Slider(value:$s.pointSize,in:18...44,step:1) { Text("字号 \(Int(s.pointSize))") }
            Slider(value:$s.shade,in:0...0.95) { Text("底色深度") }
        }.frame(width:275).padding(20)
        .onChange(of:s.passThrough){s.onOverlayChange()}
        .onChange(of:s.position){s.onOverlayChange()}
        .onChange(of:s.screenIndex){s.onOverlayChange()}
    }
}
struct FloatingCaptions:View {
    @ObservedObject var s:Session
    var body:some View {
        VStack(spacing:6) {
            if s.showSource || s.chinese.isEmpty {
                Text(s.japanese).font(.system(size:s.chinese.isEmpty ? s.pointSize:s.pointSize*0.72,weight:.medium))
                    .foregroundStyle(.white.opacity(0.94)).lineLimit(2)
            }
            if !s.chinese.isEmpty {
                Text(s.chinese).foregroundStyle(s.overlayColor)
                    .font(.system(size:s.pointSize,weight:.bold,design:s.serif ? .serif : .default)).lineLimit(2)
            }
        }.multilineTextAlignment(.center).minimumScaleFactor(0.66)
        .shadow(color:.black,radius:2,y:1)
        .padding(.horizontal,24).padding(.vertical,15)
        .background(.black.opacity(s.shade),in:RoundedRectangle(cornerRadius:14))
        .frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
