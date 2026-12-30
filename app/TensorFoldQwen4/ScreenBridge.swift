import Foundation
import CoreImage
import Vision
import ImageIO

// Also compiled in the ReplayKit upload extension. It never uses the network.
struct ScreenSample: Codable {
    let date: Date
    let text: String
    let picture: Data?
    var flags: [String] = []

    static func analyze(_ frame: CIImage, with context: CIContext, includePicture: Bool = true) throws -> ScreenSample {
        let scale = min(1, 1250 / max(1, frame.extent.width, frame.extent.height))
        let scaled = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { throw CocoaError(.fileReadCorruptFile) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = ["de-DE","en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        let lines = (request.results ?? []).prefix(70).compactMap { $0.topCandidates(1).first?.string }
        let text = String(lines.joined(separator:"\n").prefix(3500))
        var bytes: Data?
        if includePicture {
            bytes = context.jpegRepresentation(of: scaled, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [:])
        }
        let terms = ["Kalender", "Erinnerungen", "Karten", "Safari", "Kurzbefehle", "Notizen", "Mail", "Nachrichten", "Einstellungen"]
        return ScreenSample(date: Date(), text: text, picture: bytes, flags: terms.filter { text.localizedCaseInsensitiveContains($0) })
    }

    static func image(_ data: Data) throws -> ScreenSample {
        guard data.count <= 20_000_000, let source = CGImageSourceCreateWithData(data as CFData,nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return try analyze(CIImage(cgImage:thumb),with:CIContext())
    }
}

struct ScreenBridge {
    struct Grant: Codable {
        let session: UUID
        let end: Date
        var away: Bool
    }
    private struct Envelope: Codable {
        let session: UUID
        let sample: ScreenSample
    }
    let folder: URL
    init?() {
        let group = "group.org.bobclawblaw.tensorfold-qwen4.live"
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        folder = dir.appendingPathComponent("Library/Caches/PhoneLive",isDirectory:true)
        do { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) } catch { return nil }
        if grant == nil { revoke() }
    }
    private var grantFile: URL { folder.appendingPathComponent("window") }
    private var frameFile: URL { folder.appendingPathComponent("current") }
    private var storedGrant: Grant? {
        guard let data = try? Data(contentsOf:grantFile) else { return nil }
        return try? JSONDecoder().decode(Grant.self,from:data)
    }
    var grant: Grant? {
        guard let item = storedGrant,
              (0...301).contains(item.end.timeIntervalSinceNow) else { return nil }
        return item
    }
    func update(_ grant: Grant) throws {
        try JSONEncoder().encode(grant).write(to:grantFile,options:[.atomic,.completeFileProtection])
    }
    func publish(_ sample: ScreenSample, for session: UUID) throws {
        guard let active = grant, active.session == session, active.away else { return }
        try JSONEncoder().encode(Envelope(session:session,sample:sample)).write(to:frameFile,options:[.atomic,.completeFileProtection])
        if grant?.session != session { discard() }
    }
    func take() -> ScreenSample? {
        guard let data = try? Data(contentsOf:frameFile) else { return nil }
        discard()
        guard let item = try? JSONDecoder().decode(Envelope.self,from:data), item.session == grant?.session,
              (-301...1).contains(item.sample.date.timeIntervalSinceNow) else { return nil }
        return item.sample
    }
    func discard() { try? FileManager.default.removeItem(at:frameFile) }
    func revoke(for id: UUID) {
        if storedGrant?.session == id { revoke() }
    }
    func revoke() {
        try? FileManager.default.removeItem(at:grantFile)
        discard()
    }
}
