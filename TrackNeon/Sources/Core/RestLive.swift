import ActivityKit
import Foundation
import UIKit

/// Manages the rest timer Live Activity off the main thread with an exact app-wide expiry watcher
/// so the Dynamic Island and Lock Screen never stay stuck at `0:00`.
@MainActor
enum RestLive {
    private static var pending: Task<Void, Never>?
    private static var expiryTask: Task<Void, Never>?
    private static var bgTaskId: UIBackgroundTaskIdentifier = .invalid

    /// Starts or updates the resting Live Activity.
    /// If `untilMs` is already in the past, transitions straight to `idle()` instead of showing `0:00`.
    static func show(fromMs: Int64, untilMs: Int64, workout: String, sets: (done: Int, planned: Int)? = nil) {
        if TrackStore.shared.isDemoMode { return }
        let now = nowMs()
        if untilMs <= now {
            idle()
            return
        }
        scheduleExpiry(for: untilMs)
        enqueue {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let start = Date(timeIntervalSince1970: Double(fromMs) / 1000.0)
            let end = Date(timeIntervalSince1970: Double(untilMs) / 1000.0)
            let active = liveActivities
            let shown = active.first?.content.state
            let state = RestAttributes.ContentState(
                startedAt: start,
                until: end,
                resting: true,
                setsDone: sets?.done ?? shown?.setsDone,
                setsPlanned: sets?.planned ?? shown?.setsPlanned
            )
            let content = ActivityContent(state: state, staleDate: end)
            if active.isEmpty {
                _ = try? Activity.request(attributes: RestAttributes(workout: workout), content: content)
            } else {
                for a in active { await a.update(content) }
            }
        }
    }

    static func idle() {
        if TrackStore.shared.isDemoMode { return }
        cancelExpiry()
        enqueue {
            let now = Date()
            for a in liveActivities {
                var state = a.content.state
                state.startedAt = now
                state.until = now
                state.resting = false
                await a.update(ActivityContent(state: state, staleDate: nil))
            }
        }
    }

    static func end() {
        if TrackStore.shared.isDemoMode { return }
        cancelExpiry()
        enqueue {
            for a in Activity<RestAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Reconciles Live Activity state on foreground/notification delivery so a timer that finished
    /// while suspended or on another tab immediately flips from `0:00` to `Go`.
    static func syncOnActive() {
        let data = TrackStore.shared.state
        guard let active = data.active else {
            end()
            return
        }
        let now = nowMs()
        if let until = data.restUntil {
            if until <= now {
                RestAlert.cancel()
                idle()
                TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
            } else {
                let from = RestTimer.fromMs(untilMs: until, restSeconds: data.settings.restSeconds, now: now)
                let sets = (done: Sets.loggedCount(active.exercises), planned: Sets.plannedCount(active.exercises))
                show(fromMs: from, untilMs: until, workout: active.name, sets: sets)
            }
        } else {
            // No active rest in store: ensure no Live Activity is still stuck in `resting: true`
            enqueue {
                let nowDate = Date()
                for a in liveActivities where a.content.state.resting {
                    var state = a.content.state
                    state.startedAt = nowDate
                    state.until = nowDate
                    state.resting = false
                    await a.update(ActivityContent(state: state, staleDate: nil))
                }
            }
        }
    }

    /// Called when the app enters background: if a rest timer has <= 28s remaining and no background task
    /// was acquired yet (e.g. a 2-minute rest that counted down while foregrounded), acquire one now so
    /// the Live Activity flips `0:00 → Go` immediately instead of waiting on iOS `staleDate`.
    static func onEnterBackground() {
        if TrackStore.shared.isDemoMode { return }
        guard bgTaskId == .invalid, let until = TrackStore.shared.state.restUntil else { return }
        let waitSec = Double(until - nowMs()) / 1000.0
        if waitSec > 0 && waitSec <= 28 {
            scheduleExpiry(for: until)
        }
    }

    private static func cancelExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        endBgTask()
    }

    private static func endBgTask(matching expected: UIBackgroundTaskIdentifier? = nil) {
        guard bgTaskId != .invalid else { return }
        if let expected, bgTaskId != expected { return }
        UIApplication.shared.endBackgroundTask(bgTaskId)
        bgTaskId = .invalid
    }

    private static func scheduleExpiry(for untilMs: Int64) {
        cancelExpiry()
        let waitSec = Double(untilMs - nowMs()) / 1000.0
        guard waitSec > 0 else { return }

        // Keep the app alive in the background when <= 28s remain (e.g. spamming −15s on the Lock Screen)
        // so the Live Activity flips from 0:00 -> Go immediately instead of waiting minutes for iOS staleDate.
        let myBgId: UIBackgroundTaskIdentifier
        if waitSec <= 28 {
            myBgId = UIApplication.shared.beginBackgroundTask(withName: "TrackRestExpiry") {
                MainActor.assumeIsolated { endBgTask() }
            }
            bgTaskId = myBgId
        } else {
            myBgId = .invalid
        }

        expiryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(waitSec + 0.05))
            // On cancellation, cancelExpiry() has already ended our background task; never end a newer timer's task.
            guard !Task.isCancelled else { return }
            let state = TrackStore.shared.state
            guard state.restUntil == untilMs else { endBgTask(matching: myBgId); return }
            Haptics.win()
            if state.active != nil {
                enqueue {
                    let now = Date()
                    for a in liveActivities {
                        var st = a.content.state
                        st.startedAt = now
                        st.until = now
                        st.resting = false
                        await a.update(ActivityContent(state: st, staleDate: nil))
                    }
                }
            } else {
                enqueue {
                    for a in Activity<RestAttributes>.activities {
                        await a.end(nil, dismissalPolicy: .immediate)
                    }
                }
            }
            TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
            TrackStore.shared.flushSync()
            await awaitPending()
            endBgTask(matching: myBgId)
        }
    }

    nonisolated private static var liveActivities: [Activity<RestAttributes>] {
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
