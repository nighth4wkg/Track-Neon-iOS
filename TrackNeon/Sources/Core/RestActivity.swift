import ActivityKit
import Foundation

/// Shared ActivityAttributes for the Track Neon rest timer Live Activity (Dynamic Island + Lock Screen).
struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var until: Date
        var resting: Bool = true
    }
    var workout: String
}
