import Foundation
import AppKit
/// Exercise the production Session and the actual audio + visuals from a user-selected file.
/// Only counts and timestamps are logged. Text is shown only when explicitly requested.
@main struct VerifyClip {
    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        _=NSApplication.shared
        let args=CommandLine.arguments
        guard args.count >= 4, let start=Double(args[2]),let seconds=Double(args[3]) else {throw LocalError("Usage: FilmCheck file start seconds [auto|voice|lyrics] [--inspect]")}
        let session=Session()
        session.fastLyrics=args.contains("--fast-lyrics")
        let inspect=args.contains("--inspect")
        if args.contains("voice"){session.changeMode(.voice)}
        if args.contains("lyrics"){session.changeMode(.lyrics)}
        if args.contains("--bottom") {session.setCrop(CGRect(x:0.02,y:0.862,width:0.96,height:0.106))}
        if args.contains("--watch-lyrics") {
            var shown = ""
            session.onOverlayChange = { [weak session] in
                guard let s=session,s.active else {return}
                if s.channel == .lyrics && !s.japanese.isEmpty {
                    let id=String(s.lastTranslationID)
                    let signal=s.chinese.isEmpty ? "source only" : "paired"
                    let entry=id+signal
                    if shown != entry {
                        print(String(format:"%6.2f",s.playbackTime),"OCR display",id,signal)
                        shown=entry
                    }
                } else if !shown.isEmpty {
                    print(String(format:"%6.2f",s.playbackTime),"OCR display ended")
                    shown=""
                }
            }
        }
        session.launch(filter:nil,file:URL(fileURLWithPath:args[1]),from:start,seconds:seconds)
        let t=clockNow()
        var lastText="",prevScene=Scene.idle,changes=0, lines=0, finals=0, updates=0, translated=0,muted=0,twolines=0,seen=Set<String>()
        var elapsed=[Int](),currentTime=start, longest=0, rawLongest=0, voiced=0, read=0
        var lastConfirmed=0, lastMT=0, hits=0
        var maxOCR=0
        var lastChannel:Channel?
        while session.busy || session.active {
            if clockNow()-t>seconds+100 {session.stop("timeout");break}
            if session.scene != prevScene {
                print(String(format:"%6.2f",session.playbackTime),"scene",session.scene.rawValue)
                prevScene=session.scene;changes+=1
            }
            if let ms=session.ocrTime {maxOCR=max(maxOCR,ms)}
            if let channel=session.channel, channel != lastChannel {
                print(String(format:"%6.2f",session.playbackTime),"source",channel.rawValue)
                lastChannel=channel
            }
            if lastConfirmed != session.lastConfirmedID {
                lastConfirmed=session.lastConfirmedID
                if session.lastTranslationSource == .lyrics {read+=1}else{voiced+=1}
            }
            if lastMT != session.lastTranslationID {
                lastMT=session.lastTranslationID
                if session.cached {hits+=1} else if let n=session.mtTime {elapsed.append(n)}
                translated+=1
            }
            if !session.japanese.isEmpty {
                let key=[session.japanese,session.chinese,session.provisional.description].joined(separator:"/")
                if lastText != key {
                    let ja=session.japanese, zh=session.chinese
                    let at=String(format:"%6.2f",session.playbackTime)
                    let ocr=session.channel == .lyrics
                    if !ocr {longest=max(ja.count,longest);rawLongest=max(session.asrRaw.count,rawLongest)}
                    if ocr && seen.insert(ja).inserted {
                        lines+=1
                        if ja.contains("\n") {twolines+=1}
                        if !ScriptLine.hasKana(ja){muted+=1}
                    }
                    if !ocr && session.provisional {updates+=1}
                    if !ocr && !session.provisional && seen.insert(ja).inserted {finals+=1}
                    let desc=ocr ? "screen" : (session.provisional ? "draft":"voice")
                    if inspect && !session.provisional { print(at,desc,ja.prefix(4),ja.count,"chars",zh.isEmpty ? "—" : String(zh.prefix(4)),"zh",zh.count) }
                    lastText=key
                }
            }
            currentTime=max(currentTime,session.playbackTime)
            try await Task.sleep(for:.milliseconds(30))
        }
        print(session.notice)
        print("media interval",start,"..",currentTime,"seconds. Wall",Int(clockNow()-t))
        print("longest ASR",rawLongest,"visible",longest,"translated final events (speech/screen)",voiced,read)
        print("scene transitions",changes,"different OCR",lines,"two rows",twolines,"no kana",muted,"drafts",updates,"different speech finals",finals,"zh updates",translated)
        print("peak observed OCR",maxOCR,"ms · cache hits",hits)
        if !elapsed.isEmpty {print("translation time p50",elapsed.sorted()[elapsed.count/2],"ms / max",elapsed.max()!,"ms")}
        if currentTime<start+seconds-1 || (lines + finals + updates == 0) {exit(1)}
        if !session.ready || translated==0 {exit(2)}
        if args.contains("--both") && (voiced==0 || read==0) {exit(3)}
    }
}
