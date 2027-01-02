import UIKit
import XCTest
@testable import TrackNeon

/// Adversarial stress & fuzz tests covering every Core feature in Track.
/// Uses deterministic seeds and isolated synthetic data (never touches user data).
final class CoreStressTests: XCTestCase {
    private static let baseMs: Int64 = 1_760_000_000_000
    private static let hourMs: Int64 = 3_600_000
    private static let dayMs: Int64 = 24 * hourMs

    private static let exercisePool = [
        "Bench press",
        "Back squat",
        "Pull-up",
        "Assisted pull-up",
        "Single-arm dumbbell row",
        "Bulgarian split squat",
        "Plank",
        "Zebra press",
        "เบนช์เพรส 🏋️",
        String(repeating: "LongLiftName", count: 12), // 144 chars (> Limits.name)
    ]

    // MARK: - 1. Full App Lifecycle State-Machine Fuzzer

    func testStressFullWorkoutAndHistoryLifecycle() throws {
        var rng = SeededRNG(seed: 0x57AE_5501_C0DE_0001)
        var state = Training.initial
        state.splits = SplitTemplates.all.map { SplitTemplates.makeSplit($0) }
        var now = Self.baseMs
        var failures: [String] = []

        func checkState(_ label: String) {
            do {
                try validateTraining(state)
            } catch {
                failures.append("[\(label)] validateTraining failed: \(error.localizedDescription)")
            }
            do {
                let data = try JSONEncoder().encode(state)
                let decoded = try JSONDecoder().decode(Training.self, from: data)
                if decoded != state {
                    failures.append("[\(label)] JSON round-trip mismatch")
                }
            } catch {
                failures.append("[\(label)] JSON round-trip threw: \(error.localizedDescription)")
            }
            if let active = state.active {
                let logged = Sets.loggedCount(active.exercises)
                let planned = Sets.plannedCount(active.exercises)
                if logged > planned {
                    failures.append("[\(label)] loggedCount \(logged) > plannedCount \(planned)")
                }
                for ex in active.exercises {
                    for s in ex.sets {
                        if let kg = s.kg, (!kg.isFinite || kg < 0) {
                            failures.append("[\(label)] invalid kg \(kg) on \(ex.name)")
                        }
                    }
                }
            }
        }

        let hostileInputs = ["", "0", "-5", "0.001", "2.5", "60", "100.25", "5000", "5001", "999999999999", "1e308", "NaN", "inf", "12,5", "abc", "."]
        let hostileReps = ["", "0", "-3", "1", "8", "12", "30", "1000", "1001", "99999999999999999999", "abc"]
        let hostileRir = ["", "-1", "0", "2", "9", "10", "999", "abc"]

        for cycle in 0..<180 {
            now += Int64(rng.int(in: 2...72)) * Self.hourMs

            // Randomly flip settings
            if rng.rarely(4) {
                state.settings.unit = rng.bool() ? .kg : .lb
                state.settings.bodyweight = rng.pick([nil, 20.0, 72.5, 400.0])
                state.settings.repGoal = rng.pick([nil, 1, 8, 12, 30])
                state.settings.suggest = rng.pick([nil, true, false])
                state.settings.adapt = rng.pick([nil, true, false])
            }

            // Randomly mutate splits (create, rename, reorder, delete, share round-trip)
            if rng.rarely(3) {
                switch rng.int(in: 0...4) {
                case 0 where state.splits.count < 12:
                    let name = Backup.uniqueSplitName(rng.pick(["Push", "Pull", "ขา 💪", String(repeating: "S", count: 120)]), existing: state.splits)
                    let exs = (0..<rng.int(in: 0...5)).map { _ in Sets.newExercise(rng.pick(Self.exercisePool)) }
                    state.splits.append(Split(name: name, exercises: exs))
                case 1 where state.splits.count >= 2:
                    let i = rng.int(in: 0...(state.splits.count - 1))
                    state.splits = TrainingEngine.move(state.splits, from: i, by: rng.bool() ? 1 : -1)
                case 2 where !state.splits.isEmpty:
                    let sp = rng.pick(state.splits)
                    let encoded = Backup.encodeSplit(sp)
                    if !sp.exercises.isEmpty {
                        if let parsed = try? Backup.parseSharedSplit(encoded), parsed.exercises.count != sp.exercises.count {
                            failures.append("[cycle \(cycle)] encodeSplit/parseSharedSplit exercise count mismatch for \(sp.name): \(sp.exercises.count) vs \(parsed.exercises.count)")
                        }
                    }
                case 3 where state.splits.count > 2:
                    state.splits.remove(at: rng.int(in: 0...(state.splits.count - 1)))
                default:
                    break
                }
            }

            // Start a session (from a split or repeat an old session)
            guard !state.splits.isEmpty else { continue }
            let chosenSplit = rng.pick(state.splits)
            let carry = rng.bool()
            if state.active == nil {
                if let started = try? TrainingEngine.startSession(state, split: chosenSplit, now: now, carryOverProvided: carry) {
                    state = started
                }
            }

            // Hammer live workout mutations
            for step in 0..<25 {
                guard var active = state.active else { break }
                let stepNow = now + Int64(step) * 60_000
                let before = state

                switch rng.int(in: 0...11) {
                case 0: // Add exercise (and occasionally undo)
                    let ex = Sets.newExercise(rng.pick(Self.exercisePool))
                    let idx = active.exercises.count
                    active.exercises.append(ex)
                    state.active = active
                    if rng.rarely(4), let undone = TrainingEngine.restoreActiveExercise(state, sessionId: active.id, exercise: ex, at: idx) {
                        state = undone
                    }
                case 1 where !active.exercises.isEmpty: // Remove & maybe undo
                    let idx = rng.int(in: 0...(active.exercises.count - 1))
                    let removed = active.exercises.remove(at: idx)
                    state.active = active
                    if rng.bool(), let restored = TrainingEngine.restoreActiveExercise(state, sessionId: active.id, exercise: removed, at: idx) {
                        state = restored
                    }
                case 2 where active.exercises.count >= 2: // Reorder exercises
                    let idx = rng.int(in: 0...(active.exercises.count - 1))
                    active.exercises = TrainingEngine.move(active.exercises, from: idx, by: rng.bool() ? 1 : -1)
                    state.active = active
                case 3 where !active.exercises.isEmpty: // Add set or repeat last group
                    let idx = rng.int(in: 0...(active.exercises.count - 1))
                    if active.exercises[idx].sets.count < 20 {
                        active.exercises[idx].sets = rng.bool() ? Sets.addSet(active.exercises[idx]) : Sets.repeatLastGroup(active.exercises[idx])
                        state.active = active
                    }
                case 4 where !active.exercises.isEmpty: // Remove set & maybe restore
                    let eIdx = rng.int(in: 0...(active.exercises.count - 1))
                    guard !active.exercises[eIdx].sets.isEmpty else { break }
                    let sIdx = rng.int(in: 0...(active.exercises[eIdx].sets.count - 1))
                    let removed = active.exercises[eIdx].sets[sIdx]
                    active.exercises[eIdx].sets = Sets.removingGroup(active.exercises[eIdx].sets, containing: removed.id)
                    state.active = active
                    if rng.bool(), let restored = TrainingEngine.restoreActiveSet(state, sessionId: active.id, exerciseId: active.exercises[eIdx].id, set: removed, at: sIdx) {
                        state = restored
                    }
                case 5 where !active.exercises.isEmpty: // Cycle sides
                    let eIdx = rng.int(in: 0...(active.exercises.count - 1))
                    if active.exercises[eIdx].sets.count < 20 {
                        active.exercises[eIdx] = Sets.cycleSides(active.exercises[eIdx])
                        state.active = active
                    }
                case 6 where !active.exercises.isEmpty: // Type hostile input
                    let eIdx = rng.int(in: 0...(active.exercises.count - 1))
                    guard !active.exercises[eIdx].sets.isEmpty else { break }
                    let sIdx = rng.int(in: 0...(active.exercises[eIdx].sets.count - 1))
                    let bw = LiftDetection.shared.isBodyweight(active.exercises[eIdx].name)
                    let inp = SetInput(weight: rng.pick(hostileInputs), reps: rng.pick(hostileReps), rir: rng.pick(hostileRir))
                    active.exercises[eIdx].sets[sIdx] = TrainingEngine.typedSet(
                        active.exercises[eIdx].sets[sIdx],
                        input: inp,
                        unit: state.settings.unit,
                        autoLog: rng.bool(),
                        bodyweight: bw
                    )
                    state.active = active
                case 7 where !active.exercises.isEmpty: // Valid log + toggleDone
                    let eIdx = rng.int(in: 0...(active.exercises.count - 1))
                    guard !active.exercises[eIdx].sets.isEmpty else { break }
                    let sIdx = rng.int(in: 0...(active.exercises[eIdx].sets.count - 1))
                    let bw = LiftDetection.shared.isBodyweight(active.exercises[eIdx].name)
                    var set = active.exercises[eIdx].sets[sIdx]
                    if !set.done {
                        set.kg = bw && rng.bool() ? nil : Double(rng.int(in: 0...100)) * 2.5
                        set.reps = rng.int(in: 1...25)
                        set.rir = rng.int(in: 0...4)
                    }
                    if let toggled = try? TrainingEngine.toggleDone(set, bodyweight: bw, unit: state.settings.unit) {
                        active.exercises[eIdx].sets[sIdx] = toggled
                        state.active = active
                    }
                case 8 where !active.exercises.isEmpty: // Swap & sometimes unswap
                    let eIdx = rng.int(in: 0...(active.exercises.count - 1))
                    let exBefore = active.exercises[eIdx]
                    let newName = rng.pick(Self.exercisePool)
                    let todayOnly = rng.bool()
                    let keptId = newId()
                    if let swapped = try? TrainingEngine.swapActiveExercise(
                        state,
                        id: exBefore.id,
                        name: newName,
                        was: todayOnly ? (exBefore.was ?? exBefore.name) : nil,
                        keptId: keptId
                    ) {
                        state = swapped
                        if rng.rarely(3), let unswapped = TrainingEngine.unswapActiveExercise(
                            state,
                            sessionId: active.id,
                            before: exBefore,
                            keptId: keptId
                        ) {
                            state = unswapped
                        }
                    }
                case 9: // Sync routine / keepSplitList
                    _ = TrainingEngine.splitListChanged(state)
                    state = rng.bool() ? TrainingEngine.syncRoutine(state) : TrainingEngine.keepSplitList(state)
                case 10: // Read-only derived computations mid-workout (must never crash!)
                    let ctx = SuggestedSets.HintContext(sessions: state.sessions, splitId: active.splitId)
                    let baseline = Metrics.CalloutBaseline(sessions: state.sessions, bodyweightKg: state.settings.bodyweight, choices: state.settings.lifts ?? [:])
                    for ex in active.exercises.prefix(3) {
                        for i in 0..<min(ex.sets.count, 3) {
                            _ = ctx.target(for: ex, at: i, sessions: state.sessions, active: active, settings: state.settings)
                            _ = Metrics.midSetCallout(
                                sessions: state.sessions,
                                active: active,
                                exerciseName: ex.name,
                                candidateKg: ex.sets[i].kg,
                                candidateReps: ex.sets[i].reps,
                                unit: state.settings.unit,
                                bodyweightKg: state.settings.bodyweight,
                                choices: state.settings.lifts ?? [:],
                                baseline: baseline
                            )
                        }
                    }
                default:
                    break
                }

                state = TrainingEngine.stampLogged(state, after: before, now: stepNow)
            }

            // Finish (normal, forgotten, or backward clock) or discard
            if let active = state.active {
                let loggedBefore = Sets.loggedCount(active.exercises)
                if loggedBefore > 0 {
                    let finishNow: Int64
                    switch rng.int(in: 0...5) {
                    case 0: finishNow = active.startedAt - 30 * 60_000 // backward clock!
                    case 1: finishNow = active.startedAt + TrainingEngine.saveAfterMs + 60_000 // forgotten
                    default: finishNow = now + Int64(rng.int(in: 20...90)) * 60_000
                    }
                    if finishNow - active.startedAt > TrainingEngine.saveAfterMs, let auto = TrainingEngine.finishForgotten(state, now: finishNow) {
                        state = Metrics.awardLatestQuests(auto)
                    } else if let done = try? TrainingEngine.finishSession(state, now: finishNow) {
                        state = Metrics.awardLatestQuests(done)
                        if let saved = state.sessions.first {
                            let savedCount = Sets.loggedSetCount(saved)
                            if savedCount != loggedBefore {
                                failures.append("[cycle \(cycle)] finishSession saved \(savedCount) sets but loggedCount was \(loggedBefore)")
                            }
                        }
                    }
                } else {
                    state.active = nil
                }
            }

            // History edit / delete / undo
            if !state.sessions.isEmpty && rng.rarely(3) {
                let target = rng.pick(state.sessions)
                switch rng.int(in: 0...2) {
                case 0: // Delete & undo
                    let before = state.sessions
                    let res = Metrics.removeHistorySession(state.sessions, id: target.id)
                    if let removed = res.removed {
                        let restored = Metrics.restoreHistorySession(res.sessions, session: removed, at: res.index, minted: res.minted)
                        if restored != before {
                            let diffs = zip(before, restored).enumerated().compactMap { i, p -> String? in
                                p.0 == p.1 ? nil : "idx \(i) id=\(p.0.id) xp:\(String(describing: p.0.xpEarned))->\(String(describing: p.1.xpEarned)) awards:\((p.0.questAwards ?? []).map(\.questId))->\((p.1.questAwards ?? []).map(\.questId))"
                            }
                            failures.append("[cycle \(cycle)] delete+undo mismatch (target=\(target.id)): \(diffs.prefix(3).joined(separator: "; "))")
                        }
                        state.sessions = rng.bool() ? restored : res.sessions
                    }
                case 1: // Bulk removeSessions & returnSessions
                    let ids = Set(state.sessions.prefix(2).map(\.id))
                    let removed = state.sessions.filter { ids.contains($0.id) }
                    let after = Metrics.removeSessions(state.sessions, ids: ids)
                    let back = Metrics.returnSessions(after, removed: removed, minted: Metrics.newBadges(after, since: state.sessions))
                    if back.map(\.id) != state.sessions.map(\.id) {
                        failures.append("[cycle \(cycle)] removeSessions+returnSessions order/id mismatch")
                    }
                case 2: // Edit history session
                    var editedEx = target.exercises
                    if !editedEx.isEmpty && !editedEx[0].sets.isEmpty {
                        editedEx[0].sets[0].kg = Double(rng.int(in: 1...80)) * 2.5
                        let res = Metrics.editHistorySession(state.sessions, id: target.id, exercises: editedEx)
                        state.sessions = res.sessions
                    }
                default:
                    break
                }
            }

            if cycle % 15 == 0 {
                checkState("cycle \(cycle)")
                let prog = Metrics.progression(state.sessions)
                if prog.total < 0 { failures.append("[cycle \(cycle)] negative totalXP \(prog.total)") }
                if let bw = state.settings.bodyweight {
                    let ranks = MuscleRanks.compute(state.sessions, bodyweightKg: bw, choices: state.settings.lifts ?? [:])
                    _ = MuscleRanks.overallRank(ranks)
                    _ = MuscleRanks.closestWin(ranks)
                    _ = RankShare.rows(ranks, unit: state.settings.unit)
                    if let first = ranks.first { _ = RankShare.facts(first, unit: state.settings.unit) }
                }
                if let latest = state.sessions.first {
                    _ = WorkoutShare.lines(state.sessions, session: latest, unit: state.settings.unit)
                    let d = Date(timeIntervalSince1970: Double(latest.finishedAt ?? latest.startedAt) / 1000)
                    let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: d)
                    if let y = comps.year, let m = comps.month, let recap = MonthRecap.compute(state.sessions, year: y, month: m, now: now) {
                        _ = MonthShare.lines(recap, month: Format.fullMonth(d), changes: [], unit: state.settings.unit)
                    }
                }
            }
        }

        checkState("final")
        XCTAssertTrue(failures.isEmpty, "Lifecycle stress failures (\(failures.count)):\n" + failures.prefix(15).joined(separator: "\n"))
    }

    // MARK: - 2. Limits & Boundary Stress (Every Cap & Corner Case)

    func testStressLimitsAndBoundaryCaps() throws {
        var issues: [String] = []

        // 2a. Sets.cycleSides keeps logical set count <= Limits.sets (100 logical L/R pairs = 200 rows)
        do {
            let maxSets = (0..<Limits.sets).map { _ in TrainingSet(kg: 60, reps: 10, rir: 2, done: false) }
            let ex = Exercise(name: "Bench press", sets: maxSets)
            let cycled = Sets.cycleSides(ex)
            if Sets.setCount(cycled.sets) != Limits.sets {
                issues.append("BUG[Sets.cycleSides]: logical set count changed from \(Limits.sets) to \(Sets.setCount(cycled.sets))")
            }
        }

        // 2b. Sets.addSet and Sets.repeatLastGroup enforce Limits.sets (100 logical sets)
        do {
            let maxSets = (0..<Limits.sets).map { _ in TrainingSet(kg: 60, reps: 10, rir: 2, done: false) }
            let ex = Exercise(name: "Bench press", sets: maxSets)
            let added = Sets.addSet(ex)
            let repeated = Sets.repeatLastGroup(ex)
            if Sets.setCount(added) > Limits.sets {
                issues.append("BUG[Sets.addSet]: exceeded Limits.sets (\(Sets.setCount(added)))")
            }
            if Sets.setCount(repeated) > Limits.sets {
                issues.append("BUG[Sets.repeatLastGroup]: exceeded Limits.sets (\(Sets.setCount(repeated)))")
            }
        }

        // 2c. Shared split encode -> parse round-trip with tricky characters
        let trickyNames = [
            "Bench · Press",
            "Row (L)",
            "Row (R)",
            "Press - Incline",
            "Curl × 2",
            "Bench (Barbell) · 3",
            "Squat 100kg",
            "สควอท 🏋️",
            String(repeating: "A", count: Limits.name),
        ]
        for name in trickyNames {
            let sp = Split(name: "Split \(name.prefix(20))", exercises: [
                Exercise(name: name, sets: [TrainingSet(), TrainingSet(), TrainingSet()]),
            ])
            let encoded = Backup.encodeSplit(sp)
            do {
                let parsed = try Backup.parseSharedSplit(encoded)
                if parsed.exercises.count != 1 || parsed.exercises[0].name != name {
                    issues.append("BUG[SharedSplit round-trip]: '\(name)' encoded as '\(encoded.replacingOccurrences(of: "\n", with: "\\n"))' parsed back as '\(parsed.exercises.first?.name ?? "nil")' (count=\(parsed.exercises.count))")
                }
            } catch {
                issues.append("BUG[SharedSplit round-trip]: '\(name)' failed to parse back: \(error.localizedDescription)")
            }
        }

        // 2d. Shared split with >100 sets or >200 exercises or huge counts
        let hostileSharedSplits = [
            "Track Split: Huge\n- Bench press · 99999999999999999999",
            "Track Split: Zero\n- Bench press · 0",
            "Track Split: Neg\n- Bench press · -5",
            "Track Split: Empty\n",
            "Track Split: " + String(repeating: "X", count: 500) + "\n- " + String(repeating: "Y", count: 500) + " · 3",
            "Track Split: Many\n" + (0..<250).map { "- Exercise \($0) · 3" }.joined(separator: "\n"),
        ]
        for raw in hostileSharedSplits {
            if let sp = try? Backup.parseSharedSplit(raw) {
                var t = Training.initial
                t.splits = [sp]
                do {
                    try validateTraining(t)
                } catch {
                    issues.append("BUG[parseSharedSplit]: accepted split that fails validateTraining: \(error.localizedDescription)")
                }
            }
        }

        // 2e. Backup.addFromBackup: atomic Limits.splits enforcement + deduplication + idempotency
        do {
            var here = Training.initial
            here.splits = (0..<60).map { Split(name: "Here \($0)", exercises: [Sets.newExercise("Bench press")]) }
            var tooMany = Training.initial
            tooMany.splits = (0..<60).map { Split(name: "Backup \($0)", exercises: [Sets.newExercise("Back squat")]) }
            tooMany.sessions = [Session(id: "w", splitId: tooMany.splits[59].id, name: "P", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 50, reps: 5, rir: 1, done: true)])],
                                        startedAt: 1_760_000_000_000, finishedAt: 1_760_003_600_000)]
            // Full of splits: the workouts still come in, and it says how many splits did not.
            let full = try Backup.addFromBackup(here: here, backup: tooMany)
            let adds = Backup.backupAdds(here: here, backup: tooMany)
            if full.splits.count != Limits.splits || full.sessions.map(\.id) != ["w"] || adds != (1, 40, 20) {
                issues.append("BUG[Backup.addFromBackup]: 60 + 60 splits gave \(full.splits.count) splits, \(full.sessions.count) workouts, said \(adds)")
            }
            if try Backup.addFromBackup(here: full, backup: tooMany) != full {
                issues.append("BUG[Backup.addFromBackup]: adding the same full backup twice changed something")
            }

            // 60 + 60 with 20 duplicate names -> 100 splits (must succeed!)
            var overlap = Training.initial
            overlap.splits = (0..<20).map { Split(name: "Here \($0)", exercises: [Sets.newExercise("Back squat")]) }
                + (0..<40).map { Split(name: "Unique \($0)", exercises: [Sets.newExercise("Back squat")]) }
            let preview = Backup.backupAdds(here: here, backup: overlap)
            let merged = try Backup.addFromBackup(here: here, backup: overlap)
            if merged.splits.count != Limits.splits || preview.splits != 40 {
                issues.append("BUG[Backup.addFromBackup]: overlap merge expected 100 (preview 40), got \(merged.splits.count) (preview \(preview.splits))")
            }
            let mergedTwice = try Backup.addFromBackup(here: merged, backup: overlap)
            if mergedTwice.splits.count != merged.splits.count || mergedTwice.sessions.count != merged.sessions.count {
                issues.append("BUG[Backup.addFromBackup]: not idempotent on second merge")
            }
        }

        // 2f. Swap with whitespace/empty name must throw cleanly
        do {
            var state = Training.initial
            let sp = Split(name: "Push", exercises: [
                Exercise(name: "Bench press", sets: [
                    TrainingSet(kg: 80, reps: 8, rir: 2, done: true),
                    TrainingSet(kg: 80, reps: 8, rir: 2, done: false),
                ])
            ])
            state.splits = [sp]
            state = try TrainingEngine.startSession(state, split: sp, now: Self.baseMs)
            state.active!.exercises[0].sets[0].done = true
            state.active!.exercises[0].sets[0].kg = 80
            state.active!.exercises[0].sets[0].reps = 8
            let ex0 = state.active!.exercises[0]
            let kept1 = newId()
            for bad in ["", "   \n\t  "] {
                if (try? TrainingEngine.swapActiveExercise(state, id: ex0.id, name: bad, was: ex0.name, keptId: kept1)) != nil {
                    issues.append("BUG[swapActiveExercise]: accepted invalid name '\(bad.debugDescription)'")
                }
            }
            // Swap to valid name, then unswap
            let s1 = try TrainingEngine.swapActiveExercise(state, id: ex0.id, name: "Single-arm dumbbell row", was: ex0.name, keptId: kept1)
            try validateTraining(s1)
            if let u1 = TrainingEngine.unswapActiveExercise(s1, sessionId: s1.active!.id, before: ex0, keptId: kept1) {
                try validateTraining(u1)
            }
        }

        // 2g. MonthRecap extreme months and valid weekly goals
        let sampleSession = Session(
            id: "s1", splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Plank", sets: [TrainingSet(kg: nil, reps: 60, rir: 0, done: true)])],
            startedAt: Self.baseMs, finishedAt: Self.baseMs + 3600_000
        )
        for (y, m) in [(2024, 2), (2025, 2), (2025, 0), (2025, 13), (1970, 1), (2099, 12)] {
            _ = MonthRecap.compute([sampleSession], year: y, month: m, now: Self.baseMs)
            for w in Limits.weeklyGoalMin...Limits.weeklyGoalMax {
                let goal = MonthRecap.monthGoal(weekly: w, year: y, month: m)
                if goal < 0 {
                    issues.append("BUG[MonthRecap.monthGoal]: negative goal \(goal) for weekly=\(w) \(y)-\(m)")
                }
            }
        }

        // 2h. MuscleRanks extreme bodyweights & invalid choices
        for bw in [-100.0, 0.0, 0.001, 20.0, 400.0, 10000.0, Double.nan, Double.infinity] {
            let ranks = MuscleRanks.compute([sampleSession], bodyweightKg: bw, choices: ["bench press": "none", "back squat": "NonExistentMuscle"])
            for r in ranks {
                if !r.progress.isFinite {
                    issues.append("BUG[MuscleRanks.compute]: non-finite progress \(r.progress) for bw=\(bw)")
                }
            }
            let overall = MuscleRanks.overallRank(ranks)
            if !overall.progress.isFinite {
                issues.append("BUG[MuscleRanks.overallRank]: non-finite overall progress \(overall.progress) for bw=\(bw)")
            }
        }

        // 2i. Format extreme numbers (including NaN, +/-Infinity, Double.greatestFiniteMagnitude, Int.max boundary)
        let extremeDoubles: [Double] = [
            0, -0.0, -1, -999_999, 0.0001, 0.005, 5000, 1e12,
            Double(Int.max), Double(Int.max).nextDown, Double.greatestFiniteMagnitude,
            Double.nan, Double.infinity, -Double.infinity,
        ]
        for d in extremeDoubles {
            for u in [WeightUnit.kg, WeightUnit.lb] {
                let tot = Format.total(d, unit: u, compact: true)
                let dur = Format.duration(d)
                let rng = Format.wholeRange(min: d, max: d, unit: u)
                for (fn, out) in [("total", tot), ("duration", dur), ("wholeRange", rng)] {
                    if out.lowercased().contains("nan") || out.lowercased().contains("inf") {
                        issues.append("BUG[Format.\(fn)]: emitted '\(out)' for input \(d)")
                    }
                }
            }
        }
        for ms in [Int64(0), -1, Limits.minTimestamp, Limits.maxTimestamp, Int64.min / 2, Int64.max / 2] {
            _ = Format.shortDay(ms)
            _ = Format.longDay(ms)
            _ = Format.shortMonth(ms)
            _ = Format.year(ms)
            _ = Format.fileDay(ms)
            _ = Format.ago(ms, now: Self.baseMs)
            _ = Format.savedWhen(ms, now: Self.baseMs)
        }
        for mins in [Int.min, -100, -1, 0, 59, 60, 10_000, Int.max / 2] {
            _ = Format.hoursMinutes(mins)
        }

        XCTAssertTrue(issues.isEmpty, "Boundary stress issues (\(issues.count)):\n" + issues.joined(separator: "\n"))
    }

    // MARK: - 3. CSV Import Fuzzer (Strong, Hevy, Malformed, Huge)

    func testStressCsvImportFuzzer() throws {
        var rng = SeededRNG(seed: 0x57AE_5503_C5F0_0003)
        let library = LiftDetection.shared.exerciseNames
        var issues: [String] = []

        // 3a. Hostile hand-crafted CSVs
        let hostileCsvs: [(String, String)] = [
            ("empty", ""),
            ("bom_only", "\u{FEFF}"),
            ("unclosed_quote", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n2025-01-01 10:00:00,\"Push,\"Bench press,1,80,10"),
            ("embedded_newline_and_quotes", "\u{FEFF}Date,Workout Name,Exercise Name,Set Order,Weight,Reps\r\n2025-01-01 10:00:00,\"Push\nDay\",\"Bench \"\"Flat\"\" Press\",1,80,10\r\n"),
            ("extreme_numbers", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps,RPE,Duration\n2025-01-01 10:00:00,Push,Bench press,1,99999999999999,99999999999999,999,99999999999999h\n2025-01-01 10:00:00,Push,Bench press,2,-50,-10,-5,-10m\n2025-01-01 10:00:00,Push,Bench press,3,NaN,inf,NaN,NaN\n2025-01-01 10:00:00,Push,Bench press,4,5000.5,10,8,45m\n2025-01-01 10:00:00,Push,Bench press,5,80,1001,8,45m"),
            ("bogus_dates", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n0000-00-00 00:00:00,A,Bench press,1,80,10\n2024-02-30 10:00:00,B,Bench press,1,80,10\n9999-12-31 23:59:59,C,Bench press,1,80,10\n1900-01-01 00:00:00,D,Bench press,1,80,10\n2568-05-01 10:00:00,E,Bench press,1,80,10\nnot-a-date,F,Bench press,1,80,10"),
            ("hevy_mixed_types", "title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps,rpe\nPush,1 Mar 2025, 10:00,1 Mar 2025, 11:00,Bench press,0,warmup,40,12,\nPush,\"1 Mar 2025, 10:00\",\"1 Mar 2025, 11:00\",Bench press,1,normal,80,8,8.5\nPush,\"1 Mar 2025, 10:00\",\"1 Mar 2025, 11:00\",Bench press,2,dropset,60,12,10\nPush,\"1 Mar 2025, 10:00\",\"1 Mar 2025, 11:00\",Bench press,3,failure,60,10,10"),
            ("huge_single_session_over_limits", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n" + (1...250).map { "2025-02-01 10:00:00,MegaWorkout,Ex\($0),1,50,10" }.joined(separator: "\n")),
            ("huge_sets_over_limits", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n" + (1...150).map { "2025-02-02 10:00:00,MegaSets,Bench press,\($0),50,10" }.joined(separator: "\n")),
            ("long_names_csv", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n2025-02-03 10:00:00,\(String(repeating: "W", count: 200)),\(String(repeating: "E", count: 200)),1,50,10"),
            ("lb_over_max_kg", "Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n2025-02-04 10:00:00,HeavyLB,Bench press,1,11024,5"),
        ]

        for (label, csv) in hostileCsvs {
            for unit in [WeightUnit.kg, WeightUnit.lb] {
                if let res = try? CsvImport.importCsv(text: csv, existing: .initial, unit: unit, library: library) {
                    var t = Training.initial
                    t.sessions = CsvImport.addImported(existing: t.sessions, imported: res.sessions)
                    do {
                        try validateTraining(t)
                    } catch {
                        issues.append("BUG[CsvImport \(label)/\(unit)]: imported sessions failed validateTraining: \(error.localizedDescription)")
                    }
                    // Also check limits on exercises/sets per session
                    for s in res.sessions {
                        if s.exercises.count > Limits.exercises {
                            issues.append("NOTE[CsvImport \(label)]: session has \(s.exercises.count) exercises (> Limits.exercises \(Limits.exercises))")
                        }
                        for ex in s.exercises where ex.sets.count > Limits.sets {
                            issues.append("NOTE[CsvImport \(label)]: exercise '\(ex.name.prefix(20))' has \(ex.sets.count) sets (> Limits.sets \(Limits.sets))")
                        }
                    }
                }
            }
        }

        // 3b. 120 random malformed / fuzzed CSVs
        let tokens = ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps", "RPE", "Duration",
                      "2025-03-15 09:30:00", "\"15 Mar 2025, 09:30\"", "Bench press", "Pull-up", "W", "1", "0", "-1",
                      "80.5", "5000", "99999", "NaN", "", "\"a,b\"", "\"unclosed", "\r\n", "\r", "\n", ",", ";", "🏋️", "ไทย"]
        for i in 0..<120 {
            let lineCount = rng.int(in: 1...20)
            var lines: [String] = [rng.bool() ? "Date,Workout Name,Exercise Name,Set Order,Weight,Reps,RPE,Duration" : rng.pick(tokens)]
            for _ in 0..<lineCount {
                let cols = (0..<rng.int(in: 1...9)).map { _ in rng.pick(tokens) }
                lines.append(cols.joined(separator: rng.rarely(5) ? ";" : ","))
            }
            let csv = lines.joined(separator: rng.pick(["\n", "\r\n", "\r"]))
            if let res = try? CsvImport.importCsv(text: csv, existing: .initial, unit: rng.bool() ? .kg : .lb, library: library) {
                var t = Training.initial
                t.sessions = CsvImport.addImported(existing: [], imported: res.sessions)
                do {
                    try validateTraining(t)
                } catch {
                    issues.append("BUG[CsvImport fuzz #\(i)]: produced invalid Training: \(error.localizedDescription)")
                }
            }
        }

        // 3c. Large 3,000-row valid Strong CSV performance & integrity
        var bigRows = ["Date,Workout Name,Exercise Name,Set Order,Weight,Reps,RPE,Duration"]
        bigRows.reserveCapacity(3001)
        for w in 0..<200 {
            let day = (w % 28) + 1
            let month = ((w / 28) % 12) + 1
            let year = 2023 + (w / 336)
            let dt = String(format: "%04d-%02d-%02d 10:00:00", year, month, day)
            for e in 0..<5 {
                let name = Self.exercisePool[e]
                for s in 1...3 {
                    bigRows.append("\(dt),Day \(w % 4),\(name),\(s),\(60 + e * 5),\(8 + s),8,50m")
                }
            }
        }
        let t0 = Date()
        let bigRes = try CsvImport.importCsv(text: bigRows.joined(separator: "\n"), existing: .initial, unit: .kg, library: library)
        let ms = Date().timeIntervalSince(t0) * 1000
        print(String(format: "[STRESS] 3000-row CSV import: %.1f ms (%d sessions)", ms, bigRes.sessions.count))
        XCTAssertGreaterThan(bigRes.sessions.count, 100)
        var bigT = Training.initial
        bigT.sessions = CsvImport.addImported(existing: [], imported: bigRes.sessions)
        try validateTraining(bigT)

        XCTAssertTrue(issues.isEmpty, "CSV fuzzer issues (\(issues.count)):\n" + issues.prefix(20).joined(separator: "\n"))
    }

    // MARK: - 4. Backup, HistoryReader & BackupFolder Fuzzer

    func testStressBackupHistoryReaderAndFolderFuzzer() throws {
        var rng = SeededRNG(seed: 0x57AE_5504_BAC0_0004)
        var issues: [String] = []

        // 4a. Hostile Backup payloads (must throw cleanly, never crash, never pass invalid Training)
        let hostileJson: [String] = [
            "", "{}", "[]", "null", "123", "\"hello\"", "{bad json",
            "{\"version\":999,\"splits\":[],\"sessions\":[],\"settings\":{\"unit\":\"kg\",\"weeklyGoal\":3,\"restSeconds\":90,\"theme\":\"dark\"}}",
            "{\"version\":1,\"splits\":[],\"sessions\":[],\"settings\":{\"unit\":\"kg\",\"weeklyGoal\":0,\"restSeconds\":90,\"theme\":\"dark\"}}",
            "{\"version\":1,\"splits\":[],\"sessions\":[],\"settings\":{\"unit\":\"kg\",\"weeklyGoal\":3,\"restSeconds\":5,\"theme\":\"dark\"}}",
            "{\"version\":1,\"splits\":[],\"sessions\":[],\"settings\":{\"unit\":\"kg\",\"weeklyGoal\":3,\"restSeconds\":90,\"theme\":\"dark\",\"bodyweight\":5}}",
            "{\"version\":1,\"splits\":[],\"sessions\":[],\"settings\":{\"unit\":\"kg\",\"weeklyGoal\":3,\"restSeconds\":90,\"theme\":\"dark\",\"bodyweight\":9999}}",
            "{\"version\":1,\"splits\":[{\"id\":\"1\",\"name\":\"A\",\"exercises\":[{\"id\":\"e1\",\"name\":\"Bench\",\"sets\":[{\"id\":\"s1\",\"kg\":-5,\"reps\":8,\"rir\":2,\"done\":true}]}]}],\"sessions\":[],\"settings\":{\"unit\":\"kg\",\"weeklyGoal\":3,\"restSeconds\":90,\"theme\":\"dark\"}}",
            "{\"live\":{},\"sessions\":[]}",
            "[{\"id\":\"1\",\"splitId\":\"sp\",\"name\":\"A\",\"exercises\":[],\"startedAt\":99999999999999999,\"finishedAt\":99999999999999999}]",
        ]
        for (i, raw) in hostileJson.enumerated() {
            if let parsed = try? Backup.parse(Data(raw.utf8)) {
                do {
                    try validateTraining(parsed)
                } catch {
                    issues.append("BUG[Backup.parse #\(i)]: returned invalid Training: \(error.localizedDescription)")
                }
            }
        }
        // Random binary garbage
        for _ in 0..<80 {
            let len = rng.int(in: 0...512)
            let bytes = (0..<len).map { _ in UInt8(rng.int(in: 0...255)) }
            _ = try? Backup.parse(Data(bytes))
        }

        // 4b. HistoryReader with tricky JSON strings containing brackets, quotes, backslashes, emoji
        let trickySessions = (0..<40).map { i in
            Session(
                id: "id-\(i)",
                splitId: "sp",
                name: "Push [{\\\"}]\(i) 🏋️",
                exercises: [Exercise(name: "Bench \"flat\" [1] \\ {2}", sets: [TrainingSet(kg: 60, reps: 10, rir: 2, done: true)])],
                startedAt: Self.baseMs + Int64(i) * Self.dayMs,
                finishedAt: Self.baseMs + Int64(i) * Self.dayMs + Self.hourMs,
                notes: "Line 1\n[{\"fake\": true}]\n\\\"escaped\\\""
            )
        }
        let encodedList = try JSONEncoder().encode(trickySessions)
        for cut in [1, 2, 3, 7, 13, 40, 100] {
            if let parts = HistoryReader.parts(of: encodedList, count: cut) {
                var reassembled: [Session] = []
                for p in parts {
                    reassembled.append(contentsOf: try HistoryReader.sessions(from: p))
                }
                if reassembled != trickySessions {
                    issues.append("BUG[HistoryReader cut=\(cut)]: split+parse mismatch (\(reassembled.count) vs \(trickySessions.count))")
                }
            } else {
                issues.append("BUG[HistoryReader cut=\(cut)]: returned nil on valid list")
            }
        }
        // Truncated / malformed HistoryReader inputs (must not crash)
        for cut in [0, 1, 5, encodedList.count / 2, encodedList.count - 1] {
            let slice = encodedList.prefix(cut)
            _ = HistoryReader.parts(of: Data(slice), count: 4)
            _ = try? HistoryReader.sessions(from: Data(slice))
        }

        // 4c. BackupFolder stress: 35 saves with clock jumps + extra unrelated files
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("track-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        // Put an unrelated user file in the folder — BackupFolder must NEVER delete it!
        let userFile = tmpDir.appendingPathComponent("my-notes.txt")
        try Data("keep me".utf8).write(to: userFile)

        var clock = Date(timeIntervalSince1970: 1_760_000_000)
        var maxSize = 0
        for i in 0..<35 {
            // Occasionally jump clock backward by 2 hours
            clock = clock.addingTimeInterval(rng.rarely(4) ? -7200 : Double(rng.int(in: 2...300)))
            let size = (i == 5) ? 50_000 : rng.int(in: 500...4000)
            maxSize = max(maxSize, size)
            try BackupFolder.save(Data(repeating: UInt8(i % 251), count: size), in: tmpDir, now: clock)
        }
        if !FileManager.default.fileExists(atPath: userFile.path) {
            issues.append("BUG[BackupFolder]: deleted unrelated file my-notes.txt")
        }
        let remaining = try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.lastPathComponent.hasPrefix(BackupFolder.prefix) }
        let maxRemaining = remaining.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.max() ?? 0
        if maxRemaining != maxSize {
            issues.append("BUG[BackupFolder]: lost biggest backup (\(maxRemaining) vs \(maxSize))")
        }
        if remaining.isEmpty {
            issues.append("BUG[BackupFolder]: no backups left")
        }

        XCTAssertTrue(issues.isEmpty, "Backup/Reader/Folder issues (\(issues.count)):\n" + issues.joined(separator: "\n"))
    }

    // MARK: - 5. Scale (1,000 Sessions), Search, Performance & Concurrency Stress

    func testStressScalePerformanceAndConcurrency() throws {
        var rng = SeededRNG(seed: 0x57AE_5505_5CA1_0005)
        let names = ["Bench press", "Back squat", "Pull-up", "Assisted pull-up", "Single-arm dumbbell row", "Bulgarian split squat", "Plank", "Zebra press"]

        var sessions: [Session] = []
        sessions.reserveCapacity(1000)
        var t = Self.baseMs - 1000 * Self.dayMs
        for i in 0..<1000 {
            t += Int64(rng.int(in: 12...48)) * Self.hourMs
            let exs = (0..<6).map { j -> Exercise in
                let name = names[(i + j) % names.count]
                let sided = Sets.isOneSidedName(name)
                let sets = (0..<4).flatMap { s -> [TrainingSet] in
                    let kg = LiftDetection.shared.isBodyOnly(name) ? nil : Double(40 + ((i + s) % 60)) * 2.5
                    let reps = 6 + ((i + j + s) % 10)
                    return sided
                        ? [TrainingSet(kg: kg, reps: reps, rir: 2, done: true, side: .left), TrainingSet(kg: kg, reps: reps, rir: 2, done: true, side: .right)]
                        : [TrainingSet(kg: kg, reps: reps, rir: 2, done: true)]
                }
                return Exercise(name: name, sets: sets)
            }
            sessions.append(Session(id: "s\(i)", splitId: "sp\(i % 4)", name: "Day \(i % 4)", exercises: exs, startedAt: t, finishedAt: t + 50 * 60_000))
        }
        sessions.reverse() // newest first
        let now = (sessions.first?.finishedAt ?? Self.baseMs) + Self.hourMs

        func timed(_ label: String, _ work: () -> Void) -> Double {
            let s = Date()
            work()
            let ms = Date().timeIntervalSince(s) * 1000
            print("[SCALE 1000] \(label): \(String(format: "%.1f", ms)) ms")
            return ms
        }

        _ = timed("Metrics.progression") { _ = Metrics.progression(sessions) }
        _ = timed("Metrics.personalRecords") { _ = Metrics.personalRecords(sessions) }
        _ = timed("Metrics.improvements") { _ = Metrics.improvements(sessions) }
        _ = timed("Metrics.questProgress") { _ = Metrics.questProgress(sessions) }
        _ = timed("Metrics.weeklyStreak") { _ = Metrics.weeklyStreak(sessions, at: now) }
        _ = timed("Metrics.filterHistory") {
            _ = Metrics.filterHistorySessions(sessions, query: "bench", from: "2026-01-01", to: "2024-01-01") // inverted range!
            _ = Metrics.filterHistorySessions(sessions, query: "🏋️", from: "not-a-date", to: "9999-99-99")
        }
        _ = timed("MuscleRanks.compute") {
            let ranks = MuscleRanks.compute(sessions, bodyweightKg: 75)
            _ = MuscleRanks.overallRank(ranks)
            _ = MuscleRanks.closestWin(ranks)
            _ = RankShare.rows(ranks, unit: .kg)
        }
        _ = timed("Metrics.CalloutBaseline+call") {
            let base = Metrics.CalloutBaseline(sessions: sessions, bodyweightKg: 75)
            _ = Metrics.midSetCallout(sessions: sessions, active: sessions[0], exerciseName: "Bench press", candidateKg: 200, candidateReps: 10, unit: .kg, bodyweightKg: 75, baseline: base)
        }
        _ = timed("MonthRecap.compute") {
            let d = Date(timeIntervalSince1970: Double(now) / 1000)
            let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: d)
            if let y = c.year, let m = c.month { _ = MonthRecap.compute(sessions, year: y, month: m, now: now) }
        }
        _ = timed("HintContext + target") {
            let ctx = SuggestedSets.HintContext(sessions: sessions, splitId: "sp0")
            let settings = Settings.default
            for ex in sessions[0].exercises {
                _ = ctx.target(for: ex, at: 0, sessions: sessions, active: sessions[0], settings: settings)
            }
        }
        _ = timed("WorkoutShare.lines") { _ = WorkoutShare.lines(sessions, session: sessions[0], unit: .kg) }
        _ = timed("ExerciseSearch (200 queries)") {
            let usage = ExerciseSearch.usageScores(splits: [], sessions: sessions)
            let lib = LiftDetection.shared.exerciseNames
            let queries = ["", " ", "bp", "bench", "sq", "squat", "pull", "row", "zzz", "🏋️", "ไทย", String(repeating: "a ", count: 100), "!!!---...", "incline db press"]
            for i in 0..<200 {
                let q = queries[i % queries.count]
                let ranked = ExerciseSearch.rankedExercises(names: lib, query: q, usage: usage)
                XCTAssertLessThanOrEqual(ranked.count, lib.count)
            }
        }

        // Concurrent thread-safety stress on LiftDetection.shared (@unchecked Sendable)
        _ = timed("LiftDetection 8-thread race") {
            let probeNames = LiftDetection.shared.exerciseNames + (0..<200).map { "Custom race lift \($0) - variant" }
            DispatchQueue.concurrentPerform(iterations: 8) { worker in
                let ld = LiftDetection.shared
                for i in 0..<400 {
                    let n = probeNames[(worker * 97 + i) % probeNames.count]
                    _ = ld.detectLift(n)
                    _ = ld.exerciseKey(n)
                    _ = ld.musclesFor(n)
                    _ = ld.isBodyweight(n)
                    _ = ld.isBodyOnly(n)
                    _ = ld.isAssisted(n)
                }
            }
        }
    }

    // MARK: - 6. Deep Feature Probes (Assisted, Suggestions, Callouts, Swap, Ranks, Streak, Search)

    func testStressDeepFeatureProbes() throws {
        var findings: [String] = []
        let lib = LiftDetection.shared.exerciseNames

        // 6a. ExerciseSearch warmed per-query timing (fastest of 3 to avoid slow-runner spikes) + ranking sanity
        ExerciseSearch.warm(lib)
        let usage = ExerciseSearch.usageScores(splits: SplitTemplates.all.map { SplitTemplates.makeSplit($0) }, sessions: [])
        let maxDebugMs: Double = 500 // Catches uncached O(N*W) regressions (>2,500 ms Debug) without flaking on busy Debug CI Macs
        for (label, q) in [
            ("short 'bp'", "bp"),
            ("normal 'incline db press'", "incline db press"),
            ("typo 'bnech pres'", "bnech pres"),
            ("muscle 'chest'", "chest"),
            ("pasted 40 words", String(repeating: "bench ", count: 40)),
            ("pasted 100 words", String(repeating: "a ", count: 100)),
        ] {
            var bestMs = Double.infinity
            var hits = 0
            for _ in 0..<3 {
                let t0 = Date()
                hits = ExerciseSearch.rankedExercises(names: lib, query: q, usage: usage).count
                bestMs = min(bestMs, Date().timeIntervalSince(t0) * 1000)
            }
            print("[SEARCH] \(label): \(String(format: "%.1f", bestMs)) ms (\(hits) hits)")
            if bestMs > maxDebugMs {
                findings.append("PERF[ExerciseSearch]: warmed query '\(label)' best of 3 took \(String(format: "%.1f", bestMs)) ms (> \(Int(maxDebugMs)) ms)")
            }
        }
        if ExerciseSearch.rankedExercises(names: lib, query: "bench press", usage: usage).first != "Bench press" {
            findings.append("BUG[ExerciseSearch]: 'bench press' did not rank 'Bench press' first")
        }

        // 6b. SuggestedSets on Assisted lift via HintContext.target (real app path: harder = LESS help!)
        do {
            let prev = Session(
                id: "prev-a", splitId: "sp-a", name: "Pull",
                exercises: [Exercise(name: "Assisted pull-up", sets: [TrainingSet(kg: 20, reps: 12, rir: 3, done: true)])],
                startedAt: Self.baseMs - Self.dayMs, finishedAt: Self.baseMs - Self.dayMs + Self.hourMs
            )
            let ex = Exercise(name: "Assisted pull-up", sets: [TrainingSet(kg: nil, reps: nil, rir: nil, done: false)])
            let active = Session(id: "act-a", splitId: "sp-a", name: "Pull", exercises: [ex], startedAt: Self.baseMs, finishedAt: nil)
            let ctx = SuggestedSets.HintContext(sessions: [prev], splitId: "sp-a")
            var settings = Settings.default
            settings.suggest = true
            settings.adapt = true
            if let target = ctx.target(for: ex, at: 0, sessions: [prev], active: active, settings: settings, stepOverride: 2.5) {
                if target.kg >= 20 {
                    findings.append("BUG[SuggestedSets assisted via HintContext]: after 20kg help x 12 (RIR 3), suggested \(target.kg)kg help (expected < 20kg)")
                }
                if target.kg < 0 {
                    findings.append("BUG[SuggestedSets assisted via HintContext]: negative weight \(target.kg) suggested")
                }
            }
            // Small help (2kg) with step 5kg must clamp to 0, never negative
            let prevSmall = Session(
                id: "prev-a2", splitId: "sp-a", name: "Pull",
                exercises: [Exercise(name: "Assisted pull-up", sets: [TrainingSet(kg: 2, reps: 12, rir: 3, done: true)])],
                startedAt: Self.baseMs - Self.dayMs, finishedAt: Self.baseMs - Self.dayMs + Self.hourMs
            )
            let ctx2 = SuggestedSets.HintContext(sessions: [prevSmall], splitId: "sp-a")
            if let t2 = ctx2.target(for: ex, at: 0, sessions: [prevSmall], active: active, settings: settings, stepOverride: 5) {
                if t2.kg < 0 {
                    findings.append("BUG[SuggestedSets assisted small help]: negative weight \(t2.kg) suggested")
                }
            }
        }

        // 6c. SuggestedSets at repGoal = 1 (minimum allowed) and auto back-off at small weight
        do {
            let reset1 = SuggestedSets.resetReps(for: 1)
            if reset1 < 1 {
                findings.append("BUG[SuggestedSets.resetReps]: repGoal=1 returned \(reset1) (< 1)")
            }
            let last = TrainingSet(kg: 2.5, reps: 1, rir: 3, done: true)
            let ex = Exercise(name: "Bench press", sets: [
                TrainingSet(kg: 2.5, reps: 1, rir: 0, done: true),
                TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
            ])
            if let t = SuggestedSets.targetForSet(exercise: ex, index: 1, lastSessionSet: last, step: 2.5, repGoal: 1, adapt: true, bodyOnly: false) {
                if t.reps < 1 {
                    findings.append("BUG[SuggestedSets repGoal=1]: suggested reps=\(t.reps) (< 1)")
                }
                if t.kg < 0 {
                    findings.append("BUG[SuggestedSets backoff]: suggested negative kg=\(t.kg)")
                }
            }
            // Auto back-off when set 1 at 2.5 kg failed hard (reps = 3 < bottom 8, rir = 0, step = 5)
            let exBackoff = Exercise(name: "Bench press", sets: [
                TrainingSet(kg: 2.5, reps: 3, rir: 0, done: true),
                TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
            ])
            if let tb = SuggestedSets.targetForSet(exercise: exBackoff, index: 1, lastSessionSet: TrainingSet(kg: 2.5, reps: 10, rir: 2, done: true), step: 5, repGoal: 12, adapt: true, bodyOnly: false) {
                if tb.kg < 0 {
                    findings.append("BUG[SuggestedSets backoff]: step=5 on 2.5kg suggested negative kg=\(tb.kg)")
                }
            }
        }

        // 6d. Mid-set callout on Assisted lift rank-up (more help must NEVER trigger rank-up; less help crossing a tier should)
        do {
            let hist = [Session(
                id: "h1", splitId: "sp", name: "Pull",
                exercises: [Exercise(name: "Assisted pull-up", sets: [TrainingSet(kg: 40, reps: 5, rir: 2, done: true)])],
                startedAt: Self.baseMs, finishedAt: Self.baseMs + Self.hourMs
            )]
            let base = Metrics.CalloutBaseline(sessions: hist, bodyweightKg: 75)
            let moreHelp = Metrics.midSetCallout(sessions: hist, active: nil, exerciseName: "Assisted pull-up", candidateKg: 60, candidateReps: 12, unit: .kg, bodyweightKg: 75, baseline: base)
            let lessHelp = Metrics.midSetCallout(sessions: hist, active: nil, exerciseName: "Assisted pull-up", candidateKg: 5, candidateReps: 10, unit: .kg, bodyweightKg: 75, baseline: base)
            if let moreHelp {
                findings.append("BUG[midSetCallout assisted]: 60kg help (EASIER than 40kg) gave callout '\(moreHelp)'")
            }
            if lessHelp == nil {
                findings.append("BUG[midSetCallout assisted]: 5kg help x 10 (much harder than 40kg x 5) gave NO rank-up callout")
            }
        }

        // 6e. MuscleRanks with assisted pull-up where help > bodyweight (e.g. bw=60, assist=80)
        do {
            let hist = [Session(
                id: "h1", splitId: "sp", name: "Pull",
                exercises: [Exercise(name: "Assisted pull-up", sets: [TrainingSet(kg: 80, reps: 10, rir: 2, done: true)])],
                startedAt: Self.baseMs, finishedAt: Self.baseMs + Self.hourMs
            )]
            let ranks = MuscleRanks.compute(hist, bodyweightKg: 60)
            for r in ranks {
                if !r.progress.isFinite || r.progress < 0 || r.progress > 1 {
                    findings.append("BUG[MuscleRanks assist>bw]: \(r.muscle) progress=\(r.progress) out of [0,1]")
                }
                if let best = r.best, !best.kg.isFinite || best.kg < 0 {
                    findings.append("BUG[MuscleRanks assist>bw]: \(r.muscle) best.kg=\(best.kg)")
                }
            }
        }

        // 6f. Swap one-sided -> two-sided strips L/R on replacement AND exact Undo restores all pairs/IDs/sides/values
        do {
            var state = Training.initial
            let s1L = TrainingSet(id: "s1L", kg: 20, reps: 10, rir: 2, done: true, side: .left)
            let s1R = TrainingSet(id: "s1R", kg: 20, reps: 10, rir: 2, done: false, side: .right)
            let s2L = TrainingSet(id: "s2L", kg: 22.5, reps: 8, rir: 1, done: false, side: .left)
            let s2R = TrainingSet(id: "s2R", kg: 17.5, reps: 9, rir: 3, done: false, side: .right)
            let ex = Exercise(id: "ex-row", name: "Single-arm dumbbell row", sets: [s1L, s1R, s2L, s2R])
            state.splits = [Split(name: "Pull", exercises: [ex])]
            state.active = Session(id: "a1", splitId: state.splits[0].id, name: "Pull", exercises: [ex], startedAt: Self.baseMs, finishedAt: nil)
            let keptId = newId()
            let swapped = try TrainingEngine.swapActiveExercise(state, id: ex.id, name: "Lat pulldown", was: ex.name, keptId: keptId)
            try validateTraining(swapped)

            guard let newEx = swapped.active?.exercises.first(where: { $0.id == ex.id }),
                  let keptEx = swapped.active?.exercises.first(where: { $0.id == keptId }) else {
                findings.append("BUG[swapActiveExercise]: missing swapped or kept exercise")
                throw TrackError.message("missing")
            }
            if Sets.usesSides(newEx) || newEx.sets.count != 1 || newEx.sets[0].id != "s2L" {
                findings.append("BUG[swapActiveExercise]: bilateral target should have 1 plain set (s2L), got \(newEx.sets)")
            }
            if keptEx.sets != [s1L, s1R] {
                findings.append("BUG[swapActiveExercise]: kept exercise sets mismatch: \(keptEx.sets)")
            }

            // Immediate undo -> exact exercise equality!
            if let undone = TrainingEngine.unswapActiveExercise(swapped, sessionId: "a1", before: ex, keptId: keptId) {
                if undone.active?.exercises != [ex] {
                    findings.append("BUG[unswapActiveExercise]: immediate undo did not match exact before exercise")
                }
            } else {
                findings.append("BUG[unswapActiveExercise]: returned nil on immediate undo")
            }

            // Undo after editing the collapsed row -> keeps edited weight on s2L AND restores s2R verbatim
            var edited = swapped
            edited.active!.exercises[1].sets[0].kg = 55
            if let undoneEdit = TrainingEngine.unswapActiveExercise(edited, sessionId: "a1", before: ex, keptId: keptId),
               let backEx = undoneEdit.active?.exercises.first {
                if backEx.sets.count != 4 || backEx.sets[2].kg != 55 || backEx.sets[2].side != .left || backEx.sets[3] != s2R {
                    findings.append("BUG[unswapActiveExercise edited]: unexpected sets \(backEx.sets)")
                }
            } else {
                findings.append("BUG[unswapActiveExercise edited]: returned nil")
            }

            // Undo after deleting the collapsed row -> does NOT resurrect s2L or s2R
            var deleted = swapped
            deleted.active!.exercises[1].sets = []
            if let undoneDel = TrainingEngine.unswapActiveExercise(deleted, sessionId: "a1", before: ex, keptId: keptId),
               let backEx = undoneDel.active?.exercises.first {
                if backEx.sets != [s1L, s1R] {
                    findings.append("BUG[unswapActiveExercise deleted]: resurrected deleted collapsed pair: \(backEx.sets)")
                }
            } else {
                findings.append("BUG[unswapActiveExercise deleted]: returned nil")
            }

            // Right-first swap -> immediate undo restores exact right-first order
            let r1 = TrainingSet(id: "r1", kg: 20, reps: 10, rir: 2, done: false, side: .right)
            let l1 = TrainingSet(id: "l1", kg: 18, reps: 10, rir: 2, done: false, side: .left)
            let exRF = Exercise(id: "ex-rf", name: "Single-arm dumbbell row", sets: [r1, l1])
            var stRF = Training.initial
            stRF.active = Session(id: "a-rf", splitId: "sp", name: "Pull", exercises: [exRF], startedAt: Self.baseMs, finishedAt: nil)
            let swRF = try TrainingEngine.swapActiveExercise(stRF, id: exRF.id, name: "Lat pulldown", was: exRF.name, keptId: "k-rf")
            let unRF = TrainingEngine.unswapActiveExercise(swRF, sessionId: "a-rf", before: exRF, keptId: "k-rf")
            if unRF?.active?.exercises != [exRF] {
                findings.append("BUG[unswapActiveExercise right-first]: mismatch \(String(describing: unRF?.active?.exercises))")
            }
        }

        // 6g. Duplicate exercise in same workout + swap twice + unswap (check duplicate set ID crash!)
        do {
            var state = Training.initial
            let s1 = TrainingSet(kg: 80, reps: 8, rir: 2, done: true)
            let s2 = TrainingSet(kg: 80, reps: 8, rir: 2, done: false)
            let ex = Exercise(name: "Bench press", sets: [s1, s2])
            state.splits = [Split(name: "Push", exercises: [ex])]
            state.active = Session(id: "a1", splitId: state.splits[0].id, name: "Push", exercises: [ex], startedAt: Self.baseMs, finishedAt: nil)
            let k1 = newId()
            let step1 = try TrainingEngine.swapActiveExercise(state, id: ex.id, name: "Pull-up", was: ex.name, keptId: k1)
            // Swap a SECOND time on the same exercise!
            let exAfter1 = step1.active!.exercises.first { $0.id == ex.id }!
            let k2 = newId()
            let step2 = try TrainingEngine.swapActiveExercise(step1, id: exAfter1.id, name: "Zebra press", was: exAfter1.was ?? exAfter1.name, keptId: k2)
            try validateTraining(step2)
            if let u2 = TrainingEngine.unswapActiveExercise(step2, sessionId: "a1", before: exAfter1, keptId: k2) {
                try validateTraining(u2)
                if let u1 = TrainingEngine.unswapActiveExercise(u2, sessionId: "a1", before: ex, keptId: k1) {
                    try validateTraining(u1)
                }
            }
        }

        // 6h. Shared split with (R) right-first mode and empty split
        do {
            var exR = Sets.newExercise("Single-arm dumbbell row")
            exR = Sets.cycleSides(exR) // L -> R
            let mode = Sets.sidesMode(exR)
            let sp = Split(name: "RightFirst", exercises: [exR])
            let enc = Backup.encodeSplit(sp)
            let dec = try Backup.parseSharedSplit(enc)
            if Sets.sidesMode(dec.exercises[0]) != mode {
                findings.append("BUG[SharedSplit (R) mode]: encoded mode \(mode) ('\(enc.replacingOccurrences(of: "\n", with: "\\n"))') decoded as \(Sets.sidesMode(dec.exercises[0]))")
            }
        }

        // 6i. CSV import -> delete -> undo exactness + phantom PR badge on delete -> undo
        do {
            let csv = """
            Date,Workout Name,Exercise Name,Set Order,Weight,Reps,RPE,Duration
            2025-01-01 10:00:00,Push,Bench press,1,80,10,8,45m
            2025-01-03 10:00:00,Pull,Pull-up,1,0,10,8,40m
            2025-01-05 10:00:00,Legs,Back squat,1,100,8,8,50m
            """
            let res = try CsvImport.importCsv(text: csv, existing: .initial, unit: .kg, library: lib)
            var t = Training.initial
            t.sessions = CsvImport.addImported(existing: [], imported: res.sessions)
            t.sessions = Metrics.awardMissedQuests(t.sessions)
            let before = t.sessions
            let rem = Metrics.removeHistorySession(before, id: before[1].id)
            if let removed = rem.removed {
                let back = Metrics.restoreHistorySession(rem.sessions, session: removed, at: rem.index, minted: rem.minted)
                let beforeXP = Metrics.progression(before).total
                let backXP = Metrics.progression(back).total
                if beforeXP != backXP {
                    findings.append("BUG[CSV delete+undo XP]: beforeXP=\(beforeXP) != backXP=\(backXP)")
                }
                if back.map(\.id) != before.map(\.id) {
                    findings.append("BUG[CSV delete+undo order]: IDs mismatch")
                }
            }

            // Deleting an older heavy workout can temporarily qualify a later week for "two-record-workouts-week";
            // Undo must strip that phantom badge and return the exact pre-delete sessions.
            var st = Training.initial
            let d1 = Self.baseMs
            let d2 = d1 + 7 * Self.dayMs
            let d3 = d2 + Self.dayMs
            let d4 = d2 + 2 * Self.dayMs
            for (i, (at, exName, kg)) in [
                (d1, "Bench press", 100.0),
                (d2, "Back squat", 80.0),
                (d3, "Back squat", 90.0),   // PR #1 in week 2
                (d4, "Bench press", 80.0),  // NOT a PR while d1 (100 kg) exists; becomes PR #2 if d1 is deleted!
            ].enumerated() {
                let s = Session(id: "ph-\(i)", splitId: "sp", name: "W\(i)", exercises: [
                    Exercise(name: exName, sets: [TrainingSet(kg: kg, reps: 8, rir: 2, done: true)]),
                ], startedAt: at, finishedAt: at + Self.hourMs)
                st.sessions.insert(s, at: 0)
                st = Metrics.awardLatestQuests(st)
            }
            let preDelete = st.sessions
            let deleted = Metrics.removeHistorySession(preDelete, id: "ph-0")
            if let removed = deleted.removed {
                let undone = Metrics.restoreHistorySession(deleted.sessions, session: removed, at: deleted.index, minted: deleted.minted)
                if undone != preDelete {
                    findings.append("BUG[delete+undo phantom badge]: undo did not strip badge minted during delete")
                }
            }
        }

        // 6j. Weekly streak across year boundary (Dec 28 - Jan 5) & future-dated session
        do {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0)!
            func ms(_ y: Int, _ m: Int, _ d: Int) -> Int64 {
                let date = cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
                return Int64(date.timeIntervalSince1970 * 1000)
            }
            let sessions = [
                Session(id: "w1", splitId: "sp", name: "A", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 10, done: true)])], startedAt: ms(2025, 12, 22), finishedAt: ms(2025, 12, 22) + 3600_000),
                Session(id: "w2", splitId: "sp", name: "A", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 10, done: true)])], startedAt: ms(2025, 12, 29), finishedAt: ms(2025, 12, 29) + 3600_000),
                Session(id: "w3", splitId: "sp", name: "A", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 10, done: true)])], startedAt: ms(2026, 1, 5), finishedAt: ms(2026, 1, 5) + 3600_000),
            ]
            let streak = Metrics.weeklyStreak(sessions, at: ms(2026, 1, 6))
            if streak != 3 {
                findings.append("BUG[weeklyStreak year boundary]: expected 3 consecutive weeks across Dec/Jan, got \(streak)")
            }
            // Future-dated session (2 weeks ahead) must not break or inflate current streak
            let withFuture = [Session(id: "wf", splitId: "sp", name: "F", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 10, done: true)])], startedAt: ms(2026, 1, 20), finishedAt: ms(2026, 1, 20) + 3600_000)] + sessions
            let streakF = Metrics.weeklyStreak(withFuture, at: ms(2026, 1, 6))
            if streakF != 3 {
                findings.append("BUG[weeklyStreak future session]: expected 3 with future workout present, got \(streakF)")
            }
        }

        // 6k. WorkoutShare & CardShare on edge-case sessions (0 done sets, bodyweight-only, 200 exercises)
        do {
            let emptyS = Session(id: "e", splitId: "sp", name: "Empty", exercises: [], startedAt: Self.baseMs, finishedAt: Self.baseMs + 60_000)
            let linesEmpty = WorkoutShare.lines([emptyS], session: emptyS, unit: .kg)
            if linesEmpty.topLifts.count != 0 {
                findings.append("BUG[WorkoutShare empty]: had topLifts \(linesEmpty.topLifts)")
            }
            let bwS = Session(id: "bw", splitId: "sp", name: "BW", exercises: [
                Exercise(name: "Plank", sets: [TrainingSet(kg: nil, reps: 60, rir: 0, done: true)]),
                Exercise(name: "Pull-up", sets: [TrainingSet(kg: 0, reps: 12, rir: 1, done: true)]),
            ], startedAt: Self.baseMs, finishedAt: Self.baseMs + 600_000)
            _ = WorkoutShare.lines([bwS], session: bwS, unit: .lb)
            let ranks = MuscleRanks.compute([bwS], bodyweightKg: 75)
            _ = RankShare.rows(ranks, unit: .lb)
            for r in ranks { _ = RankShare.facts(r, unit: .lb) }
        }

        // 6l. Mid-set callout "-> Muscle Rank" accuracy check: does hitting the suggested target actually reach that rank?
        do {
            let hist = [Session(
                id: "h1", splitId: "sp", name: "Push",
                exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 55, reps: 8, rir: 2, done: true)])],
                startedAt: Self.baseMs, finishedAt: Self.baseMs + Self.hourMs
            )]
            let base = Metrics.CalloutBaseline(sessions: hist, bodyweightKg: 75)
            if let callout = Metrics.midSetCallout(sessions: hist, active: nil, exerciseName: "Bench press", candidateKg: 75, candidateReps: 8, unit: .kg, bodyweightKg: 75, baseline: base) {
                print("[CALLOUT] Bench 55->75x8: '\(callout)'")
            }
            // Active workout already beat 75x8 on set 1 -> set 2 at 75x8 must NOT say "new best"
            let active = Session(
                id: "a1", splitId: "sp", name: "Push",
                exercises: [Exercise(name: "Bench press", sets: [
                    TrainingSet(kg: 75, reps: 8, rir: 2, done: true),
                    TrainingSet(kg: 75, reps: 8, rir: 2, done: false),
                ])],
                startedAt: Self.baseMs + Self.dayMs, finishedAt: nil
            )
            let set2Callout = Metrics.midSetCallout(sessions: hist, active: active, exerciseName: "Bench press", candidateKg: 75, candidateReps: 8, unit: .kg, bodyweightKg: 75, baseline: base)
            if let set2Callout, set2Callout.lowercased().contains("new best") || set2Callout.lowercased().contains("best") {
                findings.append("BUG[midSetCallout active]: set 2 matching set 1 (75x8) still said '\(set2Callout)'")
            }
        }

        XCTAssertTrue(findings.isEmpty, "Deep feature probe findings (\(findings.count)):\n" + findings.joined(separator: "\n"))
    }
}

/// UIKit, Store, and RestTimer/Lock-Screen stress tests (run on iOS Simulator / Mac CI).
/// Uses `beginIsolatedStore()` so user data and demo mode are never touched.
final class ScreenStressTests: XCTestCase {
    @MainActor
    private func mountInWindow(_ vc: UIViewController, width: CGFloat = 393, height: CGFloat = 852) -> UIWindow {
        let win = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        let nav = UINavigationController(rootViewController: vc)
        nav.isNavigationBarHidden = true
        win.rootViewController = nav
        win.makeKeyAndVisible()
        nav.view.setNeedsLayout()
        nav.view.layoutIfNeeded()
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        return win
    }

    @MainActor
    func testStressEveryScreenEmptyAndPopulatedAndNarrow() {
        let restore = beginIsolatedStore()
        defer { restore() }

        let widths: [CGFloat] = [320, 393]

        // Phase 1: Completely empty store (brand new user)
        TrackStore.shared.commit { _ in Training.initial }
        for w in widths {
            let vcs: [UIViewController] = [
                TodayViewController(),
                HistoryViewController(),
                ProgressViewController(),
                RankViewController(),
                SettingsViewController(),
                PrivacyViewController(),
                AchievementsSheetController(),
                AddSplitSheetController(onCreated: { _ in }),
                CsvImportSheetController(),
                PickerSheetController(onAdd: { _ in {} }),
            ]
            for vc in vcs {
                let win = mountInWindow(vc, width: w)
                XCTAssertGreaterThan(vc.view.bounds.width, 0, "\(type(of: vc)) failed layout at width \(w)")
                win.isHidden = true
            }
        }

        // Phase 2: Heavy populated store (60 workouts, 8 splits, active workout with 15 exercises)
        var rng = SeededRNG(seed: 0x5CAE_E001)
        let baseMs: Int64 = 1_760_000_000_000
        let pool = ["Bench press", "Back squat", "Pull-up", "Assisted pull-up", "Single-arm dumbbell row", "Bulgarian split squat", "Plank", "Zebra press"]
        let splits = (0..<8).map { i in
            Split(
                id: "sp-\(i)",
                name: i == 0 ? "Push Heavy" : "Split \(i)",
                exercises: (0..<6).map { j in Sets.withSets(Sets.newExercise(pool[(i + j) % pool.count])) }
            )
        }
        var sessions: [Session] = []
        for i in 0..<60 {
            let at = baseMs - Int64(60 - i) * 36 * 3_600_000
            let exs = (0..<5).map { j -> Exercise in
                let name = pool[(i + j) % pool.count]
                let bw = LiftDetection.shared.isBodyOnly(name)
                return Exercise(name: name, sets: [
                    TrainingSet(kg: bw ? nil : Double(40 + (i % 40)) * 2.5, reps: 8 + (j % 5), rir: 2, done: true),
                    TrainingSet(kg: bw ? nil : Double(40 + (i % 40)) * 2.5, reps: 8 + (j % 5), rir: 1, done: true),
                ])
            }
            sessions.append(Session(id: "sess-\(i)", splitId: splits[i % splits.count].id, name: splits[i % splits.count].name, exercises: exs, startedAt: at, finishedAt: at + 3_000_000))
        }
        sessions.reverse()

        let activeExs = (0..<15).map { i in Sets.withSets(Sets.newExercise(pool[i % pool.count])) }
        let active = Session(id: "act-stress", splitId: splits[0].id, name: splits[0].name, exercises: activeExs, startedAt: baseMs, finishedAt: nil)
        var heavy = Training(splits: splits, sessions: sessions, active: active, settings: Settings(unit: .kg, weeklyGoal: 4, restSeconds: 90, theme: "dark", bodyweight: 75))
        heavy.sessions = Metrics.awardMissedQuests(heavy.sessions)
        TrackStore.shared.commit { _ in heavy }

        let sampleSession = TrackStore.shared.state.sessions[0]
        let calData = CalendarShareData.build(sessions: TrackStore.shared.state.sessions, month: Date(timeIntervalSince1970: Double(baseMs) / 1000), unit: .kg)
        let d = Date(timeIntervalSince1970: Double(baseMs) / 1000)
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: d)

        for w in widths {
            let workout = WorkoutViewController()
            let vcs: [UIViewController] = [
                TodayViewController(),
                SplitViewController(splitId: splits[0].id),
                workout,
                HistoryViewController(),
                SessionViewController(sessionId: sampleSession.id),
                EditSessionSheetController(session: sampleSession),
                ProgressViewController(),
                LiftViewController(exerciseName: "Bench press"),
                LiftViewController(exerciseName: "Plank"),
                RankViewController(),
                RecapViewController(year: comps.year ?? 2025, month: comps.month ?? 10),
                CompleteViewController(sessionId: sampleSession.id),
                SettingsViewController(),
                WorkoutShareSheetController(sessionId: sampleSession.id),
                CalendarShareSheetController(data: calData),
            ]
            for vc in vcs {
                let win = mountInWindow(vc, width: w)
                // Mutate store while screen is mounted to stress live observers
                TrackStore.shared.commit { s in
                    var n = s
                    n.settings.unit = rng.bool() ? .lb : .kg
                    return n
                }
                vc.view.setNeedsLayout()
                vc.view.layoutIfNeeded()
                XCTAssertGreaterThan(vc.view.bounds.width, 0)
                if let wvc = vc as? WorkoutViewController { wvc.isExiting = true }
                win.isHidden = true
            }
        }
    }

    @MainActor
    func testStressRestTimerAndLockScreenRapidLogging() throws {
        let restore = beginIsolatedStore()
        defer { restore() }

        let ex1 = Exercise(name: "Bench press", sets: [
            TrainingSet(kg: 80, reps: 8, rir: 2, done: false),
            TrainingSet(kg: 80, reps: 8, rir: 2, done: false),
        ])
        let ex2 = Exercise(name: "Pull-up", sets: [
            TrainingSet(kg: nil, reps: 10, rir: 2, done: false),
            TrainingSet(kg: nil, reps: 10, rir: 2, done: false),
        ])
        let sp = Split(id: "sp-lock", name: "Push", exercises: [ex1, ex2])
        let active = Session(id: "act-lock", splitId: sp.id, name: sp.name, exercises: [ex1, ex2], startedAt: nowMs() - 60_000, finishedAt: nil)
        TrackStore.shared.commit { _ in Training(splits: [sp], sessions: [], active: active, settings: .default) }

        // Hammer rapid RestTimer shifts (+15, -15, 0)
        for delta in [15, 15, 15, -15, -15, 15, 0, -30, 15] {
            _ = RestTimer.shift(deltaSeconds: delta)
        }

        // Rapidly log all 4 sets from Lock Screen; extra taps after completion must safely return false
        var logged = 0
        for _ in 0..<8 {
            if RestTimer.logNextSet() { logged += 1 }
        }
        XCTAssertEqual(logged, 4, "Lock Screen should log each of the 4 sets once and ignore extra taps")
        XCTAssertEqual(Sets.loggedCount(TrackStore.shared.state.active?.exercises ?? []), 4)
        XCTAssertNil(RestTimer.nextLoggableSet(in: TrackStore.shared.state))
    }
}
