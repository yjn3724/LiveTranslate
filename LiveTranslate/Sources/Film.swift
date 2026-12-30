import Foundation
import AVFoundation
import Vision
import SoundAnalysis
import CoreImage

enum Film {
    static func asset(_ path:String)->AVURLAsset {
        let url=URL(fileURLWithPath:path)
        // Some clips have an .mkv suffix but actual MP4 "ftyp" bytes.
        var options=[String:Any]()
        if let f=try? FileHandle(forReadingFrom:url) {
            let data=try? f.read(upToCount:12)
            try? f.close()
            if data?.dropFirst(4).prefix(4) == Data("ftyp".utf8) {options[AVURLAssetOverrideMIMETypeKey]="video/mp4"}
        }
        return AVURLAsset(url:url,options:options)
    }
}
/// Local read-only playback in presentation time. Never save samples or subtitles.
final class FilmDecoder:@unchecked Sendable {
    // The playback loop runs off the main actor. Change the next sampling
    // interval without seeking, rescheduling audio or reopening the file.
    private let cadenceLock=NSLock()
    private var rate=LyricCadence.standard
    var cadence:LyricCadence {
        get { cadenceLock.withLock { rate } }
        set { cadenceLock.withLock { rate=newValue } }
    }
    func replay(_ path:String, from start:Double, seconds:Double, audio:NativeAudio?, pace:Double=1, frame:@escaping(CGImage,Double)->Void) async throws {
        let asset=Film.asset(path)
        guard let videoTrack=try await asset.loadTracks(withMediaType:.video).first, let audioTrack=try await asset.loadTracks(withMediaType:.audio).first else {throw LocalError("所选视频缺少音轨或图像轨")}
        let reader=try AVAssetReader(asset:asset)
        let pcm:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM, AVLinearPCMBitDepthKey:32,AVLinearPCMIsFloatKey:true,AVLinearPCMIsNonInterleaved:true]
        let a=AVAssetReaderTrackOutput(track:audioTrack,outputSettings:pcm)
        let v=AVAssetReaderTrackOutput(track:videoTrack,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        a.alwaysCopiesSampleData=false;v.alwaysCopiesSampleData=false
        reader.add(a);reader.add(v)
        reader.timeRange=CMTimeRange(start:CMTime(seconds:start,preferredTimescale:600),duration:CMTime(seconds:seconds,preferredTimescale:600))
        guard reader.startReading() else {throw reader.error ?? LocalError("视频解码失败")}
        defer {reader.cancelReading()}
        let context=CIContext(options:[.cacheIntermediates:false])
        var nextFrame=start
        var video=v.copyNextSampleBuffer()
        let zero=clockNow()
        while !Task.isCancelled,let sample=a.copyNextSampleBuffer(){
            let t=sample.presentationTimeStamp.seconds
            let target=zero+(t-start)/pace
            if target > clockNow() {try await Task.sleep(for:.seconds(target-clockNow()))}
            audio?.feedSample(sample)
            while let picture=video,picture.presentationTimeStamp.seconds<=t {
                let pts=picture.presentationTimeStamp.seconds
                if pts>=nextFrame,let buffer=picture.imageBuffer {
                    nextFrame+=cadence.seconds
                    autoreleasepool {
                        let ci=CIImage(cvPixelBuffer:buffer)
                        if let image=context.createCGImage(ci,from:ci.extent){frame(image,pts)}
                    }
                }
                video=v.copyNextSampleBuffer()
            }
        }
        if reader.status == .failed {throw reader.error ?? LocalError("视频读取中断")}
    }
}
