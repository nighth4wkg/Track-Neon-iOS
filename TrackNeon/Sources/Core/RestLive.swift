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

    private static func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let prev = pending
        pending = Task.detached(priority: .userInitiated) {
            await prev?.value
            await work()
        }
    }
}
