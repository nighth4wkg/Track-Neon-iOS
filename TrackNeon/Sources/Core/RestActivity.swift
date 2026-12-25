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
        /// Next unticked set target (e.g. "80 kg × 8") for the Log button; nil when it has no numbers yet or no set is left.
        var nextSetLabel: String?
        /// The exercise that set belongs to, so Log does what it says even after iOS closed the app.
        var nextExercise: String?

        var canLog: Bool { nextSetLabel?.isEmpty == false }
        var isFinished: Bool {
            guard let setsDone, let setsPlanned, setsPlanned > 0 else { return false }
            return setsDone >= setsPlanned
        }
    }
    var workout: String
}

/// Links from the Live Activity into the app.
enum WorkoutLink {
    static let open = URL(string: "track://workout")
    static let finish = URL(string: "track://finish")
}
