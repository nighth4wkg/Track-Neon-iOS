import AppIntents

/// Interactive −15s, +15s, and Skip buttons on the rest timer Live Activity (Dynamic Island + Lock Screen).
/// Runs inside Track Neon's process so TrackStore, RestAlert, and RestLive stay in sync even in the background.
struct RestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Change rest"
    static let isDiscoverable = false

    static let step = 15

    /// Seconds to add or subtract (−15 / +15); 0 skips/ends the rest timer.
    @Parameter(title: "Seconds") var seconds: Int

    init() {}
    init(seconds: Int) { self.seconds = seconds }

    nonisolated(unsafe) static var change: (@Sendable (Int) async -> Void)?

    func perform() async throws -> some IntentResult {
        await Self.change?(seconds)
        return .result()
    }
}

/// Interactive "Log set" button on the Live Activity (Lock Screen & Dynamic Island).
/// Logs the next unticked set with its shown numbers and starts the next rest timer in-process.
struct LogNextSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log next set"
    static let isDiscoverable = false

    @Parameter(title: "Exercise") var exercise: String?

    init() {}
    init(exercise: String?) { self.exercise = exercise }

    nonisolated(unsafe) static var performLog: (@Sendable (String?) async -> Void)?

    func perform() async throws -> some IntentResult {
        await Self.performLog?(exercise)
        return .result()
    }
}
