import Foundation

enum ListeningMode: String, CaseIterable {
    case auto = "自动", voice = "讲话", lyrics = "歌词"
    var icon: String { switch self {
    case .auto: return "waveform.and.magnifyingglass"
    case .voice: return "waveform"
    case .lyrics: return "text.viewfinder"
    } }
}
/// The same OCR confirmation rules run on a denser sequence of real frames.
enum LyricCadence: Int32 {
    case standard = 4
    case fast = 8

    init(fast:Bool, mode:ListeningMode) {
        self = fast && mode != .voice ? .fast : .standard
    }
    var seconds:Double { 1.0 / Double(rawValue) }
}

enum Channel: String { case voice = "语音", lyrics = "画面" }
struct SoundScores {
    var speech: Double = 0
    var singing: Double = 0
    var music: Double = 0
    var applause: Double = 0
}
enum Scene: String {
    case voice = "讲话", song = "演唱", other = "伴奏或掌声", idle = "等待声音"

    var requiredObservations: Int {
        switch self {
        case .song: return 5
        case .voice: return 2
        case .other, .idle: return 3
        }
    }
}

/// Event classes can overlap. Music alone never overrides speech.
struct SceneDetector {
    var scene: Scene = .idle
    private var pending: Scene = .idle
    private var count = 0
    mutating func observe(_ scores: SoundScores) {
        let next: Scene
        // A simultaneous speech hit breaks the singing streak, even over music.
        if scores.speech > 0.36 { next = .voice }
        else if scores.singing > 0.40 && scores.speech <= 0.36 { next = .song }
        else if scores.applause > 0.50 || scores.music > 0.65 { next = .other }
        else { next = .idle }
        if next != pending { pending = next; count = 0 }
        count += 1
        if count >= next.requiredObservations { scene = next }
    }
}

struct ScriptLine {
    static func kanaCount(_ text:String) -> Int {
        text.unicodeScalars.filter{ (0x3041...0x3096).contains($0.value) || (0x30a1...0x30fa).contains($0.value) }.count
    }
    static func hasKana(_ text:String) -> Bool { kanaCount(text)>0 }
    static func key(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.lowercased()
            .components(separatedBy: .whitespacesAndNewlines.union(.punctuationCharacters)).joined()
    }
    // Compare normalized, bounded OCR keys against the displayed line, never a rolling
    // chain of near matches. A replacement counts as one deletion and one insertion.
    static func minorRevision(_ key:String, of accepted:String) -> Bool {
        let length = min(key.count,accepted.count)
        guard length >= 5 else {return false}
        let limit = length >= 10 ? 2 : 1
        guard abs(key.count-accepted.count) <= limit else {return false}
        let edits = key.difference(from:accepted)
        return max(edits.removals.count,edits.insertions.count) <= limit
    }
    static func acceptable(_ text: String, manual: Bool) -> Bool {
        let key = key(text)
        guard key.count >= 2, key.count < 120 else { return false }
        let kana = hasKana(key)
        let kanji = key.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) }
        guard kana || (kanji && (manual || key.count >= 4)) else { return false }
        if !manual, ["nhk総合","紅白歌合戦","紅白歌合戰","チャンネル","まもなく放送","プレミアム","字幕設定"].contains(where:key.contains) { return false }
        return true
    }
}

/// A timer tick without a fresh video frame is not a second OCR observation.
/// ScreenCaptureKit can also supply just one image for a static window.
struct OCRFrameGate {
    private var lastFrame = -1
    private var ticks = 0
    mutating func shouldRead(_ frame:Int, allowStill:Bool) -> Bool {
        if frame != lastFrame {
            lastFrame = frame
            ticks = 0
            return true
        }
        ticks += 1
        return allowStill && ticks == 2
    }
}

/// Use two observations for a new line and four for a small correction to visible lyrics.
struct CaptionRouter {
    var mode: ListeningMode = .auto
    var detector = SceneDetector()
    private(set) var chosen: Channel?
    private var candidate = ""
    private var hits = 0
    private var previousFrame = -100.0
    private var lastLyric = -100.0
    private var lastUtterance = -100.0
    private var shown = ""
    private var lastShown = -100.0
    private(set) var stableScreen = ""
    private var confirmedImage=""
    private(set) var lastScreenMatch = -100.0
    private var staticSince = -100.0
    mutating func reset(_ newMode: ListeningMode) {
        let keep = detector
        self = CaptionRouter()
        mode = newMode
        detector = keep
    }
    mutating func image(_ raw: String, at now: Double) -> Bool {
        guard mode != .voice else { return false }
        // Keep a confirmed line through brief occlusion or a missed OCR frame.
        if now - lastScreenMatch >= 1.4 {
            confirmedImage = ""
            stableScreen = ""
        }
        guard ScriptLine.acceptable(raw, manual:mode == .lyrics) else {
            hits = 0; candidate = ""
            return false
        }
        let key = ScriptLine.key(raw)
        if key == candidate && now - previousFrame < 1.4 { hits += 1 }
        else { candidate = key; hits = 1; staticSince = now }
        previousFrame = now
        let displaying = chosen == .lyrics && !confirmedImage.isEmpty
        let minor = displaying && key != confirmedImage && ScriptLine.minorRevision(key,of:confirmedImage)
        if displaying && (key == confirmedImage || minor) &&
            (mode == .lyrics || detector.scene == .song || now - staticSince <= 9) {
            lastScreenMatch = now
        }
        guard hits >= (minor ? 4 : 2) else { return false }
        stableScreen = raw
        if mode == .auto {
            if detector.scene != .song && (now - lastUtterance < 1.3 || detector.scene == .voice) { return false }
            if now - staticSince > 9 { return false }
        }
        guard confirmedImage != key || chosen != .lyrics else {return false}
        let returning = confirmedImage.isEmpty && now - lastLyric > 1.5
        confirmedImage=key
        lastScreenMatch = now
        lastLyric = now
        if returning && chosen == .lyrics { shown = "" }
        return admit(key, source:.lyrics, at:now)
    }
    mutating func voice(_ raw: String, at now: Double) -> Bool {
        guard mode != .lyrics, ScriptLine.key(raw).count > 1 else { return false }
        if mode == .auto {
            if detector.scene == .song || detector.scene == .other { return false }
            // While the classifier is undecided, an actively observed line takes
            // priority over an isolated speech hypothesis. Confirmed speech wins.
            if detector.scene != .voice && chosen == .lyrics && now - lastScreenMatch < 1.2 { return false }
        }
        lastUtterance = now
        return admit(ScriptLine.key(raw), source:.voice, at:now)
    }
    private mutating func admit(_ text:String, source:Channel, at now:Double) -> Bool {
        guard chosen != source || shown != text || now - lastShown > 6 else { return false }
        chosen = source; shown = text; lastShown = now
        return true
    }
}

/// Apple may keep revising a long continuous utterance. Show its latest readable
/// clause, retaining the old clause until enough of the next one has arrived.
/// Raw text remains available in diagnostics. No corrections based on clip content.
enum SpeechPage {
    static func visible(_ text:String)->String {
        var s=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard s.count>34 else {return s}
        // Prefer sentence boundaries. For longer unpunctuated stretches, try commas.
        for group in ["。！？!?\n", "、，,"] {
            if s.count <= 34 {break}
            let glyphs=Array(s)
            let offsets = glyphs.indices.filter {group.contains(glyphs[$0]) && $0+1<glyphs.count}
            let split = offsets.first{glyphs.count-$0-1 <= 32 && glyphs.count-$0-1 >= 6}
                     ?? offsets.last{glyphs.count-$0-1 >= 6}
            if let split {
                s=String(glyphs[(split+1)...]).trimmingCharacters(in:.whitespacesAndNewlines)
            }
        }
        if s.count>46 {
            let glyphs=Array(s)
            let first=glyphs.count-36, last=glyphs.count-16
            let boundary=(first...last).first{ "でがをにとはへも 　".contains(glyphs[$0]) }
            s=String(glyphs[((boundary ?? first)+1)...])
        }
        return s
    }
}
