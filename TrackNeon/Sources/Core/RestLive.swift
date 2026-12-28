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
    private static var lastSyncedSignature: String?
    private(set) static var lastSyncedNextSetLabel: String?
    /// The exercise open in the workout: its sets come next, whatever its place in the list.
    static var openExercise: String?
    /// The same after iOS closed the app: the card still knows which one it was.
    static var shownExercise: String? { openExercise ?? liveActivities.first?.content.state.nextExercise }

    /// Starts or updates the resting Live Activity.
    /// If `untilMs` is already in the past, transitions straight to `idle()` instead of showing `0:00`.
    static func show(fromMs: Int64, untilMs: Int64, workout: String, sets: (done: Int, planned: Int)? = nil) {
        if ProcessInfo.processInfo.arguments.contains("-probe-no-card") { return }
        if TrackStore.shared.isDemoMode { return }
        let now = nowMs()
        if untilMs <= now {
            idle()
            return
        }
        let stateData = TrackStore.shared.state
        let next = RestTimer.nextLoggableSet(in: stateData, open: shownExercise)
        let doneCount = sets?.done ?? stateData.active.map { Sets.loggedCount($0.exercises) }
        let plannedCount = sets?.planned ?? stateData.active.map { Sets.plannedCount($0.exercises) }
        lastSyncedNextSetLabel = next?.label
        lastSyncedSignature = signature(done: doneCount, planned: plannedCount, next: next)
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
                setsDone: doneCount ?? shown?.setsDone,
                setsPlanned: plannedCount ?? shown?.setsPlanned,
                nextSetLabel: next?.label,
                nextExercise: next?.exercise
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
        let stateData = TrackStore.shared.state
        let next = RestTimer.nextLoggableSet(in: stateData, open: shownExercise)
        let doneCount = stateData.active.map { Sets.loggedCount($0.exercises) }
        let plannedCount = stateData.active.map { Sets.plannedCount($0.exercises) }
        lastSyncedNextSetLabel = next?.label
        lastSyncedSignature = signature(done: doneCount, planned: plannedCount, next: next)
        enqueue {
            for a in liveActivities {
                await stopCounting(a) {
                    $0.nextSetLabel = next?.label
                    $0.nextExercise = next?.exercise
                }
            }
        }
    }

    /// Keeps the Live Activity's next-set button and set counts fresh whenever the user edits
    /// numbers, adds/removes/reorders sets, or unticks a set in the app (even without rest changing).
    /// Pass the screen's cached `hintContext` and `stepFor` when available so renders stay O(1).
    static func syncNextSet(
        state: Training = TrackStore.shared.state,
        hintContext: SuggestedSets.HintContext? = nil,
        stepFor: ((Exercise) -> Double)? = nil
    ) {
        if TrackStore.shared.isDemoMode { return }
        guard let active = state.active else {
            lastSyncedSignature = nil
            lastSyncedNextSetLabel = nil
            return
        }
        let done = Sets.loggedCount(active.exercises)
        let planned = Sets.plannedCount(active.exercises)
        let next = RestTimer.nextLoggableSet(in: state, open: shownExercise, hintContext: hintContext, stepFor: stepFor)
        let sig = signature(done: done, planned: planned, next: next)
        guard sig != lastSyncedSignature else { return }
        lastSyncedSignature = sig
        lastSyncedNextSetLabel = next?.label
        enqueue {
            for a in liveActivities {
                var st = a.content.state
                if st.nextSetLabel != next?.label || st.nextExercise != next?.exercise || st.setsDone != done || st.setsPlanned != planned {
                    st.nextSetLabel = next?.label
                    st.nextExercise = next?.exercise
                    st.setsDone = done
                    st.setsPlanned = planned
                    let stale = st.resting ? st.until : nil
                    await a.update(ActivityContent(state: st, staleDate: stale))
                }
            }
        }
    }

    private static func signature(done: Int?, planned: Int?, next: RestTimer.NextSetTarget?) -> String {
        "\(done ?? -1)/\(planned ?? -1)|\(next?.exercise ?? "")|\(next?.label ?? "")"
    }

    static func end() {
        if TrackStore.shared.isDemoMode { return }
        cancelExpiry()
        lastSyncedSignature = nil
        lastSyncedNextSetLabel = nil
        openExercise = nil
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
                for a in liveActivities where a.content.state.resting { await stopCounting(a) }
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
                    for a in liveActivities { await stopCounting(a) }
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

    /// The card says Go from now on.
    nonisolated private static func stopCounting(
        _ card: Activity<RestAttributes>, also change: (inout RestAttributes.ContentState) -> Void = { _ in }
    ) async {
        var state = card.content.state
        state.startedAt = Date()
        state.until = state.startedAt
        state.resting = false
        change(&state)
        await card.update(ActivityContent(state: state, staleDate: nil))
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

    /// Undo of a discarded workout, with what is left of its rest. False when another one has begun since.
    static func bringBack(_ workout: Session, rest: Int64?) -> Bool {
        guard TrackStore.shared.state.active == nil else { return false }
        let now = nowMs()
        let until = rest.flatMap { $0 > now ? $0 : nil }
        TrackStore.shared.commit { s in var n = s; n.active = workout; n.restUntil = until; return n }
        if let until {
            let from = fromMs(untilMs: until, restSeconds: TrackStore.shared.state.settings.restSeconds, now: now)
            let sets = (done: Sets.loggedCount(workout.exercises), planned: Sets.plannedCount(workout.exercises))
            RestAlert.schedule(untilMs: until)
            RestLive.show(fromMs: from, untilMs: until, workout: workout.name, sets: sets)
        }
        return true
    }

    struct NextSetTarget: Equatable {
        let exercise: String
        let exerciseIndex: Int
        let setIndex: Int
        let kg: Double
        let reps: Int
        let rir: Int
        let label: String
    }

    /// Resolves the next unticked set, in the `open` exercise while it has one, else the first in the
    /// workout, with the numbers currently shown in it (typed values, or
    /// the suggested target from the shared `SuggestedSets.HintContext` when Auto-increase weight is on).
    /// Pass a cached `hintContext` (and `stepFor`) from `WorkoutViewController.render` to avoid
    /// re-scanning history on every render; Lock-Screen intents omit them and build a fresh context.
    static func nextLoggableSet(
        in state: Training,
        open: String? = nil,
        hintContext: SuggestedSets.HintContext? = nil,
        stepFor: ((Exercise) -> Double)? = nil
    ) -> NextSetTarget? {
        guard let active = state.active else { return nil }
        let unfinished = active.exercises.indices.filter { active.exercises[$0].sets.contains { !$0.done } }
        guard let ei = unfinished.first(where: { active.exercises[$0].id == open }) ?? unfinished.first,
              let si = active.exercises[ei].sets.firstIndex(where: { !$0.done }) else { return nil }
        let ex = active.exercises[ei]
        let unit = state.settings.unit
        let ctx = hintContext ?? SuggestedSets.HintContext(sessions: state.sessions, splitId: active.splitId)
        let set = ex.sets[si]
        let isBw = LiftDetection.shared.isBodyweight(ex.name) || ctx.isRepsOnly(ex.name)
        var kg = set.kg
        var reps = set.reps
        var rir = set.rir

        if kg == nil || reps == nil {
            let stepOverride = stepFor?(ex)
            if let t = ctx.target(for: ex, at: si, sessions: state.sessions, active: active, settings: state.settings, stepOverride: stepOverride) {
                if kg == nil { kg = t.kg }
                if reps == nil { reps = t.reps }
                if rir == nil { rir = t.rir }
            }
        }
        if isBw && kg == nil { kg = 0 }
        guard let finalKg = kg, let finalReps = reps,
              TrainingEngine.fitsKg(finalKg), TrainingEngine.fitsReps(finalReps) else {
            return nil
        }
        let finalRir = (rir != nil && TrainingEngine.fitsRir(rir!)) ? rir! : 0
        let label = Format.shortSet(kg: finalKg, reps: finalReps, unit: unit)
        return NextSetTarget(exercise: ex.id, exerciseIndex: ei, setIndex: si, kg: finalKg, reps: finalReps, rir: finalRir, label: label)
    }

    /// Logs the next unticked set from the Lock Screen / Dynamic Island, updates set counts, and starts rest.
    /// `exercise` is the one the button showed; the app may have been closed since.
    @discardableResult
    static func logNextSet(exercise: String? = nil, now: Int64 = nowMs()) -> Bool {
        let state = TrackStore.shared.state
        if let exercise { RestLive.openExercise = exercise }
        guard let target = nextLoggableSet(in: state, open: RestLive.shownExercise), var active = state.active,
              exercise == nil || target.exercise == exercise else {
            // A second tap on an exercise that is done by now logs nothing, and never another exercise.
            RestLive.syncNextSet()
            return false
        }
        var ex = active.exercises[target.exerciseIndex]
        var set = ex.sets[target.setIndex]
        set.kg = target.kg
        set.reps = target.reps
        set.rir = target.rir
        set.done = true
        ex.sets[target.setIndex] = set
        active.exercises[target.exerciseIndex] = ex

        let restMs = Int64(state.settings.restSeconds) * 1000
        let until = now + restMs
        TrackStore.shared.commit { s in
            var n = s
            n.active = active
            n.restUntil = until
            return n
        }
        let sets = (done: Sets.loggedCount(active.exercises), planned: Sets.plannedCount(active.exercises))
        RestAlert.schedule(untilMs: until)
        RestLive.show(fromMs: now, untilMs: until, workout: active.name, sets: sets)
        return true
    }
}
