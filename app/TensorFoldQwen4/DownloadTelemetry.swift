import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One transfer (manifest + all files). Bytes include verified files and the
/// resumed prefix. Throughput only measures data read from the network.
struct DownloadTelemetry: Sendable {
    let id = UUID()
    var source = ""
    var model = ""
    var bytes: Int64 = 0
    var total: Int64?
    var speed: Double = 0
    var file = ""
    var index = 0
    var count = 0
    var lastActivity = Date()
    var phase = "idle"

    var fraction: Double {
        if phase == "completed" { return 1 }
        guard let total, total > 0 else { return 0 }
        return min(1, max(0, Double(bytes) / Double(total)))
    }

    var eta: Double? {
        guard phase == "downloading", let total, total > bytes, speed.isFinite, speed > 0 else { return nil }
        let value = Double(total - bytes) / speed
        return value.isFinite && value < Double(Int.max / 2) ? value : nil
    }

    static func failure(_ error: Error) -> String {
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            switch e.code {
            case NSURLErrorTimedOut: return "Zeitüberschreitung. Prüfe die Verbindung zum Server."
            case NSURLErrorNotConnectedToInternet: return "Keine Netzwerkverbindung. Prüfe WLAN oder mobile Daten."
            case NSURLErrorNetworkConnectionLost: return "Die Netzwerkverbindung wurde unterbrochen."
            case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return "Server nicht erreichbar. Prüfe Netzwerk und Adresse."
            #if os(iOS)
            case NSURLErrorDataNotAllowed: return "Mobile Daten sind für diese Verbindung nicht erlaubt."
            #endif
            default: break
            }
        }
        if e.domain == NSCocoaErrorDomain && e.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
            return "Auf dem Gerät ist nicht genug Speicherplatz frei."
        }
        return error.localizedDescription
    }

    static func canRetry(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            return [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost,
                    NSURLErrorDNSLookupFailed].contains(e.code)
        }
        return e.domain == "ModelTransfer" && ([11, 408, 416, 429, NSURLErrorTimedOut].contains(e.code) || (500...599).contains(e.code))
    }

    static func problem(_ code: Int, _ text: String) -> NSError {
        NSError(domain: "ModelTransfer", code: code, userInfo: [NSLocalizedDescriptionKey: text])
    }

    /// Validate size and the complete requested range *before* opening a file.
    /// A 200 response to Range is a full response, never an append.
    static func responseSize(status: Int, range: String?, length: Int64, offset: UInt64, expected: UInt64) throws -> UInt64? {
        let invalid = problem(416, "Die angeforderten Dateibytes stimmen nicht mit der Serverantwort überein.")
        let maximum: UInt64 = 512 * 1024 * 1024 * 1024
        switch status {
        case 206:
            let parts = (range ?? "").lowercased().split(separator: " ")
            guard parts.count == 2, parts[0] == "bytes" else { throw invalid }
            let fields = parts[1].split(separator: "/", omittingEmptySubsequences: false)
            guard fields.count == 2, let total = UInt64(fields[1]), total > offset, total <= maximum,
                  expected == 0 || total == expected,
                  fields[0] == "\(offset)-\(total - 1)",
                  length < 0 || UInt64(length) == total - offset else { throw invalid }
            return total
        case 200:
            guard range == nil, length < 0 || (UInt64(length) <= maximum && (expected == 0 || UInt64(length) == expected)) else {
                throw problem(12, "Die Dateigröße stimmt nicht mit der Dateiliste überein.")
            }
            if expected > 0 { return expected }
            return length >= 0 ? UInt64(length) : nil
        case 401, 403: throw problem(status, "HTTP \(status) · Zugriff verweigert. Prüfe, ob das Modell öffentlich verfügbar ist.")
        case 404: throw problem(status, "HTTP 404 · Modell oder Datei nicht gefunden.")
        case 416: throw invalid
        case 429: throw problem(status, "HTTP 429 · Zu viele Anfragen. Bitte etwas später erneut versuchen.")
        default: throw problem(status, "HTTP \(status) beim Laden der Modelldaten.")
        }
    }
}
