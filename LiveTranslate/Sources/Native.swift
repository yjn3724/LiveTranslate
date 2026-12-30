import Foundation
import Translation
import Speech
import SoundAnalysis
import AVFoundation
import Vision
import CoreImage
import CoreMedia

func clockNow() -> Double { ProcessInfo.processInfo.systemUptime }
func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
struct LocalError: LocalizedError {
    var message: String
    init(_ text:String) { message = text }
    var errorDescription:String? { message }
}

@MainActor
final class JapaneseTranslation {
    private var session: TranslationSession?
    private var memory: [String:String] = [:]
    private var order: [String] = []
    private let source = Locale.Language(identifier:"ja")
    private let target = Locale.Language(identifier:"zh-Hans")
    var isReady: Bool { session != nil }
    func prepare() async -> Bool {
        let status: LanguageAvailability.Status
        if #available(macOS 26.4, *) {
            status = await LanguageAvailability(preferredStrategy:.lowLatency).status(from:source,to:target)
        } else {
            status = await LanguageAvailability().status(from:source,to:target)
        }
        guard status == .installed else { session = nil; return false }
        if session == nil {
            if #available(macOS 26.4, *) {
                session = TranslationSession(installedSource:source,target:target,preferredStrategy:.lowLatency)
            } else {
                session = TranslationSession(installedSource:source,target:target)
            }
        }
        return true
    }
    func translate(_ text:String) async throws -> (String,Bool) {
        let key = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if let hit = memory[key] { return (hit,true) }
        guard let session else { throw LocalError("请先安装日语与简体中文翻译包") }
        let reply = try await session.translate(key)
        try Task.checkCancellation()
        let zh = reply.targetText.trimmingCharacters(in:.whitespacesAndNewlines)
        if !zh.isEmpty && memory[key] == nil {
            if order.count >= 160 { memory.removeValue(forKey:order.removeFirst()) }
            order.append(key); memory[key] = zh
        }
        return (zh,false)
    }
    func reset() { order.removeAll(); memory.removeAll() }
}

struct Recognized {
    let text:String
    let final:Bool
    let onset:Double
    let end:Double
}

/// All calls to feed are serialized by the sample output queue. Speech and
/// SoundAnalysis consume the same audio and never read the microphone.
final class NativeAudio: NSObject, SNResultsObserving, @unchecked Sendable {
    private var analyzer: SpeechAnalyzer?
    private var task: Task<Void,Never>?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var conversion: AVAudioConverter?
    private var dest: AVAudioFormat!
    private var classifier: SNAudioStreamAnalyzer?
    private var cursor:Int64 = 0
    private var lastLevel = -1.0
    private var finishing = false
    private let lock = NSLock()
    var onSpeech: (Recognized) -> Void = { _ in }
    var onSound: (SoundScores) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }
    var onProblem: (String) -> Void = { _ in }

    static func available() async -> Bool {
        guard SpeechTranscriber.isAvailable else {return false}
        return await SpeechTranscriber.installedLocales.contains { $0.identifier.hasPrefix("ja") }
    }
    func prepare() async throws {
        guard await Self.available() else { throw LocalError("本机没有安装日语听写资源，仍可使用歌词模式") }
        let stt = SpeechTranscriber(locale:Locale(identifier:"ja-JP"),preset:.progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules:[stt])
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[stt]) else {
            throw LocalError("系统未返回支持的音频格式")
        }
        dest = fmt
        self.analyzer = analyzer
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier:.version1)
            request.windowDuration = CMTime(seconds:2, preferredTimescale:600)
            request.overlapFactor = 0.75
            let classifier = SNAudioStreamAnalyzer(format:fmt)
            try classifier.add(request,withObserver:self)
            self.classifier = classifier
        } catch { onProblem("声音分类暂不可用，可手动选择模式。"+error.localizedDescription) }
        let (stream,input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingNewest(300))
        continuation = input
        task = Task { [weak self] in
            do {
                for try await r in stt.results {
                    if Task.isCancelled { break }
                    let text = String(r.text.characters).trimmingCharacters(in:.whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    self?.onSpeech(Recognized(text:text,final:r.isFinal,onset:r.range.start.seconds,end:r.range.end.seconds))
                }
            } catch { if !Task.isCancelled { self?.onProblem("日语转写中断。"+error.localizedDescription) } }
        }
        do {
            try await analyzer.prepareToAnalyze(in:fmt)
            try await analyzer.start(inputSequence:stream)
        } catch { await finish(); throw error }
    }
    func feed(_ source:AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !finishing,let dest,source.frameLength > 0 else {return}
        if conversion?.inputFormat != source.format {
            conversion = AVAudioConverter(from:source.format,to:dest)
            conversion?.primeMethod = .none
        }
        let capacity = AVAudioFrameCount(ceil(Double(source.frameLength)*dest.sampleRate/source.format.sampleRate)+128)
        guard let conv=conversion, let pcm = AVAudioPCMBuffer(pcmFormat:dest,frameCapacity:capacity) else {
            onProblem("音频重采样器无法初始化");return
        }
        var err:NSError?, sent = false
        let status = conv.convert(to:pcm,error:&err) { _,state in
            if sent { state.pointee = .noDataNow; return nil }
            sent = true; state.pointee = .haveData; return source
        }
        if status == .error {onProblem(err?.localizedDescription ?? "音频转换失败");return}
        guard pcm.frameLength > 0 else {return}
        let now=clockNow()
        if now-lastLevel > 0.12 {
            lastLevel = now
            let power:Double
            var total = 0.0
            let n=Int(pcm.frameLength)
            if let data=pcm.int16ChannelData?[0] {
                for i in 0..<n { let x=Double(data[i])/32768;total += x*x }
            } else if let data=pcm.floatChannelData?[0] {
                for i in 0..<n {let x=Double(data[i]);total += x*x}
            }
            power = sqrt(total/Double(n)); onLevel(min(1,power*7))
        }
        classifier?.analyze(pcm,atAudioFramePosition:cursor)
        cursor += Int64(pcm.frameLength)
        if case .dropped = continuation?.yield(AnalyzerInput(buffer:pcm)) {onProblem("音频处理积压，跳过过期帧")}
    }
    func feedSample(_ sample: CMSampleBuffer) {
        guard let desc = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc),
              let fmt=AVAudioFormat(streamDescription:asbd) else {return}
        do {
            try sample.withAudioBufferList { list, _ in
                guard let source = AVAudioPCMBuffer(pcmFormat:fmt,bufferListNoCopy:list.unsafePointer,deallocator:nil) else {return}
                self.feed(source)
            }
        } catch { onProblem(error.localizedDescription) }
    }
    private func shutInput() {
        lock.lock(); defer {lock.unlock()}
        finishing = true
        classifier?.completeAnalysis()
        classifier?.removeAllRequests()
        classifier = nil
        continuation?.finish(); continuation = nil
    }
    func finish(flush:Bool=false) async {
        shutInput()
        if let analyzer {
            if flush { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
            else { task?.cancel(); await analyzer.cancelAndFinishNow() }
        }
        if flush {await task?.value}
        task?.cancel();task = nil;analyzer = nil
    }
    func request(_ request:SNRequest,didProduce result:SNResult) {
        guard let r=result as? SNClassificationResult else { return }
        func score(_ key:String)->Double { r.classification(forIdentifier:key)?.confidence ?? 0 }
        var value=SoundScores()
        value.speech=score("speech")
        value.singing=max(score("singing"),score("choir_singing"),score("rapping"))
        value.music=score("music")
        value.applause=max(score("cheering"),score("applause"))
        onSound(value)
    }
    func request(_ request:SNRequest,didFailWithError error:Error) { onProblem("分类失败。"+error.localizedDescription) }
    func requestDidComplete(_ request:SNRequest) {}
}

struct TextHit {
    var text:String
    var millis:Int
    var confidence:Float
}

enum JapaneseOCR {
    // Normalized crop in the source window, top-left origin, including any black bars.
    static let suggested = CGRect(x:0.045,y:0.725,width:0.91,height:0.245)
    // Round each edge independently to keep exact pixel boundaries after normalization.
    static func pixels(_ crop:CGRect, in image:CGImage)->CGRect {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let l = (crop.minX*w).rounded(), t = (crop.minY*h).rounded()
        return CGRect(x:l,y:t,width:(crop.maxX*w).rounded()-l,height:(crop.maxY*h).rounded()-t)
            .intersection(CGRect(x:0,y:0,width:w,height:h))
    }
    static func read(_ image: CGImage, crop:CGRect, preferKana:Bool=true) throws -> TextHit {
        let start = clockNow()
        let rect = pixels(crop,in:image)
        guard let roi=image.cropping(to:rect) else { throw LocalError("歌词区域无效，请重新框选") }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["ja-JP"]
        req.usesLanguageCorrection = true
        req.minimumTextHeight = 0.038
        try VNImageRequestHandler(cgImage:roi,options:[:]).perform([req])
        let items = (req.results ?? []).compactMap { r -> (String, CGRect, Float)? in
            guard let best=r.topCandidates(1).first, best.confidence >= 0.30 else {return nil}
            let text=best.string.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty, r.boundingBox.width>0.014 else {return nil}
            return (text, r.boundingBox, best.confidence)
        }.sorted {$0.1.midY > $1.1.midY}
        // Join split blocks on the same baseline. Bilingual recordings sometimes
        // reverse the order of the two languages between speech and song.
        typealias Block = (String,CGRect,Float)
        var rows=[[Block]]()
        for item in items {
            if let idx=rows.firstIndex(where:{ row in
                guard let r=row.first?.1 else {return false}
                return abs(r.midY-item.1.midY)<0.50*min(r.height,item.1.height)
            }) {rows[idx].append(item)}
            else {rows.append([item])}
        }
        var lines=[Block]()
        for row in rows {
            let parts=row.sorted { $0.1.minX<$1.1.minX }
            let text=parts.map{$0.0}.joined(separator:" ")
            guard ScriptLine.acceptable(text,manual:true) else {continue}
            let pos=parts.reduce(CGRect.null){$0.union($1.1)}
            guard pos.minX < 0.82 && pos.maxX > 0.18 else {continue}
            lines.append((text,pos,parts.map{$0.2}.max() ?? 0))
        }
        if preferKana {
            // Choose ONE Japanese line in bilingual material. Kana count is
            // more stable than bounding-box size when the second line has ruby.
            let plausible=lines.filter{ScriptLine.hasKana($0.0)}
            func rowScore(_ row:Block)->Double {
                let n=Double(ScriptLine.kanaCount(row.0))
                let content=Double(max(1,ScriptLine.key(row.0).count))
                return n + 2.0*n/content + Double(row.2)*0.4
            }
            lines=plausible.max{rowScore($0)<rowScore($1)}.map{[$0]} ?? []
        }
        let largest=lines.map{$0.1.height}.max() ?? 0
        let selected=lines.filter{$0.1.height>=largest*0.60}
            .sorted{$0.1.width*$0.1.height > $1.1.width*$1.1.height}.prefix(2)
            .sorted{$0.1.midY > $1.1.midY}
        return TextHit(text:selected.map{$0.0}.joined(separator:"\n"),millis:ms(clockNow()-start),confidence:selected.map{$0.2}.min() ?? 0)
    }
}
