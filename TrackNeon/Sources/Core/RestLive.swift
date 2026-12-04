import ActivityKit
import Foundation

/// Manages the rest timer Live Activity off the main thread so it never stalls tap frames.
enum RestLive {
    nonisolated(unsafe) private static var pending: Task<Void, Never>?

    static func show(fromMs: Int64, untilMs: Int64, workout: String) {
        enqueue {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let start = Date(timeIntervalSince1970: Double(fromMs) / 1000.0)
            let end = Date(timeIntervalSince1970: Double(untilMs) / 1000.0)
            let state = RestAttributes.ContentState(startedAt: start, until: end, resting: true)
            let content = ActivityContent(state: state, staleDate: end)
            let active = liveActivities
            if active.isEmpty {
                _ = try? Activity.request(attributes: RestAttributes(workout: workout), content: content)
            } else {
                for a in active { await a.update(content) }
            }
        }
    }

    static func idle() {
        enqueue {
            let now = Date()
            let state = RestAttributes.ContentState(startedAt: now, until: now, resting: false)
            let content = ActivityContent(state: state, staleDate: nil)
            for a in liveActivities { await a.update(content) }
        }
    }

    static func end() {
        enqueue {
            for a in Activity<RestAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private static var liveActivities: [Activity<RestAttributes>] {
        Activity<RestAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    static func awaitPending() async {
        await pending?.value
    }

    private static func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let prev = pending
        pending = Task.detached(priority: .userInitiated) {
            await prev?.value
            await work()
        }
    }
}

/// Shared rest-timer state transitions used by both in-app controls and Live Activity intents.
@MainActor
enum RestTimer {
    static func fromMs(untilMs: Int64, restSeconds: Int, now: Int64 = nowMs()) -> Int64 {
        min(now, untilMs - Int64(restSeconds) * 1000)
    }

    /// Shifts the active rest timer by `deltaSeconds` (or ends it when `deltaSeconds == 0`).
    /// Returns the updated `(fromMs, untilMs)` pair, or `nil` if rest ended.
    @discardableResult
    static func shift(deltaSeconds: Int, currentFromMs: Int64? = nil) -> (fromMs: Int64, untilMs: Int64)? {
        let state = TrackStore.shared.state
        let now = nowMs()
        let workoutName = state.active?.name ?? "Workout"
        let deltaMs = Int64(deltaSeconds) * 1000

        if deltaSeconds == 0 {
            RestAlert.cancel()
            if state.active != nil { RestLive.idle() } else { RestLive.end() }
            TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
            return nil
        }

        let baseUntil = max(now, state.restUntil ?? now)
        let nextUntil = baseUntil + deltaMs
        if nextUntil <= now {
            RestAlert.cancel()
            if state.active != nil { RestLive.idle() } else { RestLive.end() }
            TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
            return nil
        }

        let baseFrom = currentFromMs ?? fromMs(untilMs: baseUntil, restSeconds: state.settings.restSeconds, now: now)
        // Shift start backward on −15s so total duration stays constant and the ring empties proportionally.
        let nextFrom = min(baseFrom + min(0, deltaMs), nextUntil - Int64(state.settings.restSeconds) * 1000)
        RestAlert.schedule(untilMs: nextUntil)
        RestLive.show(fromMs: nextFrom, untilMs: nextUntil, workout: workoutName)
        TrackStore.shared.commit { s in var n = s; n.restUntil = nextUntil; return n }
        return (nextFrom, nextUntil)
    }
}
