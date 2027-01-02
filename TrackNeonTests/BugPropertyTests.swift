import XCTest
@testable import TrackNeon

/// Deterministic seeded PRNG so every property-test failure is 100% reproducible in CI.
struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64 = 0x5EED_CAFE_BABE_1337) { self.state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() & 0xFFFF_FFFF) / Double(UInt32.max)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }

    mutating func bool() -> Bool { (next() & 1) == 1 }

    mutating func pick<T>(_ items: [T]) -> T { items[int(in: 0...(items.count - 1))] }

    /// 1 in `n`.
    mutating func rarely(_ n: Int) -> Bool { int(in: 1...n) == 1 }
}

private let minute: Int64 = 60_000
private let hour: Int64 = 60 * minute
private let day: Int64 = 24 * hour
private let start: Int64 = 1_760_000_000_000
private let lifts = ["Bench press", "Back squat", "Lat pulldown", "Dumbbell curl", "Leg press", "Pull-up", "Assisted pull-up", "Single-arm dumbbell row"]

private extension SeededRNG {
    mutating func loggedSet(side: Side? = nil) -> TrainingSet {
        TrainingSet(kg: Double(int(in: 0...80)) * 2.5, reps: int(in: 1...20), rir: int(in: 0...4), done: true, side: side)
    }

    mutating func exercise(_ name: String, sets count: Int) -> Exercise {
        let sided = Sets.isOneSidedName(name)
        return Exercise(name: name, sets: (0..<count).flatMap { _ in
            sided ? [loggedSet(side: .left), loggedSet(side: .right)] : [loggedSet()]
        })
    }

    /// Finished workouts, newest first, with their XP and badges, as the app saves them.
    mutating func history(_ count: Int, splitId: String = "sp", every gap: ClosedRange<Int> = 1...60) -> [Session] {
        var state = Training.initial
        var at = start
        for i in 0..<count {
            at += Int64(int(in: gap)) * hour
            let names = lifts.filter { _ in bool() }
            let exercises = (names.isEmpty ? [lifts[0]] : names).map { exercise($0, sets: int(in: 1...4)) }
            state.sessions.insert(Session(id: "w\(i)", splitId: splitId, name: "Push", exercises: exercises, startedAt: at, finishedAt: at + hour), at: 0)
            state = Metrics.awardLatestQuests(state)
        }
        return state.sessions
    }

    mutating func spelling(of name: String) -> String {
        var text = bool() ? name.uppercased() : name.lowercased()
        text = text.replacingOccurrences(of: " ", with: pick([" ", "-", "  ", ""]))
        return bool() ? " \(text) " : text
    }

    mutating func text(_ signs: String, _ length: ClosedRange<Int>) -> String {
        let all = Array(signs)
        return String((0..<int(in: length)).map { _ in pick(all) })
    }
}

/// Every bug once fixed in the rules, as a rule that must hold for any input.
/// Each was seen failing with its old fault put back.
final class BugPropertyTests: XCTestCase {
    private func csv(_ rows: [[String]], line: String = "\n") -> String {
        ([["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight", "Weight Unit", "Reps", "RPE"]] + rows)
            .map { $0.joined(separator: ",") }.joined(separator: line)
    }

    private func row(_ weight: String, _ reps: String, lift: String = "Bench press", unit: String = "kg", duration: String = "60m", date: String = "2026-10-14 18:00:00") -> [String] {
        [date, "Push", duration, lift, "1", weight, unit, reps, ""]
    }

    private func read(_ text: String, into existing: Training = .initial) throws -> CsvImportResult {
        try CsvImport.importCsv(text: text, existing: existing, unit: .kg, library: [])
    }

    private func inZone(_ name: String, _ work: () throws -> Void) rethrows {
        let before = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: name)!
        defer { NSTimeZone.default = before }
        try work()
    }

    // MARK: - Finishing

    func testAWorkoutNeverEndsBeforeItStartsNorLongAfterItsLastSet() throws {
        var rng = SeededRNG(seed: 1)
        for _ in 0..<500 {
            var state = Training.initial
            var active = Session(id: "a", splitId: "", name: "Push", exercises: [rng.exercise(lifts[0], sets: 2)], startedAt: start)
            active.lastLoggedAt = rng.bool() ? start + Int64(rng.int(in: 0...600)) * minute : nil
            state.active = active
            let now = start + Int64(rng.int(in: -600...1200)) * minute
            let input = "now +\((now - start) / minute) min, last set \(active.lastLoggedAt.map { "+\(($0 - start) / minute) min" } ?? "unknown")"
            let done = try XCTUnwrap(TrainingEngine.finishSession(state, now: now).sessions.first?.finishedAt, input)
            XCTAssertGreaterThanOrEqual(done, start, input)
            if let last = active.lastLoggedAt { XCTAssertLessThan(done - last, TrainingEngine.idleMs, input) }
            if let saved = TrainingEngine.finishForgotten(state, now: now) {
                XCTAssertNil(TrainingEngine.finishForgotten(saved, now: now + day), "Saved twice: \(input)")
            }
        }
    }

    func testFinishingKeepsExactlyTheWholeLoggedSets() throws {
        var rng = SeededRNG(seed: 2)
        for _ in 0..<500 {
            var ex = rng.exercise(rng.pick(lifts), sets: rng.int(in: 1...4))
            for i in ex.sets.indices { ex.sets[i].done = rng.bool() }
            var state = Training.initial
            state.active = Session(id: "a", splitId: "", name: "Push", exercises: [ex], startedAt: start)
            let input = "\(ex.name) \(zip(Sets.setLabels(ex.sets), ex.sets).map { "\($0)\($1.done ? "✓" : "–")" })"
            let whole = Sets.setGroups(ex.sets).filter { $0.allSatisfy(\.done) }
            XCTAssertEqual(Sets.loggedCount([ex]), whole.count, input)
            guard !whole.isEmpty else { XCTAssertThrowsError(try TrainingEngine.finishSession(state, now: start), input); continue }
            let saved = try XCTUnwrap(TrainingEngine.finishSession(state, now: start).sessions.first)
            XCTAssertEqual(saved.exercises.flatMap(\.sets), whole.flatMap { $0 }, input)
        }
    }

    // MARK: - Weights and records

    func testOneRepIsWorthItsOwnWeightAndMoreIsNeverWorse() {
        var rng = SeededRNG(seed: 3)
        for _ in 0..<500 {
            let kg = rng.double(in: 0...Limits.kg), reps = rng.int(in: 1...(Limits.reps - 1))
            XCTAssertEqual(Sets.estimate(TrainingSet(kg: kg, reps: 1)), kg)
            XCTAssertLessThanOrEqual(Sets.estimate(TrainingSet(kg: kg, reps: reps)), Sets.estimate(TrainingSet(kg: kg, reps: reps + 1)), "\(kg) kg × \(reps)")
        }
    }

    func testAnImportedPoundWeightReadsBackAsItWas() throws {
        var rng = SeededRNG(seed: 4)
        for _ in 0..<200 {
            let lb = Double(rng.int(in: 1...4000)) / 4
            let kg = try XCTUnwrap(read(csv([row("\(lb)", "8", unit: "lb")])).sessions.first?.exercises.first?.sets.first?.kg)
            XCTAssertEqual(kg, lb / Limits.lbPerKg, accuracy: 1e-9, "\(lb) lb")
        }
    }

    func testAPoundStepAddsExactlyThatManyPounds() throws {
        var rng = SeededRNG(seed: 5)
        for _ in 0..<500 {
            let lb = Double(rng.int(in: 1...2000)) / 4, step = rng.pick(SuggestedSets.stepsLb)
            let last = TrainingSet(kg: lb / Limits.lbPerKg, reps: 12, rir: 2, done: true)
            let next = try XCTUnwrap(SuggestedSets.suggestedSet(last: last, step: step / Limits.lbPerKg))
            XCTAssertEqual(Double(Format.displayWeight(next.kg, unit: .lb)), lb + step, "\(lb) lb + \(step)")
        }
    }

    func testAStepLearnedInPoundsIsAPoundStep() {
        var rng = SeededRNG(seed: 6)
        for _ in 0..<200 {
            let step = rng.pick([2.5, 5, 10]), from = Double(rng.int(in: 20...60)) * 5
            let sets = (0..<4).map { TrainingSet(kg: (from + Double($0) * step) / Limits.lbPerKg, reps: 8, rir: 1, done: true) }
            let session = Session(id: "s", splitId: "", name: "", exercises: [Exercise(name: lifts[0], sets: sets)], startedAt: start, finishedAt: start)
            let learned = SuggestedSets.weightStep(sessions: [session], name: lifts[0], unit: .lb, currentKg: from / Limits.lbPerKg)
            XCTAssertEqual(learned * Limits.lbPerKg, step, accuracy: 1e-3, "\(from) lb in steps of \(step)")
        }
    }

    /// A lighter or heavier setup (another cuff, another machine), or one odd jump, says nothing about the usual step.
    func testAnOddSetupNeverChangesTheStep() {
        var rng = SeededRNG(seed: 35)
        func day(_ weights: [Double]) -> Session {
            Session(id: newId(), splitId: "", name: "", exercises: [Exercise(name: lifts[0], sets: weights.map { TrainingSet(kg: $0, reps: 8, rir: 1, done: true) })], startedAt: start, finishedAt: start)
        }
        for _ in 0..<200 {
            let now = Double(rng.int(in: 24...60)) * 2.5, step = rng.pick([1.25, 2.5, 5]), odd = rng.pick([3.75, 6.25, 7.5])
            let usual = day((0...3).map { now - Double($0) * step })
            let far = rng.bool() ? now * 0.1 : now * 2.5
            let other = day((0...5).map { far + Double($0) * odd }.filter { $0 < now * 0.4 || $0 > now * 2.2 })
            let input = "\(now) kg in steps of \(step), and \(other.exercises[0].sets.map { $0.kg! })"
            XCTAssertEqual(SuggestedSets.weightStep(sessions: [other, usual], name: lifts[0], currentKg: now), step, input)
            let jumps = day([now, now - step, now - step - odd])
            XCTAssertEqual(SuggestedSets.weightStep(sessions: [jumps], name: lifts[0], currentKg: now), SuggestedSets.estimatedStep(name: lifts[0], currentKg: now), "\(now) kg, one jump of \(step) and one of \(odd)")
        }
    }

    func testNothingLeftInTheTankAsksForTheSameAgain() {
        var rng = SeededRNG(seed: 36)
        for _ in 0..<300 {
            let goal = rng.int(in: Limits.repGoalMin...Limits.repGoalMax), kg = Double(rng.int(in: 1...80)) * 2.5, reps = rng.int(in: 1...max(1, goal - 1))
            guard reps < goal else { continue }
            let ex = Exercise(name: lifts[0], sets: [TrainingSet(kg: kg, reps: reps, rir: 0, done: true), TrainingSet()])
            let next = SuggestedSets.targetForSet(exercise: ex, index: 1, lastSessionSet: nil, step: 2.5, repGoal: goal)
            XCTAssertEqual(next?.kg, kg)
            XCTAssertEqual(next?.reps, reps, "\(kg) kg × \(reps) with 0 left, goal \(goal)")
        }
    }

    func testASharedWorkoutShowsItsStrongestLiftsFirst() {
        var rng = SeededRNG(seed: 37)
        for _ in 0..<200 {
            let sets = lifts.prefix(5).map { ($0, Double(rng.int(in: 30...50)) * 2.5, rng.int(in: 1...4)) }
            let day = Session(id: "s", splitId: "", name: "Push", exercises: sets.map { Exercise(name: $0.0, sets: [TrainingSet(kg: $0.1, reps: $0.2, rir: 1, done: true)]) }, startedAt: start, finishedAt: start + 60 * minute)
            // One rep is worth its own weight.
            let worth = Dictionary(uniqueKeysWithValues: sets.map { ($0.0, $0.2 == 1 ? $0.1 : $0.1 * (1 + Double($0.2) / 30)) })
            let shown = WorkoutShare.lines([day], session: day, unit: .kg).topLifts.map { worth[$0.name]! }
            XCTAssertEqual(shown, Array(worth.values.sorted(by: >).prefix(4)), "\(sets)")
        }
    }

    /// No suggested number may be one that ticking then refuses.
    func testEverySuggestionCanBeLogged() {
        var rng = SeededRNG(seed: 7)
        for _ in 0..<2000 {
            let edge = rng.bool()
            let last = TrainingSet(
                kg: edge ? rng.pick([0, 1, Limits.kg - 1, Limits.kg]) : Double(rng.int(in: 0...400)) / 2,
                reps: edge ? rng.pick([1, Limits.reps - 1, Limits.reps]) : rng.int(in: 1...30), rir: rng.int(in: 0...9), done: true
            )
            let step = rng.pick(SuggestedSets.stepsKg) * (rng.bool() ? 1 : -1)
            let goal = rng.int(in: Limits.repGoalMin...Limits.repGoalMax), adapt = rng.bool(), body = rng.bool()
            let ex = Exercise(name: "", sets: [last, TrainingSet()])
            let input = "\(last.kg!) kg × \(last.reps!) @ \(last.rir!), step \(step), goal \(goal), adapt \(adapt), body only \(body)"
            for target in [
                SuggestedSets.suggestedSet(last: last, step: step, repGoal: goal, bodyOnly: body),
                SuggestedSets.targetForSet(exercise: ex, index: 1, lastSessionSet: nil, step: step, repGoal: goal, adapt: adapt, bodyOnly: body),
            ] {
                guard let target else { XCTFail("No suggestion: \(input)"); continue }
                XCTAssertNil(TrainingEngine.setProblem(TrainingSet(kg: target.kg, reps: target.reps, rir: target.rir)), input)
            }
        }
    }

    func testTheSameWeightReadInTheOtherUnitIsNoRecord() throws {
        var rng = SeededRNG(seed: 8)
        for _ in 0..<1000 {
            let unit = rng.pick([WeightUnit.kg, .lb])
            let old = unit == .lb ? Double(rng.int(in: 1...800)) / 4 : Double(rng.int(in: 1...2000)) / 4 / Limits.lbPerKg
            let again = try XCTUnwrap(Format.weightInKg(Format.displayWeight(old, unit: unit), unit: unit))
            let days = [old, again].enumerated().map { i, kg in
                Session(id: "\(i)", splitId: "", name: "", exercises: [Exercise(id: "e", name: lifts[0], sets: [TrainingSet(kg: kg, reps: 8, rir: 1, done: true)])], startedAt: start + Int64(i) * day, finishedAt: start + Int64(i) * day)
            }
            let input = "\(old) kg shown as \(Format.weight(old, unit: unit)), logged as \(again) kg"
            XCTAssertTrue(Metrics.improvements(days).isEmpty, input)
            XCTAssertTrue(Metrics.freshBestIds(days, session: days[1]).isEmpty, input)
        }
    }

    func testAnAssistedLiftsRecordIsTheLeastHelp() {
        var rng = SeededRNG(seed: 9)
        for _ in 0..<200 {
            let ex = rng.exercise("Assisted pull-up", sets: rng.int(in: 1...5))
            let least = ex.sets.compactMap(\.kg).min()
            let session = Session(id: "s", splitId: "", name: "", exercises: [ex], startedAt: start, finishedAt: start)
            XCTAssertEqual(Metrics.personalRecords([session]).first?.kg, least, "\(ex.sets.map { $0.kg! })")
            XCTAssertEqual(Sets.bestSet(ex.sets, of: ex.name)?.kg, least)
        }
    }

    func testRepsPastTheCapDoNotRaiseARank() {
        var rng = SeededRNG(seed: 10)
        let ld = LiftDetection.shared
        func rank(_ name: String, _ kg: Double, _ reps: Int) -> [Double] {
            let session = Session(id: "s", splitId: "", name: "", exercises: [Exercise(name: name, sets: [TrainingSet(kg: kg, reps: reps, rir: 0, done: true)])], startedAt: start, finishedAt: start)
            return MuscleRanks.compute([session], bodyweightKg: 80).map { Double($0.rank) + $0.progress }
        }
        for _ in 0..<200 {
            let (name, cap) = rng.pick([(lifts[0], ld.maxReps), ("Pull-up", ld.bodyweightMaxReps)])
            let kg = Double(rng.int(in: 1...30)), reps = rng.int(in: cap...Limits.reps)
            XCTAssertEqual(rank(name, kg, reps), rank(name, kg, cap), "\(name) \(kg) kg × \(reps)")
        }
    }

    // MARK: - Typing

    func testATickedSetIsAlwaysOneThatCanBeSaved() {
        var rng = SeededRNG(seed: 11)
        for _ in 0..<3000 {
            let set = rng.bool() ? rng.loggedSet() : TrainingSet()
            func typed() -> String { rng.rarely(6) ? "" : rng.text("0123456789.,- ๘x", 1...5) }
            let input = SetInput(weight: typed(), reps: typed(), rir: typed()), unit = rng.pick([WeightUnit.kg, .lb])
            let read = TrainingEngine.parseSetInput(set, input: input, unit: unit, autoLog: rng.bool(), bodyweight: rng.bool())
            // Said again here: asking the app's own check would agree with whatever it says.
            let fits = (0...Limits.kg).contains(read.kg ?? 0) && (1...Limits.reps).contains(read.reps ?? 1) && (0...Limits.rir).contains(read.rir ?? 0)
            if !fits || read.done && (read.kg == nil || read.reps == nil || read.rir == nil) { XCTFail("\(input) \(unit) saved \(read)") }
            let body = rng.bool(), blank = TrainingSet(kg: read.kg, reps: read.reps, rir: read.rir)
            let ticks = (try? TrainingEngine.toggleDone(blank, bodyweight: body)) != nil
            XCTAssertEqual(ticks, read.reps != nil && (read.kg != nil || body), "\(blank), bodyweight \(body)")
        }
    }

    /// On a pull-up an empty weight means bodyweight, before the tick and after it.
    func testEmptyingTheWeightOfABodyweightSetKeepsItsTick() {
        var rng = SeededRNG(seed: 12)
        for _ in 0..<200 {
            let set = rng.loggedSet()
            let read = TrainingEngine.parseSetInput(set, input: SetInput(weight: "", reps: "\(set.reps!)", rir: "\(set.rir!)"), unit: .kg, bodyweight: true)
            XCTAssertTrue(read.done, "\(set.kg!) kg × \(set.reps!)")
            XCTAssertEqual(read.kg, 0)
        }
    }

    func testAnyNameFitsOnceItIsAnExercise() throws {
        var rng = SeededRNG(seed: 13)
        for _ in 0..<300 {
            var state = Training.initial
            let name = "a" + rng.text("ab é💪ดั ", 0...250)
            state.splits = [Split(name: "Push", exercises: [Sets.newExercise(name)])]
            XCTAssertNoThrow(try validateTraining(state), name)
            state = try TrainingEngine.startSession(state, split: state.splits[0], now: start)
            state = try TrainingEngine.swapActiveExercise(state, id: state.splits[0].exercises[0].id, name: name + "b")
            XCTAssertNoThrow(try validateTraining(state), name)
        }
    }

    // MARK: - Starting and swapping

    /// Slow and plain: look through the split's workouts from the newest for each lift.
    func testEachLiftRemembersItsOwnLastTime() {
        var rng = SeededRNG(seed: 14)
        for _ in 0..<60 {
            let sessions = rng.history(rng.int(in: 1...12))
            let last = TrainingEngine.lastByLift(sessions, splitId: "sp")
            for name in lifts {
                let ex = Exercise(name: name, sets: [])
                let expected = sessions.lazy.compactMap { $0.exercises.first { $0.name == name } }.first
                XCTAssertEqual(TrainingEngine.lastTime(of: ex, in: last)?.sets, expected?.sets, "\(name) in \(sessions.map { $0.exercises.map(\.name) })")
            }
        }
    }

    func testAStartedSetIsBlankOnlyWhereItGetsASuggestion() throws {
        var rng = SeededRNG(seed: 15)
        for _ in 0..<100 {
            var state = Training.initial
            state.sessions = rng.history(rng.int(in: 0...3))
            state.settings.suggest = rng.bool()
            let split = Split(id: "sp", name: "Push", exercises: lifts.map { rng.exercise($0, sets: rng.int(in: 1...5)) })
            state.splits = [split]
            let active = try XCTUnwrap(TrainingEngine.startSession(state, split: split, now: start + 9000 * day).active)
            let hints = SuggestedSets.HintContext(sessions: state.sessions, splitId: "sp")
            for ex in active.exercises {
                for (i, set) in ex.sets.enumerated() where set.kg == nil {
                    XCTAssertNotNil(hints.target(for: ex, at: i, sessions: state.sessions, active: active, settings: state.settings), "\(ex.name) set \(i + 1) is empty and has no suggestion")
                }
            }
        }
    }

    // MARK: - History, XP and badges

    func testCorrectingAWeightNeverChangesXP() {
        var rng = SeededRNG(seed: 16)
        for _ in 0..<60 {
            var sessions = rng.history(rng.int(in: 1...8), every: 1...12)
            // Older versions gave other amounts.
            for i in sessions.indices where rng.bool() { sessions[i].xpEarned = rng.int(in: 0...200) }
            let edited = rng.pick(sessions)
            let exercises = edited.exercises.map { ex in
                var copy = ex
                for i in copy.sets.indices { copy.sets[i].kg = Double(rng.int(in: 0...100)); copy.sets[i].reps = rng.int(in: 1...20) }
                return copy
            }
            let after = Metrics.editHistorySession(sessions, id: edited.id, exercises: exercises).sessions
            XCTAssertEqual(after.map(\.xpEarned), sessions.map(\.xpEarned), "Edited \(edited.id)")
        }
    }

    func testDeletingAWorkoutKeepsBadgesTheRestEarnAndUndoIsExact() {
        var rng = SeededRNG(seed: 17)
        for _ in 0..<60 {
            let sessions = rng.history(rng.int(in: 1...14))
            let ids = Set(sessions.map(\.id).filter { _ in rng.rarely(3) })
            let input = "\(sessions.count) workouts without \(ids.sorted())"
            let one = Metrics.removeHistorySession(sessions, id: rng.pick(sessions).id)
            XCTAssertEqual(one.sessions, Metrics.awardMissedQuests(one.sessions), input)
            XCTAssertEqual(Metrics.restoreHistorySession(one.sessions, session: one.removed!, at: one.index, minted: one.minted), sessions, input)
            let left = Metrics.removeSessions(sessions, ids: ids)
            XCTAssertEqual(left, Metrics.awardMissedQuests(left), input)
            XCTAssertEqual(Metrics.returnSessions(left, removed: sessions.filter { ids.contains($0.id) }, minted: Metrics.newBadges(left, since: sessions)), sessions, input)
        }
    }

    func testUndoBringsBackAWorkoutWithATwin() {
        var rng = SeededRNG(seed: 18)
        for _ in 0..<100 {
            var sessions = rng.history(rng.int(in: 2...6))
            sessions[1].name = sessions[0].name
            sessions[1].startedAt = sessions[0].startedAt // same name, same minute
            let gone = [sessions[0]]
            let back = Metrics.returnSessions(Metrics.removeSessions(sessions, ids: ["\(gone[0].id)"]), removed: gone, minted: [])
            XCTAssertEqual(Set(back.map(\.id)), Set(sessions.map(\.id)))
        }
    }

    /// Edited to a heavier weight and then deleted: Undo took a badge (and its XP) the other workouts had earned before.
    func testUndoOfADeleteGivesBackExactlyTheSameBadges() throws {
        let lifts = ["Bench press", "Back squat", "Leg press"]
        for seed in 1...200 {
            var rng = SeededRNG(seed: UInt64(seed)), state = Training.initial, at: Int64 = 1_760_000_000_000
            for i in 0..<rng.int(in: 6...24) {
                at += Int64(rng.int(in: 12...60)) * 3_600_000
                let exercises = lifts.map { Exercise(name: $0, sets: [TrainingSet(kg: Double(rng.int(in: 10...60)) * 2.5, reps: rng.int(in: 3...12), rir: 1, done: true)]) }
                state.sessions.insert(Session(id: "w\(i)", splitId: "", name: "P", exercises: exercises, startedAt: at, finishedAt: at + 3_600_000), at: 0)
                state = Metrics.awardLatestQuests(state)
            }
            var heavy = rng.pick(state.sessions)
            for i in heavy.exercises.indices { heavy.exercises[i].sets[0].kg = 300 }
            let before = Metrics.editHistorySession(state.sessions, id: heavy.id, exercises: heavy.exercises).sessions
            let one = Metrics.removeHistorySession(before, id: heavy.id)
            XCTAssertEqual(Metrics.restoreHistorySession(one.sessions, session: try XCTUnwrap(one.removed), at: one.index, minted: one.minted),
                           before, "seed \(seed)")
            let left = Metrics.removeSessions(before, ids: [heavy.id])
            XCTAssertEqual(Metrics.returnSessions(left, removed: before.filter { $0.id == heavy.id }, minted: Metrics.newBadges(left, since: before)),
                           before, "seed \(seed), removed as an import")
        }
    }

    /// A workout of one exercise, in a split that has the same.
    private func training(_ ex: Exercise) -> Training {
        var state = Training(splits: [Split(id: "sp", name: "Pull", exercises: [Exercise(id: ex.id, name: ex.name, sets: ex.sets.map { TrainingSet(side: $0.side) })])])
        state.active = Session(id: "a", splitId: "sp", name: "Pull", exercises: [ex], startedAt: 1_760_000_000_000)
        return state
    }

    /// Ticked before or after, with a set added: a swap for today leaves the split's L and R and its set count alone.
    func testASwapForTodayLeavesTheSplitAlone() throws {
        let sided = "Single-arm dumbbell row", plain = "Bench press"
        for (from, to) in [(sided, plain), (plain, sided), (sided, "Single-leg press"), (plain, "Back squat")] {
            for ticked in [false, true] {
                var ex = Sets.withSets(Sets.newExercise(from))
                if ticked { for i in Sets.setGroups(ex.sets)[0].indices { ex.sets[i] = TrainingSet(id: ex.sets[i].id, kg: 20, reps: 8, rir: 1, done: true, side: ex.sets[i].side) } }
                let start = training(ex)
                var state = TrainingEngine.syncRoutine(try TrainingEngine.swapActiveExercise(start, id: ex.id, name: to, was: from))
                XCTAssertEqual(state.splits, start.splits, "\(from) to \(to), ticked \(ticked)")
                state = TrainingEngine.syncRoutine(TrainingEngine.updateActiveExercise(state, exerciseId: ex.id) { var c = $0; c.sets = Sets.addSet(c); c.sets[0].done = true; return c })
                XCTAssertEqual(state.splits, start.splits, "\(from) to \(to), ticked \(ticked), then a set added")
            }
        }
    }

    /// A swap for good gives the split the new lift's sides, also when a set was ticked first, and keeps its set count.
    func testASwapForGoodGivesTheSplitTheNewLiftsSides() throws {
        for (from, to) in [("Single-arm dumbbell row", "Bench press"), ("Bench press", "Single-arm dumbbell row")] {
            for ticked in [false, true] {
                var ex = Sets.withSets(Sets.newExercise(from))
                if ticked { for i in Sets.setGroups(ex.sets)[0].indices { ex.sets[i].done = true } }
                let start = training(ex)
                let state = TrainingEngine.syncRoutine(try TrainingEngine.swapActiveExercise(start, id: ex.id, name: to, keptId: "k"))
                let own = state.splits[0].exercises[0]
                XCTAssertEqual(own.name, to)
                XCTAssertEqual(own.sets.map(\.side), Sets.withSets(Sets.newExercise(to)).sets.map(\.side), "\(from) to \(to), ticked \(ticked)")
                XCTAssertEqual(TrainingEngine.syncRoutine(state), state)
                let undone = TrainingEngine.syncRoutine(try XCTUnwrap(TrainingEngine.unswapActiveExercise(state, sessionId: "a", before: ex, keptId: "k", splitName: from)))
                XCTAssertEqual(undone.active, start.active)
                XCTAssertEqual(undone.splits[0].exercises.map(\.name), [from])
                XCTAssertEqual(undone.splits[0].exercises[0].sets.map(\.side), ex.sets.map(\.side), "\(from) to \(to) and back, ticked \(ticked)")
            }
        }
    }

    /// Whatever was done while swapped, Undo gives back whole L/R pairs, every number typed since, and nothing deleted.
    func testUndoOfASwapKeepsEveryPairWhole() throws {
        for seed in 1...3000 {
            var rng = SeededRNG(seed: UInt64(seed))
            var ex = Sets.withSets(Sets.newExercise("Single-arm dumbbell row"))
            for i in ex.sets.indices where rng.bool() { ex.sets[i].kg = 20; ex.sets[i].reps = i + 1 }
            for i in 0..<(rng.int(in: 0...3) * 2) where rng.int(in: 0...5) > 0 { ex.sets[i].kg = 20; ex.sets[i].reps = i + 1; ex.sets[i].done = true }
            var state = try TrainingEngine.swapActiveExercise(training(ex), id: ex.id, name: rng.bool() ? "Bench press" : "Single-leg press", was: rng.bool() ? ex.name : nil, keptId: "k")
            var steps = "", typed: [String: Int] = [:], gone = Set<String>()
            for step in 0..<rng.int(in: 0...4) {
                let card = rng.pick(state.active!.exercises.filter { !$0.sets.isEmpty }.map(\.id))
                state = TrainingEngine.updateActiveExercise(state, exerciseId: card) { old in
                    var c = old
                    let at = rng.int(in: 0...(c.sets.count - 1))
                    switch rng.int(in: 0...3) {
                    case 0:
                        steps += " tick"
                        c.sets[at].kg = 50; c.sets[at].reps = 100 + step; c.sets[at].done = true
                        typed[c.sets[at].id] = 100 + step
                    case 1: steps += " sides"; c = Sets.cycleSides(c)
                    case 2: steps += " add"; c.sets = Sets.addSet(c)
                    default:
                        guard Sets.setCount(c.sets) > 1 else { break }
                        steps += " delete"
                        let left = Sets.removingGroup(c.sets, containing: c.sets[at].id)
                        gone.formUnion(Set(c.sets.map(\.id)).subtracting(left.map(\.id)))
                        c.sets = left
                    }
                    return c
                }
            }
            let input = "seed \(seed):\(steps)"
            let now = state.active!.exercises.flatMap(\.sets)
            let out = try XCTUnwrap(TrainingEngine.unswapActiveExercise(state, sessionId: "a", before: ex, keptId: "k")?.active?.exercises)
            XCTAssertEqual(out.count, 1, input)
            if steps.isEmpty { XCTAssertEqual(out[0], ex, input) }
            XCTAssertTrue(Sets.setGroups(out[0].sets).allSatisfy { $0.count == 2 }, "\(input): \(Sets.setLabels(out[0].sets))")
            XCTAssertEqual(Set(out[0].sets.map(\.id)).count, out[0].sets.count, input)
            XCTAssertTrue(gone.isDisjoint(with: out[0].sets.map(\.id)), input)
            for set in now where typed[set.id] != nil && set.reps == typed[set.id] {
                XCTAssertTrue(out[0].sets.contains { $0.id == set.id && $0.reps == set.reps && $0.done == set.done }, "\(input): \(set)")
            }
        }
    }

    func testNumbersTypedOnTheSecondSideShowWhileSwapped() throws {
        var ex = Sets.withSets(Sets.newExercise("Single-arm dumbbell row"))
        ex.sets[1].kg = 32.5; ex.sets[1].reps = 7
        let swapped = try TrainingEngine.swapActiveExercise(training(ex), id: ex.id, name: "Bench press", was: ex.name, keptId: "k")
        let first = try XCTUnwrap(swapped.active?.exercises[0].sets.first)
        XCTAssertEqual(first.kg, 32.5)
        XCTAssertEqual(first.reps, 7)
        XCTAssertNil(first.side)
        XCTAssertEqual(TrainingEngine.unswapActiveExercise(swapped, sessionId: "a", before: ex, keptId: "k")?.active?.exercises, [ex])
    }

    /// Two launches must show the same order, so nothing may follow the order of a dictionary.
    func testBadgesWonTogetherComeInTheListsOrder() throws {
        var rng = SeededRNG(seed: 19)
        for _ in 0..<40 {
            var state = Training.initial
            state.sessions = rng.history(rng.int(in: 6...20), every: 12...30).map { var bare = $0; bare.questAwards = nil; return bare }
            let given = try XCTUnwrap(Metrics.awardLatestQuests(state).sessions.first?.questAwards).map(\.questId)
            XCTAssertEqual(given, Metrics.quests.map(\.id).filter(given.contains))
        }
    }

    func testBestsOfOneWorkoutComeInAFixedOrder() throws {
        var rng = SeededRNG(seed: 20)
        for _ in 0..<40 {
            let names = lifts.filter { !LiftDetection.shared.isAssisted($0) }.sorted { _, _ in rng.bool() }
            let kg = Double(rng.int(in: 1...100))
            let sessions = [kg + 5, kg].enumerated().map { i, kg in
                Session(id: "\(i)", splitId: "", name: "", exercises: names.map { Exercise(name: $0, sets: [TrainingSet(kg: kg, reps: 8, rir: 1, done: true)]) }, startedAt: start - Int64(i) * day, finishedAt: start - Int64(i) * day)
            }
            let when = Calendar.current.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(start) / 1000))
            let recap = try XCTUnwrap(MonthRecap.compute(sessions, year: when.year!, month: when.month!, now: start + 90 * day))
            XCTAssertEqual(recap.bests.map(\.now.exercise), names.sorted { $0.localizedCompare($1) == .orderedAscending })
        }
    }

    func testHistoryDatesPickedTheWrongWayRoundFindTheSame() {
        var rng = SeededRNG(seed: 21)
        let sessions = rng.history(40)
        for _ in 0..<200 {
            let (a, b) = (Metrics.dayKey(start + Int64(rng.int(in: 0...60)) * day), Metrics.dayKey(start + Int64(rng.int(in: 0...60)) * day))
            XCTAssertEqual(Metrics.filterHistorySessions(sessions, from: a, to: b), Metrics.filterHistorySessions(sessions, from: b, to: a), "\(a) to \(b)")
        }
    }

    /// A damaged file can hold any number as a date.
    func testNoDatesCanCrashTheMinutes() {
        var rng = SeededRNG(seed: 38)
        for _ in 0..<300 {
            let dates = [Int64.min, -1, 0, start, Int64.max].map { rng.bool() ? $0 : $0 / Int64(rng.int(in: 1...9)) }
            let from = rng.pick(dates), to = rng.pick(dates)
            let minutes = Metrics.sessionMinutes(Session(id: "s", splitId: "", name: "", exercises: [], startedAt: from, finishedAt: to))
            XCTAssertEqual(minutes > 0, to >= from, "\(from) to \(to)")
        }
    }

    func testAWeekStartsOnItsMondayInEveryZone() {
        var rng = SeededRNG(seed: 22)
        for zone in ["America/Sao_Paulo", "Asia/Beirut", "Africa/Cairo", "America/Havana", "America/Santiago", "Asia/Bangkok", "Pacific/Apia", "Australia/Lord_Howe", "UTC"] {
            inZone(zone) {
                let cal = Calendar.current
                for _ in 0..<300 {
                    let ms = Int64(rng.int(in: 1_000_000_000...1_800_000_000)) * 1000
                    let monday = Metrics.weekStart(ms), date = Date(timeIntervalSince1970: Double(monday) / 1000)
                    let input = "\(ms) in \(zone)"
                    XCTAssertEqual(cal.component(.weekday, from: date), 2, input)
                    XCTAssertEqual(cal.startOfDay(for: date), date, input)
                    XCTAssertLessThanOrEqual(monday, ms, input)
                    let next = cal.startOfDay(for: cal.date(byAdding: .day, value: 7, to: date.addingTimeInterval(43_200))!)
                    XCTAssertLessThan(ms, Int64(next.timeIntervalSince1970 * 1000), input)
                    // The quick week count agrees with the calendar.
                    let other = ms + Int64(rng.int(in: -10...10)) * day / 2
                    let session = Session(id: "s", splitId: "", name: "", exercises: [], startedAt: other, finishedAt: other)
                    XCTAssertEqual(!Metrics.weeklySessions([session], at: ms).isEmpty, Metrics.weekStart(other) == monday, "\(other) and \(input)")
                }
            }
        }
    }

    // MARK: - Files

    func testNoNumberInAFileCanCrashTheImport() {
        var rng = SeededRNG(seed: 23)
        for _ in 0..<300 {
            func number() -> String { rng.bool() ? "\(rng.int(in: 1...100))" : rng.text("0123456789", 1...40) + (rng.bool() ? "." + rng.text("0123456789", 1...4) : "") }
            let duration = rng.pick(["", "h", "m", "s"]).isEmpty ? rng.text("0123456789", 1...40) : "\(rng.text("0123456789", 1...25))h \(rng.text("0123456789", 1...25))m"
            let bad = row(number(), number(), duration: duration)
            let result = try? read(csv([bad, row("60", "8", date: "2026-10-15 18:00:00")]))
            XCTAssertNotNil(result, "\(bad)")
            var state = Training.initial
            state.sessions = result?.sessions ?? []
            XCTAssertNoThrow(try validateTraining(state), "\(bad)")
        }
    }

    func testEveryLineEndingReadsTheSame() throws {
        var rng = SeededRNG(seed: 24)
        for _ in 0..<60 {
            let rows = (0..<rng.int(in: 1...6)).map { _ in row("\(rng.int(in: 1...100))", "\(rng.int(in: 1...20))", lift: rng.pick(lifts)) }
            let plain = CsvImport.readCsv(csv(rows))
            XCTAssertEqual(plain.count, rows.count + 1)
            for line in ["\r\n", "\r"] { XCTAssertEqual(CsvImport.readCsv(csv(rows, line: line)), plain) }
        }
    }

    func testACsvDateIsTheWesternDateOnThisPhonesClock() {
        var rng = SeededRNG(seed: 26)
        for name in ["Asia/Bangkok", "America/New_York", "UTC"] {
            let zone = TimeZone(identifier: name)!
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            for _ in 0..<200 {
                let date = Date(timeIntervalSince1970: Double(rng.int(in: 10_000_000...30_000_000)) * 60)
                // The hour clocks skip or repeat has no single answer.
                guard zone.secondsFromGMT(for: date - 7200) == zone.secondsFromGMT(for: date + 7200) else { continue }
                let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][c.month! - 1]
                for text in [String(format: "%04d-%02d-%02d %02d:%02d:00", c.year!, c.month!, c.day!, c.hour!, c.minute!), "\(c.day!) \(month) \(c.year!), \(String(format: "%02d:%02d", c.hour!, c.minute!))"] {
                    XCTAssertEqual(CsvImport.parseTime(text, timeZone: zone), Int64(date.timeIntervalSince1970 * 1000), "\(text) in \(name)")
                }
            }
        }
    }

    func testSplitsWithOneNameNeverStopAnImport() throws {
        var rng = SeededRNG(seed: 27)
        for _ in 0..<50 {
            var mine = Training.initial
            mine.splits = (0..<rng.int(in: 1...5)).map { Split(id: "\($0)", name: rng.pick(["Push", "push ", "PUSH"])) }
            XCTAssertEqual(try read(csv([row("60", "8")]), into: mine).sessions.first?.splitId, "0", "\(mine.splits.map(\.name))")
        }
    }

    func testALongFileSaysHowManyWorkoutsWereCut() throws {
        var rng = SeededRNG(seed: 28)
        for _ in 0..<20 {
            let counts = (0..<rng.int(in: 1...4)).map { _ in rng.int(in: (Limits.sets - 2)...(Limits.sets + 2)) }
            let rows = counts.enumerated().flatMap { i, n in Array(repeating: row("60", "8", date: "2026-10-1\(i) 18:00:00"), count: n) }
            let result = try read(csv(rows))
            XCTAssertEqual(result.capped, counts.filter { $0 > Limits.sets }.count, "\(counts)")
            XCTAssertEqual(result.sets, counts.map { min($0, Limits.sets) }.reduce(0, +), "\(counts)")
        }
    }

    /// Every exercise Track knows, each in a few spellings.
    func testEverySpellingIsOneExercise() {
        var rng = SeededRNG(seed: 29)
        let ld = LiftDetection.shared
        let known = CsvImport.nameMatcher(library: ld.exerciseNames)
        for name in ld.exerciseNames {
            let other = rng.spelling(of: name)
            let session = Session(id: "s", splitId: "", name: "", exercises: [name, other].map { rng.exercise($0, sets: 1) }, startedAt: start, finishedAt: start)
            XCTAssertEqual(CsvImport.nameImported([session], to: [:])[0].exercises.count, 1, "\(name) and \(other)")
            XCTAssertEqual(Metrics.personalRecords([session]).count, 1, "\(name) and \(other)")
            XCTAssertEqual(known(other), name)
            XCTAssertEqual(ld.choiceFor(other, choices: [name.lowercased(): "Chest"]), "Chest", "\(name) and \(other)")
        }
    }

    /// Words in another order fit two library names equally well: the same one must win on every launch.
    func testANameThatFitsTwoExercisesAlwaysGetsTheFirst() {
        let ld = LiftDetection.shared, known = CsvImport.nameMatcher(library: ld.exerciseNames)
        func words(_ name: String) -> Set<Substring> { Set(ld.matchKey(name).split(separator: " ")) }
        let sameWords = Dictionary(grouping: ld.exerciseNames, by: words)
        for names in sameWords.values where names.count > 1 {
            for name in names {
                let mixed = name.split(separator: " ").reversed().joined(separator: " ")
                guard let got = known(mixed), names.contains(got), ld.exerciseKey(mixed) != ld.exerciseKey(got) else { continue }
                XCTAssertEqual(got, names[0], mixed)
            }
        }
    }

    func testImportedNamesComeMostSetsFirstThenByName() throws {
        var rng = SeededRNG(seed: 34)
        for _ in 0..<40 {
            let rows = (0..<12).map { _ in row("60", "8", lift: rng.pick(lifts)) }
            let names = try read(csv(rows)).names
            XCTAssertEqual(names.map(\.name), names.sorted { ($1.sets, $0.name) < ($0.sets, $1.name) }.map(\.name))
        }
    }

    // MARK: - Shared splits and backups

    func testASharedSplitOfAnySizeTheAppAllowsComesBack() throws {
        var rng = SeededRNG(seed: 30)
        for size in [1, 2, 20, 21, Limits.sets - 1, Limits.sets] {
            for exercises in [1, Limits.exercises] {
                let split = Split(name: "Push", exercises: (0..<exercises).map { _ in rng.exercise(rng.pick(lifts), sets: size) })
                let back = try Backup.parseSharedSplit(Backup.encodeSplit(split))
                XCTAssertEqual(back.exercises.map(\.name), split.exercises.map(\.name))
                XCTAssertEqual(back.exercises.map { $0.sets.map(\.side) }, split.exercises.map { $0.sets.map(\.side) }, "\(size) sets")
            }
        }
        XCTAssertThrowsError(try Backup.parseSharedSplit("Track Split: A\n- Bench press · \(Limits.sets + 1)"))
        let many = Array(repeating: "- Bench press · 1", count: Limits.exercises + 1).joined(separator: "\n")
        XCTAssertThrowsError(try Backup.parseSharedSplit("Track Split: A\n\(many)"))
    }

    /// Every exercise Track knows, written by hand without a side.
    func testAHandWrittenSplitGivesOneSidedLiftsBothSides() throws {
        for name in LiftDetection.shared.exerciseNames {
            let ex = try XCTUnwrap(Backup.parseSharedSplit("Track Split: A\n- \(name) · 2").exercises.first)
            XCTAssertEqual(ex.sets.map(\.side), Sets.isOneSidedName(name) ? [.left, .right, .left, .right] : [nil, nil], name)
        }
    }

    func testABackupMissingAPartIsRefusedNeverHalfRead() throws {
        var rng = SeededRNG(seed: 31)
        var state = Training.initial
        state.splits = [Split(name: "Push", exercises: [rng.exercise(lifts[0], sets: 1)])]
        state.sessions = rng.history(2)
        let whole = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        for key in ["splits", "sessions", "settings"] {
            // Without its history it is the app's own live file, which may be read.
            for wrong in (key == "sessions" ? ["x", 7] : [nil, "x", 7]) as [Any?] {
                var broken = whole
                broken[key] = wrong
                XCTAssertThrowsError(try Backup.parse(JSONSerialization.data(withJSONObject: broken)), "\(key) = \(wrong ?? "missing")")
            }
        }
    }

    func testAddingABackupKeepsMineAndASecondTimeAddsNothing() throws {
        var rng = SeededRNG(seed: 32)
        for _ in 0..<40 {
            func training(_ id: String) -> Training {
                var t = Training.initial
                t.sessions = rng.history(rng.int(in: 0...5)).map { var s = $0; s.id = id + s.id; s.startedAt += rng.bool() ? 0 : minute; return s }
                t.splits = (0..<rng.int(in: 0...3)).map { Split(id: "\(id)\($0)", name: "Day \(rng.int(in: 0...4)) \($0)") }
                let names = lifts.filter { _ in rng.bool() }
                t.settings.notes = Dictionary(uniqueKeysWithValues: names.map { (rng.bool() ? LiftDetection.shared.exerciseKey($0) : $0.lowercased(), id) })
                return t
            }
            let mine = training("a"), theirs = training("b")
            let once = try Backup.addFromBackup(here: mine, backup: theirs)
            for s in mine.sessions { XCTAssertEqual(once.sessions.first { $0.id == s.id }?.exercises, s.exercises) }
            XCTAssertEqual(Array(once.splits.prefix(mine.splits.count)), mine.splits)
            for (name, note) in mine.settings.notes ?? [:] { XCTAssertEqual(once.settings.notes?[name], note) }
            let keys = (once.settings.notes ?? [:]).keys.map(LiftDetection.shared.exerciseKey)
            XCTAssertEqual(Set(keys).count, keys.count, "Two notes for one exercise: \(once.settings.notes ?? [:])")
            XCTAssertEqual(try Backup.addFromBackup(here: once, backup: theirs), once)
        }
    }

    func testTheBackupFolderNeverLosesTheNewestOrTheBiggestCopy() throws {
        var rng = SeededRNG(seed: 33)
        for run in 0..<6 {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("prune-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            func sizes() throws -> [Int] {
                try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0).count }
            }
            var clock = 0, biggest = 0
            for i in 0..<25 {
                // Now and then the clock is set back, at times to before every copy there is.
                clock += rng.rarely(8) ? -rng.int(in: 1...20_000) : rng.int(in: 1...900)
                let data = Data(repeating: UInt8(i), count: rng.int(in: 1...60))
                try BackupFolder.save(data, in: folder, now: Date(timeIntervalSince1970: 1_790_000_000 + Double(clock * 60 + i)))
                biggest = max(biggest, data.count)
                let kept = try sizes()
                XCTAssertTrue(kept.contains(biggest), "Run \(run), save \(i): the biggest copy is gone")
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).contains { try Data(contentsOf: $0) == data }, "Run \(run), save \(i): the new copy is gone")
                XCTAssertGreaterThanOrEqual(kept.count, min(i + 1, BackupFolder.keep), "Run \(run), save \(i)")
            }
        }
    }
}

/// Rules nobody wrote down but the app leans on.
final class InvariantTests: XCTestCase {
    /// A state that breaks a rule is set aside at the next launch and the app opens empty,
    /// so no order of taps may ever make one.
    func testNoOrderOfTapsMakesDataTheAppRefuses() throws {
        var rng = SeededRNG(seed: 50)
        let names = lifts + ["Single-leg press", "One-arm cable curl", "My own lift"]
        for run in 0..<150 {
            var state = Training.initial
            state.splits = [Split(id: "sp", name: "Push", exercises: names.prefix(4).map { Sets.withSets(Sets.newExercise($0)) })]
            var now = start, log: [String] = []
            for step in 0..<40 {
                now += Int64(rng.int(in: -20...90)) * minute
                let before = state
                func change(_ what: String, _ update: (Exercise) -> Exercise) {
                    guard let active = state.active, !active.exercises.isEmpty else { return }
                    let ex = rng.pick(active.exercises)
                    log.append("\(what) \(ex.name)")
                    state = TrainingEngine.updateActiveExercise(state, exerciseId: ex.id, update)
                }
                switch rng.int(in: 0...12) {
                case 0:
                    log.append("start")
                    let repeated = state.sessions.isEmpty ? nil : rng.pick(state.sessions)
                    let split = rng.bool() ? state.splits[0] : repeated.map { Split(id: $0.splitId, name: $0.name, exercises: $0.exercises) }
                    if let split { state = (try? TrainingEngine.startSession(state, split: split, now: now, carryOverProvided: split.id != "sp" || rng.bool())) ?? state }
                case 1...4:
                    let all = rng.rarely(3)
                    change(all ? "tick all of" : "tick") { ex in
                        var c = ex
                        for i in c.sets.indices where all || rng.bool() {
                            c.sets[i].kg = Double(rng.int(in: 0...100)); c.sets[i].reps = rng.int(in: 1...15)
                            c.sets[i] = (try? TrainingEngine.toggleDone(c.sets[i])) ?? c.sets[i]
                        }
                        return c
                    }
                case 5: change("add set to") { var c = $0; c.sets = Sets.addSet(c); return c }
                case 6: change("change sides of", Sets.cycleSides)
                case 7, 8:
                    guard let active = state.active, !active.exercises.isEmpty else { break }
                    let ex = rng.pick(active.exercises), name = rng.pick(names), kept = newId()
                    log.append("swap \(ex.name) for \(name)")
                    let swapped = try TrainingEngine.swapActiveExercise(state, id: ex.id, name: name, was: rng.bool() ? ex.name : nil, keptId: kept)
                    if rng.bool() {
                        log.append("undo it")
                        let back = try XCTUnwrap(TrainingEngine.unswapActiveExercise(swapped, sessionId: active.id, before: ex, keptId: kept))
                        XCTAssertEqual(back, state, "Undo changed something: \(log)")
                        state = back
                    } else { state = swapped }
                case 9:
                    guard let active = state.active, let ex = active.exercises.last else { break }
                    log.append("remove \(ex.name)")
                    state.active?.exercises.removeLast()
                    if rng.bool() {
                        log.append("undo it")
                        state = try XCTUnwrap(TrainingEngine.restoreActiveExercise(state, sessionId: active.id, exercise: ex, at: active.exercises.count - 1))
                        XCTAssertEqual(state, before, "\(log)")
                    }
                case 10, 11:
                    log.append("finish")
                    guard let done = try? TrainingEngine.finishSession(state, now: now) else { break }
                    var next = done
                    next.active = state.active
                    next = TrainingEngine.syncRoutine(next)
                    next.active = nil
                    state = Metrics.awardLatestQuests(next)
                default:
                    guard !state.sessions.isEmpty else { break }
                    let session = rng.pick(state.sessions)
                    if rng.bool() {
                        log.append("delete \(session.id)")
                        state.sessions = Metrics.removeHistorySession(state.sessions, id: session.id).sessions
                    } else {
                        log.append("repeat a set in \(session.id)")
                        state.sessions = Metrics.editHistorySession(state.sessions, id: session.id, exercises: session.exercises.map {
                            var c = $0; c.sets = Sets.repeatLastGroup(c); return c
                        }).sessions
                    }
                }
                state = TrainingEngine.stampLogged(state, after: before, now: now)
                let input = "Run \(run), step \(step): \(log.suffix(6))"
                do { try validateTraining(state) } catch { return XCTFail("\(error.localizedDescription) \(input)") }
                XCTAssertEqual(try JSONDecoder().decode(Training.self, from: JSONEncoder().encode(state)), state, input)
                for ex in (state.active?.exercises ?? []) + state.splits[0].exercises where Sets.usesSides(ex) {
                    guard Sets.setGroups(ex.sets).allSatisfy({ $0.count == 2 }) else { return XCTFail("\(ex.name) has a side without its other: \(Sets.setLabels(ex.sets)). \(input)") }
                }
                let awards = state.sessions.flatMap { ($0.questAwards ?? []).map(\.questId) }
                XCTAssertEqual(Set(awards).count, awards.count, "A badge given twice. \(input)")
            }
        }
    }

    func testSetGroupsLoseNothing() {
        // Every list of up to eight sets, each plain, left or right.
        let sides: [Side?] = [nil, .left, .right]
        for count in 0...8 {
            for code in 0..<Int(pow(3, Double(count))) {
                var rest = code
                let sets = (0..<count).map { i -> TrainingSet in defer { rest /= 3 }; return TrainingSet(id: "\(i)", side: sides[rest % 3]) }
                let groups = Sets.setGroups(sets)
                let ok = groups.flatMap { $0 } == sets && groups.allSatisfy { $0.count == 1 || ($0.count == 2 && $0[0].side == $0[1].side?.other) }
                    && Sets.setLabels(sets).count == count && Sets.addSet(Exercise(name: "", sets: sets)).starts(with: sets)
                if !ok { XCTFail("\(sets.map { $0.side?.rawValue ?? "plain" })") }
            }
        }
    }

    func testXpAddsUp() {
        var spent = 0, level = 1
        for total in 0...20_000 {
            if total - spent == Metrics.levelRequirement(level) { spent += Metrics.levelRequirement(level); level += 1 }
            let p = Metrics.experienceProgress(total)
            if p.level != level || p.current != total - spent || p.required != Metrics.levelRequirement(level) { return XCTFail("\(total) XP: \(p)") }
        }
        var rng = SeededRNG(seed: 51)
        for _ in 0..<100 {
            let sessions = rng.history(rng.int(in: 1...10), every: 1...6).map { var bare = $0; bare.xpEarned = nil; bare.questAwards = nil; return bare }
            let perDay = Dictionary(grouping: Metrics.progression(sessions).rewards) { r in Metrics.dayKey(sessions.first { $0.id == r.sessionId }!.finishedAt!) }
            for (day, rewards) in perDay { XCTAssertLessThanOrEqual(rewards.reduce(0) { $0 + $1.training }, Metrics.dailyXPCap, day) }
        }
    }

    /// What a box shows is read back as the same number: a sample of every weight that can be typed.
    func testAShownWeightReadsBackAsItself() {
        var rng = SeededRNG(seed: 52)
        for _ in 0..<3000 {
            let unit = rng.pick([WeightUnit.kg, .lb]), hundredths = rng.int(in: 0...500_000)
            checkShown(hundredths, unit)
        }
    }

    func checkShown(_ hundredths: Int, _ unit: WeightUnit) {
        let typed = "\(hundredths / 100).\(String(format: "%02d", hundredths % 100))"
        guard let kg = Format.weightInKg(typed, unit: unit) else { return XCTFail("\(typed) \(unit) not read") }
        let shown = Format.displayWeight(kg, unit: unit)
        if Double(shown) != Double(typed) || Format.weightInKg(shown, unit: unit) != kg { XCTFail("\(typed) \(unit) shown as \(shown)") }
    }

    /// The weight under "For Strong" must be enough for Strong, also as it is written on the page.
    func testDoingWhatTheNextRankAsksReachesIt() throws {
        var rng = SeededRNG(seed: 53)
        let names = LiftDetection.shared.exerciseNames.filter { LiftDetection.shared.rankingFor($0) != nil }
        for _ in 0..<4000 {
            let name = rng.pick(names), bodyweight = Double(rng.int(in: 40...300)) / 2 + 20, side: Side? = rng.bool() ? .left : nil
            func ranks(_ kg: Double, _ reps: Int) -> [MuscleRank] {
                MuscleRanks.compute([Session(id: "s", splitId: "", name: "", exercises: [Exercise(name: name, sets: [TrainingSet(kg: kg, reps: reps, rir: 0, done: true, side: side)])], startedAt: start, finishedAt: start)], bodyweightKg: bodyweight)
            }
            let kg = Double(rng.int(in: 0...400)) / 2, reps = rng.int(in: 1...15)
            for now in ranks(kg, reps) {
                guard now.progress >= 0, now.progress <= 1 else { return XCTFail("\(name) \(kg) kg × \(reps): \(now)") }
                guard let next = now.next, let kind = now.best?.kind else { continue }
                var asked = [next.kg]
                for unit in [WeightUnit.kg, .lb] {
                    let text = Format.liftWeight(next.kg, kind: kind, unit: unit, target: true)
                    asked.append(Format.weightInKg(text.filter { $0.isNumber || $0 == "." }, unit: unit) ?? 0)
                }
                for kg in asked {
                    let then = ranks(kg, next.reps).first { $0.muscle == now.muscle }
                    XCTAssertGreaterThan(then?.rank ?? -1, now.rank, "\(name), \(bodyweight) kg body: \(kg) kg × \(next.reps) asked for after \(now.best!)")
                }
            }
        }
    }

    func testHistoryCutInPartsIsTheWholeHistory() throws {
        var rng = SeededRNG(seed: 54)
        for _ in 0..<200 {
            let texts = (0..<rng.int(in: 0...12)).map { _ in rng.text("a,[]{}\"\\é💪\n", 0...9) }
            let list = try JSONEncoder().encode(texts.map { ["name": $0] })
            for count in [1, 2, 7, 40] {
                let parts = try XCTUnwrap(HistoryReader.parts(of: list, count: count), "\(texts)")
                XCTAssertEqual(try parts.flatMap { try JSONDecoder().decode([[String: String]].self, from: $0) }.map { $0["name"] }, texts, "In \(count): \(texts)")
            }
        }
    }

    func testTextWithAnySignSurvivesACsvFile() {
        var rng = SeededRNG(seed: 25)
        for _ in 0..<300 {
            let width = rng.int(in: 2...5)
            let rows = [["title"] + (1..<width).map { "c\($0)" }] + (0..<rng.int(in: 1...5)).map { _ in ["x"] + (1..<width).map { _ in rng.text("ab,;\"\n é💪", 0...8) } }
            let text = rows.map { $0.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }.joined(separator: ",") }.joined(separator: "\n")
            XCTAssertEqual(CsvImport.readCsv(text), rows, text)
        }
    }

    func testEveryExerciseIsFoundFirstByItsOwnName() {
        let names = LiftDetection.shared.exerciseNames
        XCTAssertEqual(Set(names.map(LiftDetection.shared.exerciseKey)).count, names.count, "Two exercises share a key")
        for name in names {
            let key = LiftDetection.shared.nameKey(name)
            XCTAssertEqual(LiftDetection.shared.nameKey(key), key)
            let found = ExerciseSearch.match(name: name, input: name)
            XCTAssertTrue(found?.strong == true && found?.score == 0, name)
        }
    }

    func testANewSplitNameIsAlwaysFreeAndFits() {
        var rng = SeededRNG(seed: 55)
        for _ in 0..<60 {
            let base = "a" + rng.text("aé ", 0...120)
            var splits: [Split] = []
            for _ in 0..<12 {
                let name = Backup.uniqueSplitName(rng.bool() ? base : base.uppercased(), existing: splits)
                XCTAssertNil(TrainingEngine.splitNameTaken(splits, name: name), name)
                XCTAssertLessThanOrEqual(name.count, Limits.name)
                splits.append(Split(name: name))
            }
        }
    }
}
