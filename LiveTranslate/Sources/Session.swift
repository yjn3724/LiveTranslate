import AppKit
import UniformTypeIdentifiers
import SwiftUI
import ScreenCaptureKit
import Speech
import Combine

@MainActor
final class Session: ObservableObject {
    let translator=JapaneseTranslation()
    let picker=WindowPicker()
    @Published var dragging:CGRect?
    @Published var settings=false
    @Published var detail=false
    @Published var ready=false
    @Published var speechAvailable=false
    @Published var warm=false
    @Published var warming=true
    @Published var active=false
    @Published var busy=false
    @Published var demo=false
    @Published var playbackTime:Double=0
    @Published var filePlaying=false
    @Published var fileStart=""
    @Published var fileLength=0.0
    @Published var filename=""
    var currentFile:URL?
    var clipEndHold:Double=2
    func selectVideo() {
        let open=NSOpenPanel()
        open.title="选择本地日语视频"
        open.message="以原速静音分析视频，使用原始画面和音轨。"
        open.allowedContentTypes=[.movie,.video]+["mkv","mp4","mov","m4v","ts","webm","avi"].compactMap{UTType(filenameExtension:$0)}
        open.allowsOtherFileTypes=true
        open.allowsMultipleSelection=false
        guard open.runModal() == .OK, let url=open.url else {return}
        currentFile=url;filename=url.lastPathComponent
        runFile()
    }
    func runFile() {
        guard let url=currentFile else{return}
        let fields=fileStart.split(separator:":").map{Double($0)}
        guard fields.count<4,fields.compactMap({$0}).count==fields.count else {notice="请填写秒数，或按 05:30 格式填写";return}
        let t=fields.reduce(0.0){$0*60+($1 ?? 0)}
        guard t.isFinite && t>=0 else {notice="起点时间无效";return}
        launch(filter:nil,file:url,from:t)
    }
    @Published var notice=""
    @Published var windowName=""
    @Published var preview:CGImage?
    @Published var crop=JapaneseOCR.suggested
    @Published var japanese=""
    @Published var chinese=""
    @Published var channel:Channel?
    @Published var provisional=false
    @Published var mode:ListeningMode = .auto
    @Published var fastLyrics=false {
        didSet { if fastLyrics != oldValue {updateCadence()} }
    }
    private var cadence:LyricCadence { LyricCadence(fast:fastLyrics,mode:mode) }
    @Published var scene=Scene.idle
    @Published var level:Double=0
    @Published var scores=SoundScores()
    @Published var ocrTime:Int?
    @Published var mtTime:Int?
    @Published var ocrRaw=""
    @Published var asrRaw=""
    @Published var count=0
    @Published var cached=false
    @Published var kanaFilter=true
    @Published var showSource=true
    @Published var showOverlay=true
    @Published var passThrough=true
    @Published var pointSize=28.0
    @Published var shade=0.78
    @Published var colorIndex=0
    @Published var serif=false
    @Published var screenIndex=0
    @Published var position=1
    @Published var liveState="等待选择窗口"
    var onOverlayChange:()->Void = {}
    var onFocus:()->Void = {}
    var overlayColor:Color { [Color.white,Color(red:0.99,green:0.88,blue:0.48),Color(red:0.52,green:0.97,blue:0.88)][colorIndex] }
    private var router=CaptionRouter()
    private var audio:NativeAudio?
    private var feed:WindowFeed?
    private let playback=FilmDecoder()
    private var runID=0
    private var cropID=0
    private var revision=0
    private(set) var lastTranslationID=0
    private(set) var lastTranslationSource:Channel?
    private(set) var lastTranslationWasDraft=false
    private(set) var lastConfirmedID=0
    private func translatedFinal() {
        if !provisional && !chinese.isEmpty {lastConfirmedID=lastTranslationID}
    }
    private(set) var demoLineAt:Double = 0
    private var lastDraft = -100.0
    private var lastSound = -100.0
    private var ocrPending=false
    private var draftTask:Task<Void,Never>?
    private var displayTask:Task<Void,Never>?
    private var lyricFallback:Task<Void,Never>?
    private var sourceTask:Task<Void,Never>?
    private var warmTask:Task<Void,Never>?
    private var loop:Task<Void,Never>?
    private var expiry:Task<Void,Never>?
    private var lastChunkAt = -100.0
    private var frameNumber=0
    private var beforeDemo:CGRect?
    private var frameGate=OCRFrameGate()

    init(){
        picker.onCancel = { [weak self] err in
            guard let self else {return}
            self.busy=false
            self.notice=err ?? ""
            self.liveState="等待选择窗口"
            self.onFocus()
        }
        picker.onChoice = { [weak self] filter in self?.launch(filter:filter) }
        warmTask = Task { [weak self] in
            guard let self else {return}
            self.speechAvailable = await NativeAudio.available()
            await self.refresh()
            let example=Fixtures.image("テスト")
            self.warm=await Task.detached(priority:.utility) {
                (try? JapaneseOCR.read(example,crop:JapaneseOCR.suggested)) != nil
            }.value
            self.warming=false
            if !self.warm {self.notice="无法预热日文 OCR，可继续使用语音识别"}
            while !Task.isCancelled {
                try? await Task.sleep(for:.seconds(8))
                if !self.ready {await self.refresh()}
            }
        }
    }
    func refresh() async {
        let was=ready
        ready=await translator.prepare()
        if !was && ready && active && !japanese.isEmpty { requestTranslation(japanese) }
    }
    private func updateCadence() {
        playback.cadence=cadence
        guard let feed else {return}
        Task { [weak self] in
            guard let self, self.feed === feed else {return}
            do { try await feed.setCadence(self.cadence) }
            catch {
                guard self.feed === feed else {return}
                self.notice="未能调整画面采样速度，请停止后重新选择窗口。"
            }
        }
    }
    func changeMode(_ next:ListeningMode) {
        guard next != mode else {return}
        mode=next
        updateCadence()
        router.reset(next)
        clearDisplay()
        resetFrameCounter()
    }
    func setCrop(_ selected:CGRect) {
        let rect=selected.intersection(CGRect(x:0,y:0,width:1,height:1))
        guard !rect.isEmpty else {return}
        if let image = preview {
            let pixels = JapaneseOCR.pixels(rect,in:image)
            guard pixels.width >= 8 && pixels.height >= 6 else {return}
        }
        crop=rect;cropID+=1
        resetFrameCounter()
        router.reset(mode);ocrRaw=""
        if channel == .lyrics {clearDisplay()}
    }
    func startPicker() {
        guard !busy && !active else {return}
        notice="";busy=true;liveState="请点选播放窗口"
        picker.show()
    }
    private func resetFrameCounter() { frameGate=OCRFrameGate() }
    func launch(filter:SCContentFilter?,file:URL?=nil,from startTime:Double=0,seconds:Double?=nil) {
        guard !active else {return}
        let testing=filter == nil && file == nil
        filePlaying=file != nil;playbackTime=startTime
        let id=runID+1;runID=id
        demo=testing;busy=true;notice="";count=0
        router=CaptionRouter();router.mode=mode
        lastSound = -100;lastDraft = -100;lastChunkAt = -100
        resetFrameCounter()
        if testing {beforeDemo=crop;crop=JapaneseOCR.suggested}
        windowName=testing ? "本地测试" : file?.lastPathComponent ?? (filter?.includedWindows.first?.owningApplication?.applicationName ?? "选定窗口")
        liveState="正在准备识别…"
        sourceTask=Task { [weak self] in
            guard let self else {return}
            await self.refresh()
            guard self.runID == id else {return}
            if (testing || file != nil) && self.mode != .voice {
                self.liveState="正在预热日文 OCR…"
                while self.warming && self.runID == id && !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(75))
                }
                guard self.runID == id && !Task.isCancelled else {return}
                if !self.warm {self.stop("日文 OCR 不可用，请检查系统语言资源"); return}
                self.liveState="正在准备日语识别…"
            }
            if testing {
                self.active=true; self.busy=false
                self.liveState="画面自检 · 不采集屏幕或音频"
                self.beginLoop(id)
                do { try await self.runDemo(id) }
                catch is CancellationError {return}
                catch { if self.runID==id {self.stop("画面自检失败。"+error.localizedDescription)} }
                return
            }
            let decoder=NativeAudio()
            decoder.onSpeech={ [weak self] speech in
                DispatchQueue.main.async { guard let self,self.runID == id else{return};self.listen(speech) }
            }
            decoder.onProblem={ [weak self] note in
                DispatchQueue.main.async { if self?.runID == id {self?.notice=note} }
            }
            decoder.onLevel={ [weak self] power in
                DispatchQueue.main.async { if self?.runID == id {self?.level=power;self?.lastChunkAt=clockNow()} }
            }
            decoder.onSound={ [weak self] result in
                DispatchQueue.main.async {
                    guard let self,self.runID == id else{return}
                    self.scores=result;self.router.detector.observe(result)
                    self.scene=self.router.detector.scene;self.lastSound=clockNow()
                }
            }
            do {
                try await decoder.prepare()
                guard self.runID==id else { await decoder.finish();return }
                self.audio=decoder;self.speechAvailable=true
            } catch {
                guard self.runID == id else {return}
                self.notice=error.localizedDescription
                self.speechAvailable=false
                self.changeMode(.lyrics)
            }
            if let filter {
                let capture=WindowFeed(self.audio,frame:{ [weak self] frame in
                    DispatchQueue.main.async {
                        if self?.runID == id {self?.receive(frame)}
                    }
                },failed:{ [weak self] error in
                    DispatchQueue.main.async { if self?.runID == id {self?.stop("采集结束。"+error)} }
                })
                do {
                    try await capture.start(filter,cadence:self.cadence)
                    guard self.runID == id else {await capture.stop();return}
                    self.feed=capture
                    self.updateCadence()
                } catch {
                    await capture.stop()
                    if self.runID == id {self.stop("请重新选择播放窗口。"+error.localizedDescription)}
                    return
                }
            }
            self.active=true;self.busy=false
            self.liveState="正在识别 · "+self.windowName
            self.beginLoop(id)
            self.onOverlayChange()
            if let file {
                do {
                    let duration=try await Film.asset(file.path).load(.duration).seconds
                    guard duration.isFinite, duration>startTime else {throw LocalError("起点超出视频时长或格式不受支持")}
                    guard self.runID==id else {return}
                    self.fileLength=duration
                    self.liveState="本地视频 · 静音"
                    self.playback.cadence=self.cadence
                    try await self.playback.replay(file.path,from:startTime,seconds:min(seconds ?? duration,duration-startTime),audio:self.audio) { [weak self] image, pts in
                        DispatchQueue.main.async {
                            guard let self,self.runID==id else{return}
                            self.playbackTime=pts
                            self.receive(image)
                        }
                    }
                    guard self.runID==id else {return}
                    await self.audio?.finish(flush:true)
                    guard self.runID==id else {return}
                    self.audio=nil
                    try await Task.sleep(for:.seconds(self.clipEndHold))
                    if self.runID==id {self.stop("视频测试结束。未保存原片或字幕。")}
                } catch {
                    if self.runID==id {self.stop("视频无法读取。"+error.localizedDescription)}
                }
            }
        }
    }
    private func runDemo(_ id:Int) async throws {
        guard id==runID else {return}
        if mode != .voice {
            // The demo uses original test cards, not a recording of a performance.
            router.detector=SceneDetector();scene = .idle;level=0
            for (i,t) in Fixtures.screen.enumerated() {
                for j in 0..<10 {
                    try Task.checkCancellation()
                    guard id==runID else {return}
                    if j==0 {demoLineAt=clockNow()}
                    receive(Fixtures.image(t,index:i*10+j))
                    try await Task.sleep(for:.milliseconds(290))
                }
            }
        }
        if runID == id {stop("画面自检结束 · 只使用内置日文测试卡")}
    }
    private func receive(_ image:CGImage) {
        preview=image;frameNumber+=1
        // Capture and file playback both use the selected 4 or 8 Hz cadence.
        // Start with the actual new image instead of skipping one when timer phases drift.
        // The existing loop still handles stalls, clock updates and a static window.
        if active {cycle(runID)}
    }
    private func beginLoop(_ id:Int) {
        loop=Task { [weak self] in
            while !Task.isCancelled {
                guard let self,self.runID==id else {return}
                self.cycle(id)
                try? await Task.sleep(for:.milliseconds(250))
            }
        }
    }
    private func cycle(_ id:Int) {
        if clockNow()-lastChunkAt > 0.6 && level != 0 {level=0}
        if clockNow()-lastSound > 3 && scene != .idle {
            scene = .idle;router.detector=SceneDetector();scores=SoundScores()
        }
        guard !warming,!ocrPending,mode != .voice,let image=preview else {return}
        guard frameGate.shouldRead(frameNumber,allowStill:!filePlaying) else {return}
        let rect=crop, region=cropID, filterKana=kanaFilter
        ocrPending=true
        Task { [weak self] in
            let hit=await Task.detached(priority:.userInitiated){try? JapaneseOCR.read(image,crop:rect,preferKana:filterKana)}.value
            guard let self, self.runID == id else {return}
            self.ocrPending=false
            guard self.cropID == region, self.mode != .voice else {return}
            guard let hit else {self.notice="画面识别失败，请重新框选";return}
            self.ocrRaw=hit.text
            self.ocrTime=hit.millis
            if self.router.image(hit.text,at:clockNow()) { self.accept(hit.text,.lyrics,partial:false) }
        }
    }
    private func listen(_ item:Recognized) {
        asrRaw=item.text
        guard active,mode != .lyrics else {return}
        draftTask?.cancel()
        if item.final { publishSpeech(item);return }
        guard ScriptLine.key(item.text).count>=4 else {return}
        // SpeechAnalyzer often sends several one-character revisions in a few ms.
        // Coalesce a burst, rather than showing the first unfinished word.
        let pause=max(0.085,min(0.26,0.34-(clockNow()-lastDraft)))
        draftTask=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(pause))} catch {return}
            guard let self,self.active,self.mode != .lyrics else {return}
            self.lastDraft=clockNow()
            self.publishSpeech(item)
        }
    }
    private func publishSpeech(_ item:Recognized) {
        let page = SpeechPage.visible(item.text)
        if router.voice(page,at:clockNow()) {accept(page,.voice,partial:!item.final)}
        else if item.final && channel == .voice && ScriptLine.key(page)==ScriptLine.key(japanese) {
            if provisional {
                if japanese != page {accept(page,.voice,partial:false)}
                else {provisional=false;count+=1; translatedFinal()}
            }
        }
    }
    private func accept(_ text:String,_ source:Channel,partial:Bool) {
        let same = source == channel && source == .voice && provisional && text.hasPrefix(japanese.prefix(3))
        // During a lyric change keep the old pair on screen until the next pair is ready.
        let pair = ready && source == .lyrics
        if !pair || channel != .lyrics {
            japanese = pair ? "" : text
            if !same || !partial {chinese="";mtTime=nil;cached=false}
        }
        channel=source;provisional=partial
        if !partial {count+=1}
        if ready { requestTranslation(text, pair:pair) }
        else {cancelTranslation()}
        onOverlayChange()
        expiry?.cancel()
        expiry=Task { [weak self] in
            var delay=6.0
            while !Task.isCancelled {
                do {try await Task.sleep(for:.seconds(delay))} catch {return}
                guard let self else {return}
                // Long lines can remain visible beyond six seconds, without retranslation.
                if self.channel == .lyrics {
                    delay = self.router.lastScreenMatch + 1.25 - clockNow()
                    if delay > 0 {continue}
                }
                self.clearDisplay()
                return
            }
        }
    }
    private func cancelTranslation() {
        revision+=1
        displayTask?.cancel()
        lyricFallback?.cancel()
    }
    private func showUntranslatedLyric(_ text:String) {
        japanese=text;chinese="";mtTime=nil;cached=false
        onOverlayChange()
    }
    private func requestTranslation(_ text:String, pair:Bool=false) {
        cancelTranslation()
        let rev=revision
        if pair {
            // Slow or unavailable translation must not hold the previous line indefinitely.
            lyricFallback=Task { [weak self] in
                do {try await Task.sleep(for:.milliseconds(500))} catch {return}
                guard let self,self.active,self.revision==rev,!Task.isCancelled else {return}
                self.showUntranslatedLyric(text)
            }
        }
        displayTask=Task { [weak self] in
            guard let self else {return}
            let start=clockNow()
            do {
                let (zh,hit)=try await self.translator.translate(text)
                guard self.revision==rev, self.active else {return}
                self.lyricFallback?.cancel()
                if pair { self.japanese=text }
                self.chinese=zh; self.cached=hit;self.mtTime=ms(clockNow()-start)
                self.lastTranslationID+=1;self.lastTranslationSource=self.channel
                self.lastTranslationWasDraft=self.provisional
                self.translatedFinal()
                self.onOverlayChange()
            } catch {
                guard !Task.isCancelled,self.revision==rev,self.active else {return}
                self.lyricFallback?.cancel()
                if pair {self.showUntranslatedLyric(text)}
                self.notice="翻译失败。"+error.localizedDescription
            }
        }
    }
    func clearDisplay() {
        cancelTranslation();draftTask?.cancel();expiry?.cancel()
        japanese="";chinese="";channel=nil;provisional=false
        onOverlayChange()
    }
    func stop(_ note:String="") {
        runID+=1;sourceTask?.cancel();loop?.cancel()
        let old=feed, oldAudio=audio
        feed=nil; audio=nil
        dragging=nil
        if let beforeDemo {crop=beforeDemo;self.beforeDemo=nil}
        active=false;busy=false;demo=false;filePlaying=false
        picker.close()
        Task { await old?.stop();await oldAudio?.finish() }
        clearDisplay()
        router=CaptionRouter()
        translator.reset()
        preview=nil;level=0;scene = .idle;scores=SoundScores()
        asrRaw="";ocrRaw="";ocrTime=nil;mtTime=nil;ocrPending=false
        liveState="等待选择窗口";windowName="";notice=note
    }
}
