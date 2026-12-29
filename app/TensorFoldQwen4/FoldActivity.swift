import Foundation
import ActivityKit

/// The extension only receives a coarse phase and the activity start time.
/// No conversation identifier, prompt, answer, model, document or server information crosses this boundary.
struct FoldActivity: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case preparing, composing, approval, ended
    }

    struct ContentState: Codable, Hashable {
        let phase: Phase
    }

    let started: Date
}

/// Navigation only. Reject parameters, paths, credentials and any unknown route.
enum FoldDestination: String {
    case chat, models, settings, capture

    var url: URL {
        // Only the fixed cases above can produce a URL.
        URL(string: "tensorfold://" + rawValue)!
    }

    init?(url: URL) {
        guard url.scheme == "tensorfold", let host = url.host, let route = Self(rawValue: host),
              route.url.absoluteString == url.absoluteString else { return nil }
        self = route
    }
}
