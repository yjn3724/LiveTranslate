import AppKit
import Speech
import AVFoundation

@main struct Check {
    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        var errors=0
        func check(_ ok: Bool,_ item:String) {
            print(ok ? "PASS" : "FAIL",item)
            if !ok { errors += 1 }
        }
        var router = CaptionRouter()
        let speech=SoundScores(speech:0.8,singing:0.07,music:0.93)
        let song=SoundScores(speech:0.36,singing:0.8,music:0.91)
        let conflict=SoundScores(speech:0.361,singing:0.95,music:0.91)
        let text=Fixtures.screen[0]
        for _ in 0..<2 {router.detector.observe(speech)}
        check(router.detector.scene == .voice && router.voice("お願いします",at:1),"speech over music")
        check(!router.image(text,at:1.1) && !router.image(text,at:1.4),"speech priority")
        for _ in 0..<4 {router.detector.observe(song)}
        check(router.detector.scene == .voice,"four singing observations do not switch")
        router.detector.observe(conflict)
        for _ in 0..<4 {router.detector.observe(song)}
        check(router.detector.scene == .voice,"overlapping speech resets the singing streak")
        router.detector.observe(SoundScores(speech:0.1,singing:0.40))
        for _ in 0..<4 {router.detector.observe(song)}
        check(router.detector.scene == .voice,"singing score exactly 0.40 resets the streak")
        router.detector.observe(song)
        check(router.detector.scene == .song,"fifth clean hit with speech exactly 0.36 switches")
        check(!router.voice("ノイズ",at:2.1) && router.image(text,at:2.1),"singing switches to OCR")
        check(!router.image(text,at:2.4),"screen de-dup")
        router.detector.observe(conflict)
        check(router.detector.scene == .song,"one speech hit does not switch")
        router.detector.observe(conflict)
        check(router.detector.scene == .voice,"two speech hits win even over strong singing")
        for _ in 0..<5 {router.detector.observe(conflict)}
        check(router.detector.scene == .voice,"continued overlap never triggers singing")
        for _ in 0..<3 {router.detector.observe(SoundScores(applause:0.8))}
        check(router.detector.scene == .other,"three applause observations unchanged")
        for _ in 0..<3 {router.detector.observe(SoundScores())}
        check(router.detector.scene == .idle,"three idle observations unchanged")
        router.reset(.lyrics)
        check(!router.voice("できます",at:5) && !router.image(text,at:5) && router.image(text,at:5.3),"manual lyrics")
        router.reset(.voice)
        check(!router.image(text,at:7) && router.voice("話している",at:7),"manual speech")
        check(!ScriptLine.acceptable("NHK  1080P",manual:false),"ignore channel logo")
        let mainLine = "きょうは東京駅に行きます"
        let variant = "きょうは東京駅に行ぎます"
        let nextLine = "右のドアが開きます"
        for mode in [ListeningMode.auto,.lyrics] {
            var screen = CaptionRouter(mode:mode)
            screen.detector.scene = .song
            var at = 0.0
            func observe(_ value:String) -> Bool {
                defer {at+=0.25}
                return screen.image(value,at:at)
            }
            check(!observe(mainLine) && observe(mainLine),"\(mode) first line after two frames")
            var edits=0
            for value in [variant,variant,mainLine,mainLine,"",mainLine,mainLine,variant,variant,variant,mainLine] {
                if observe(value) {edits+=1}
            }
            check(edits==0 && screen.stableScreen==mainLine,"\(mode) ignore OCR flicker and a blank frame")
            check(!observe(variant) && !observe(variant) && !observe(variant) && observe(variant),"\(mode) sustained correction after four frames")
            check(!observe(nextLine) && observe(nextLine),"\(mode) new sentence still takes two frames")
            for _ in 0..<35 {if observe(nextLine) {edits+=1}}
            check(edits==0 && at-screen.lastScreenMatch < 0.3,"\(mode) long line held without reposting")
            for _ in 0..<7 {_ = observe("")}
            check(!observe(nextLine) && observe(nextLine),"\(mode) same line can return after a gap")
            screen.reset(mode)
            check(!observe(variant) && observe(variant),"\(mode) reset discards previous text")
        }
        check(ScriptLine.minorRevision("東京駅から歩いて帰る",of:"東京駅から歩いて戻る"),"one substitution")
        check(ScriptLine.minorRevision("きょうは東京駅行きます",of:mainLine),"one dropped character")
        check(ScriptLine.minorRevision("きょうは京都駅に行きます",of:mainLine),"two changes in a long line")
        check(!ScriptLine.minorRevision("いま",of:"いえ"),"short phrases switch promptly")
        check(!ScriptLine.minorRevision("明日は電車",of:"先週は電車"),"two changes in a short line")
        var handoff=CaptionRouter()
        for frame in 0..<12 { _=handoff.image(mainLine,at:Double(frame)*0.25) }
        check(!handoff.voice("お願いします",at:3),"undecided audio does not interrupt visible text")
        handoff.detector.scene = .voice
        check(handoff.voice("お願いします",at:3.1),"confirmed speech can replace visible lyrics")
        handoff.reset(.auto)
        handoff.detector.scene = .idle
        _=handoff.image(mainLine,at:4)
        _=handoff.image(mainLine,at:4.25)
        check(handoff.voice("お願いします",at:5.6),"idle audio passes after lyrics disappear")
        var frames=OCRFrameGate()
        check([5,5,5,6,7].map{frames.shouldRead($0,allowStill:false)} == [true,false,false,true,true],"one read per movie frame")
        check([8,8,9,9,9,9].map{frames.shouldRead($0,allowStill:true)} == [true,false,true,false,true,false],"skip late capture ticks but confirm a still window once")
        check(LyricCadence(fast:false,mode:.auto).seconds == 0.25,"standard stays at 4 Hz")
        check(LyricCadence(fast:true,mode:.auto).seconds == 0.125 && LyricCadence(fast:true,mode:.lyrics) == .fast,"fast auto and lyrics use 8 Hz")
        check(LyricCadence(fast:true,mode:.voice) == .standard,"speech mode ignores fast lyrics")
        // An exact reference timeline, distinct from benchmarks on real captured frames.
        func updates(_ cadence:LyricCadence, _ samples:[String]) -> [String] {
            var screen=CaptionRouter(mode:.lyrics)
            var result:[String]=[]
            for i in stride(from:0,to:samples.count,by:Int(cadence.seconds*8)) {
                if screen.image(samples[i],at:Double(i)/8) {result.append(samples[i])}
            }
            return result
        }
        let shortLine=Array(repeating:mainLine,count:8) + Array(repeating:variant,count:4) + Array(repeating:nextLine,count:8)
        check(updates(.standard,shortLine) == [mainLine,nextLine],"reproduce a missed 500 ms similar line at 4 Hz")
        check(updates(.fast,shortLine) == [mainLine,variant,nextLine],"500 ms similar line reaches the display at 8 Hz")
        let flicker=Array(repeating:mainLine,count:8) + Array(repeating:variant,count:3) + Array(repeating:mainLine,count:8)
        check(updates(.fast,flicker) == [mainLine],"fast mode still rejects three-frame near-match flicker")
        check(updates(.fast,[mainLine,mainLine,"電車の中です",nextLine,nextLine]) == [mainLine,nextLine],"fast mode still rejects single-frame inserts")
        exit(errors == 0 ? 0 : 1)
    }
}
