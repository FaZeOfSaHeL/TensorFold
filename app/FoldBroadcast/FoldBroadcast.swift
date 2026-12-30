import ReplayKit
import CoreImage
import ImageIO

final class SampleHandler: RPBroadcastSampleHandler {
    private let bridge = ScreenBridge()
    private var session: UUID?
    private var last: TimeInterval = 0
    private var history: [String] = []
    private let ci = CIContext(options:[.cacheIntermediates:false])
    private var paused = false
    private var deadline: DispatchWorkItem?

    override func broadcastStarted(withSetupInfo setupInfo: [String : NSObject]?) {
        guard let active = bridge?.grant else { finish(); return }
        session = active.session
        let work = DispatchWorkItem { [weak self] in
            self?.bridge?.revoke(for:active.session)
            self?.endWithNotice()
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0,active.end.timeIntervalSinceNow),execute:work)
    }
    override func broadcastPaused() { paused = true; bridge?.discard() }
    override func broadcastResumed() { paused = false }
    override func broadcastFinished() {
        deadline?.cancel()
        if let session { bridge?.revoke(for:session) }
        session = nil
        history.removeAll()
    }
    private func finish() {
        broadcastFinished()
        endWithNotice()
    }
    private func endWithNotice() {
        finishBroadcastWithError(NSError(domain:"TensorFold.Live",code:1,userInfo:[
            NSLocalizedDescriptionKey:"Freigabe beendet. Starte die nächste Sitzung in TensorFold unter iPhone Live."
        ]))
    }
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, let id = session, !paused else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last > 2.2 else { return }
        last = now
        guard let bridge, let grant = bridge.grant, grant.session == id else { finish(); return }
        guard grant.away, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        autoreleasepool {
            let orientation = (CMGetAttachment(sampleBuffer,key:RPVideoSampleOrientationKey as CFString,attachmentModeOut:nil) as? NSNumber)?.int32Value ?? 1
            let frame = CIImage(cvPixelBuffer:buffer).oriented(forExifOrientation:orientation)
            guard var sample = try? ScreenSample.analyze(frame,with:ci) else { return }
            for flag in sample.flags where history.last != flag && !history.contains(flag) { history.append(flag) }
            sample.flags = history
            try? bridge.publish(sample,for:id)
        }
    }
}
