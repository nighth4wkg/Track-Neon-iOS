import ActivityKit
import Foundation

/// Shared ActivityAttributes for the Track Neon rest timer Live Activity (Dynamic Island + Lock Screen).
struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var until: Date
        var resting: Bool = true
        /// Sets logged and planned in the workout; optional so activities started by older builds still decode.
        var setsDone: Int?
        var setsPlanned: Int?
    }
    var workout: String
}
