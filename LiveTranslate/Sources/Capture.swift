import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreImage

/// System picker grants an ephemeral window selection, without enumerating desktops.
final class WindowPicker: NSObject, SCContentSharingPickerObserver {
    var onChoice: ((SCContentFilter) -> Void)?
    var onCancel: ((String?) -> Void)?
    private var waiting = false
    private let picker = SCContentSharingPicker.shared
    func show() {
        var options=SCContentSharingPickerConfiguration()
        options.allowedPickerModes = [.singleWindow]
        options.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "local.ccs.LiveTranslate"]
        options.allowsChangingSelectedContent = false
        picker.defaultConfiguration = options
        waiting = true
        picker.add(self)
        picker.isActive = true
        picker.present(using:.window)
    }
    func close() {
        waiting = false
        picker.remove(self)
        picker.isActive = false
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream:SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.waiting else {return}
            self.close(); self.onCancel?(nil)
        }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream:SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.waiting else {return}
            self.waiting = false
            self.onChoice?(filter)
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.waiting else {return}
            self.close();self.onCancel?(error.localizedDescription)
        }
    }
}

final class WindowFeed: NSObject, SCStreamDelegate, SCStreamOutput, @unchecked Sendable {
    @MainActor private var stream: SCStream?
    @MainActor private var filter: SCContentFilter?
    @MainActor private var currentRate=LyricCadence.standard
    @MainActor private var requestedRate=LyricCadence.standard
    @MainActor private var changingRate=false
    private let audio:NativeAudio?
    private let frameCallback:(CGImage)->Void
    private let errorCallback:(String)->Void
    private let videoQueue=DispatchQueue(label:"ccs.window.frames",qos:.userInitiated)
    private let audioQueue=DispatchQueue(label:"ccs.window.sound",qos:.userInitiated)
    private let context=CIContext(options:[.cacheIntermediates:false])
    init(_ audio:NativeAudio?, frame:@escaping(CGImage)->Void, failed:@escaping(String)->Void) {
        self.audio=audio;self.frameCallback=frame;self.errorCallback=failed
    }
    @MainActor private func configuration(_ filter:SCContentFilter, _ cadence:LyricCadence) -> SCStreamConfiguration {
        let config=SCStreamConfiguration()
        let r=filter.contentRect
        let aspect=r.width/max(1,r.height)
        let w=min(1750,max(700,Int(r.width*CGFloat(filter.pointPixelScale))))
        config.width=w; config.height=min(2100,max(320,Int(Double(w)/max(0.5,Double(aspect)))))
        config.pixelFormat=kCVPixelFormatType_32BGRA
        config.minimumFrameInterval=CMTime(value:1,timescale:cadence.rawValue)
        config.queueDepth=3
        config.showsCursor=false
        config.capturesAudio = audio != nil
        config.excludesCurrentProcessAudio=true
        config.sampleRate = 48000
        config.channelCount = 2
        config.ignoreShadowsSingleWindow=true
        config.captureMicrophone=false
        return config
    }
    @MainActor func start(_ filter:SCContentFilter, cadence:LyricCadence) async throws {
        self.filter=filter
        currentRate=cadence
        requestedRate=cadence
        let stream=SCStream(filter:filter,configuration:configuration(filter,cadence),delegate:self)
        try stream.addStreamOutput(self,type:.screen,sampleHandlerQueue:videoQueue)
        if audio != nil {try stream.addStreamOutput(self,type:.audio,sampleHandlerQueue:audioQueue)}
        self.stream = stream
        try await stream.startCapture()
    }
    // Serialize changes and honor the last toggle even during an in-flight update.
    @MainActor func setCadence(_ cadence:LyricCadence) async throws {
        requestedRate=cadence
        guard !changingRate else {return}
        changingRate=true
        defer {changingRate=false}
        while currentRate != requestedRate, let stream, let filter {
            let target=requestedRate
            try await stream.updateConfiguration(configuration(filter,target))
            currentRate=target
        }
    }
    @MainActor func stop() async {
        filter=nil
        if let stream {
            try? await stream.stopCapture()
            try? stream.removeStreamOutput(self,type:.screen)
            if audio != nil {try? stream.removeStreamOutput(self,type:.audio)}
        }
        self.stream=nil
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) {errorCallback(error.localizedDescription)}
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        guard sampleBuffer.isValid else {return}
        if type == .audio {
            audio?.feedSample(sampleBuffer)
        } else if type == .screen,let image=sampleBuffer.imageBuffer {
            if let info=(CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
               let status=info[.status] as? Int,status != SCFrameStatus.complete.rawValue {return}
            autoreleasepool {
                let ci=CIImage(cvPixelBuffer:image)
                if let frame=context.createCGImage(ci,from:ci.extent) {frameCallback(frame)}
            }
        }
    }
}
