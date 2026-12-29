import Foundation

func runDownloadTests() throws {
    var item = DownloadTelemetry(source: "hf", model: "Test")
    item.phase = "downloading"
    item.bytes = 400
    item.speed = 100
    precondition(item.eta == nil && item.fraction == 0)
    item.total = 1000
    precondition(item.eta == 6 && item.fraction == 0.4)
    item.phase = "paused"
    precondition(item.eta == nil)
    item.phase = "completed"
    precondition(item.fraction == 1 && item.id != DownloadTelemetry().id)
    let ok = try DownloadTelemetry.responseSize(status: 206, range: "bytes 400-999/1000", length: 600, offset: 400, expected: 1000)
    precondition(ok == 1000)
    let full = try DownloadTelemetry.responseSize(status: 200, range: nil, length: 1000, offset: 400, expected: 1000)
    precondition(full == 1000)
    let chunked = try DownloadTelemetry.responseSize(status: 200, range: nil, length: -1, offset: 0, expected: 0)
    precondition(chunked == nil)
    for bad in ["bytes 0-999/1000", "bytes 400-998/1000", "bytes 400-999/1001", "bytes 400-999/*", "", "bytes 400-999/0"] {
        do {
            _ = try DownloadTelemetry.responseSize(status: 206, range: bad, length: 600, offset: 400, expected: 1000)
            preconditionFailure("Accepted an invalid HTTP range")
        } catch { precondition(DownloadTelemetry.canRetry(error)) }
    }
    for status in [200, 206, 403, 404, 416, 503] {
        do {
            _ = try DownloadTelemetry.responseSize(status: status, range: status == 206 ? "bytes 400-999/1000" : nil,
                                                   length: 599, offset: 400, expected: 1000)
            preconditionFailure("Accepted an invalid size or status")
        } catch { precondition(DownloadTelemetry.canRetry(error) == [206,416,503].contains(status)) }
    }
}
