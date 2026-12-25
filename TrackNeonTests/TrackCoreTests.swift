import QuartzCore
import UIKit
import XCTest
@testable import TrackNeon

final class TrackCoreTests: XCTestCase {
    func testOneSidedPairCountsAsOneSet() {
        let sets = [
            TrainingSet(kg: 20, reps: 10, rir: 2, done: true, side: .left),
            TrainingSet(kg: 20, reps: 10, rir: 2, done: true, side: .right),
            TrainingSet(kg: 20, reps: 10, rir: 2, done: true, side: .left),
            TrainingSet(kg: 20, reps: 10, rir: 2, done: false, side: .right),
        ]
        XCTAssertEqual(Sets.setCount(sets), 2)
        XCTAssertEqual(Sets.doneCount(sets), 1)
        XCTAssertEqual(Sets.setLabels(sets), ["1L", "1R", "2L", "2R"])
    }

    func testCycleSidesPreservesDoneSets() {
        var ex = Exercise(name: "Dumbbell curl", sets: [TrainingSet(kg: 12, reps: 10, rir: 2, done: true)])
        ex = Sets.cycleSides(ex) // both -> left first
        XCTAssertEqual(ex.sets.count, 2)
        XCTAssertEqual(Sets.sidesMode(ex), .left)
        ex = Sets.cycleSides(ex) // left -> right first
        XCTAssertEqual(Sets.sidesMode(ex), .right)
        ex = Sets.cycleSides(ex) // right -> both
        XCTAssertEqual(Sets.sidesMode(ex), .both)
        XCTAssertEqual(ex.sets.count, 1)
        XCTAssertTrue(ex.sets[0].done)
    }

    func testSuggestedSetsProgressionAndAutoAdjust() {
        let lastRep = TrainingSet(kg: 80, reps: 10, rir: 0, done: true)
        let t1 = SuggestedSets.suggestedSet(last: lastRep, step: 2.5, repGoal: 12)
        XCTAssertEqual(t1?.kg, 80)
        XCTAssertEqual(t1?.reps, 11)

        let lastTop = TrainingSet(kg: 80, reps: 12, rir: 0, done: true)
        let t2 = SuggestedSets.suggestedSet(last: lastTop, step: 2.5, repGoal: 12)
        XCTAssertEqual(t2?.kg, 82.5)
        XCTAssertEqual(t2?.reps, 8)

        let customGoal = TrainingSet(kg: 60, reps: 8, rir: 1, done: true)
        let t3 = SuggestedSets.suggestedSet(last: customGoal, step: 2.5, repGoal: 8)
        XCTAssertEqual(t3?.kg, 62.5)
        XCTAssertEqual(t3?.reps, 4)

        // In-session Auto-increase: Set 1 hits rep goal (10) today -> Set 2 immediately bumps +step
        let exHit = Exercise(name: "Machine chest fly", sets: [
            TrainingSet(kg: 41, reps: 10, rir: 2, done: true),
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
        ])
        let step = SuggestedSets.weightStep(sessions: [], name: exHit.name, unit: .kg, currentKg: 41)
        XCTAssertEqual(step, 5.0)
        let nextTarget = SuggestedSets.targetForSet(exercise: exHit, index: 1, lastSessionSet: nil, step: step, repGoal: 10, adapt: true)
        XCTAssertEqual(nextTarget?.kg, 46)
        XCTAssertEqual(nextTarget?.reps, 6)
        XCTAssertEqual(nextTarget?.rule, .weight)

        // In-session Auto back-off with ZERO history: Set 1 rough (0 RIR < 10 reps) -> Set 2 drops -step
        let exRough = Exercise(name: "Machine chest fly", sets: [
            TrainingSet(kg: 41, reps: 7, rir: 0, done: true),
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
        ])
        let backoffTarget = SuggestedSets.targetForSet(exercise: exRough, index: 1, lastSessionSet: nil, step: 5.0, repGoal: 10, adapt: true)
        XCTAssertEqual(backoffTarget?.kg, 36)
        XCTAssertEqual(backoffTarget?.rule, .backoff)

        // Nothing left (0 RIR) without Auto back-off -> the same reps again, with weight or without; reps left -> +1
        func nextToday(kg: Double, reps: Int, rir: Int) -> SuggestedSets.Target? {
            let ex = Exercise(name: "Pull-up", sets: [
                TrainingSet(kg: kg, reps: reps, rir: rir, done: true),
                TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
            ])
            return SuggestedSets.targetForSet(exercise: ex, index: 1, lastSessionSet: nil, step: 2.5, repGoal: 12, bodyOnly: kg == 0)
        }
        for (kg, reps) in [(80.0, 9), (0, 9), (0, 14)] {
            let empty = nextToday(kg: kg, reps: reps, rir: 0)
            XCTAssertEqual(empty?.kg, kg)
            XCTAssertEqual(empty?.reps, reps, "\(kg) kg × \(reps) with nothing left")
            XCTAssertEqual(empty?.rule, .same)
            XCTAssertEqual(nextToday(kg: kg, reps: reps, rir: 1)?.reps, reps + 1, "\(kg) kg × \(reps) with 1 left")
        }
        XCTAssertEqual(nextToday(kg: 80, reps: 12, rir: 0)?.kg, 82.5, "Reaching the goal still adds weight")

        // Unilateral L/R: 1L done -> 1R matches 1L; both 1L & 1R hit goal -> 2L bumps +step
        let exSides = Exercise(name: "Machine Bicep Curl", sets: [
            TrainingSet(kg: 46, reps: 10, rir: 2, done: true, side: .left),
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false, side: .right),
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false, side: .left),
        ])
        let r1 = SuggestedSets.targetForSet(exercise: exSides, index: 1, lastSessionSet: nil, step: 5.0, repGoal: 10, adapt: true)
        XCTAssertEqual(r1?.kg, 46)
        XCTAssertEqual(r1?.reps, 10)
        XCTAssertEqual(r1?.rule, .matchSide)

        var exSidesDone = exSides
        exSidesDone.sets[1] = TrainingSet(kg: 46, reps: 10, rir: 2, done: true, side: .right)
        let l2 = SuggestedSets.targetForSet(exercise: exSidesDone, index: 2, lastSessionSet: nil, step: 5.0, repGoal: 10, adapt: true)
        XCTAssertEqual(l2?.kg, 51)
        XCTAssertEqual(l2?.reps, 6)
        XCTAssertEqual(l2?.rule, .weight)

        // One-off setup/cuff switch (37.5 -> 17.5 -> 15, plus stray 14) must NOT poison Keenan flap step to 1 kg
        let oldSession = Session(
            id: "old1", splitId: "sp1", name: "FBEOD",
            exercises: [Exercise(name: "Frontal-plane Keenan flap", sets: [
                TrainingSet(kg: 37.5, reps: 8, rir: 1, done: true),
                TrainingSet(kg: 17.5, reps: 7, rir: 0, done: true),
                TrainingSet(kg: 14, reps: 8, rir: 1, done: true),
                TrainingSet(kg: 15, reps: 7, rir: 0, done: true),
            ])],
            startedAt: 1000, finishedAt: 2000
        )
        let keenanStep = SuggestedSets.weightStep(sessions: [oldSession], name: "Frontal-plane Keenan flap", unit: .kg, currentKg: 15)
        XCTAssertEqual(keenanStep, 2.5)
    }

    func testLiftDetectionAndMuscleRanks() {
        let ld = LiftDetection.shared
        XCTAssertGreaterThan(ld.lifts.count, 10)
        XCTAssertGreaterThan(ld.exerciseNames.count, 500)
        XCTAssertEqual(ld.musclesFor("Bench Press"), ["Chest"])

        let now = nowMs()
        let session = Session(
            id: "s1", splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 100, reps: 5, rir: 1, done: true)])],
            startedAt: now - 3600_000, finishedAt: now
        )
        let ranks = MuscleRanks.compute([session], bodyweightKg: 75)
        let chest = ranks.first { $0.muscle == "Chest" }
        XCTAssertNotNil(chest?.best)
        XCTAssertGreaterThanOrEqual(chest?.rank ?? 0, 2)
    }

    func testWorkoutRanksSayWhatTheWorkoutDid() throws {
        func workout(_ id: String, _ lifts: [(name: String, kg: Double, reps: Int)], at: Int64) -> Session {
            Session(id: id, splitId: "sp", name: "Day", exercises: lifts.map {
                Exercise(name: $0.name, sets: [TrainingSet(kg: $0.kg, reps: $0.reps, rir: 1, done: true)])
            }, startedAt: at - 1, finishedAt: at)
        }
        func said(_ lifts: [(name: String, kg: Double, reps: Int)], after earlier: [(name: String, kg: Double, reps: Int)] = [], bodyweight: Double? = 80) throws -> String {
            let now = workout("now", lifts, at: 20)
            // A later workout must not count as something held before
            let all = [workout("later", [("Bench press", 200, 8)], at: 30), now, workout("before", earlier, at: 10)]
            let ranks = try XCTUnwrap(MuscleRanks.workoutRanks(now, sessions: all, bodyweightKg: bodyweight))
            let title = ranks.title + (ranks.rise?.after.map { " \(MuscleRanks.ranks[$0])" } ?? "")
            for word in ranks.line where word.rank != nil {
                XCTAssertEqual(word.text, MuscleRanks.ranks[word.rank!])
            }
            return "\(title) | \(ranks.line.map(\.text).joined())"
        }
        let push: [(name: String, kg: Double, reps: Int)] = [("Bench press", 85, 8), ("Overhead press", 50, 8), ("Barbell curl", 32.5, 10)]

        XCTAssertEqual(try said(push, after: push), "Chest, shoulders, arms | Solid")
        XCTAssertEqual(try said([("Barbell row", 100, 8)], after: push + [("Barbell row", 60, 8)]), "Back is Strong | Up from Solid")
        XCTAssertEqual(try said([("Overhead press", 65, 8)], after: push), "Shoulders are Strong | Up from Solid")
        XCTAssertEqual(try said([("Barbell row", 100, 8)], after: push), "Back is Strong | First time ranked")
        XCTAssertEqual(try said(push + [("Barbell row", 100, 8)], after: [("Back squat", 60, 8), ("Bench press", 85, 8)]), "3 new ranks | Back Strong, shoulders Solid, arms Solid")
        XCTAssertEqual(try said([("Bench press", 85, 8)]), "Your first rank | Solid")
        XCTAssertEqual(try said(push + [("Back squat", 60, 8)]), "Your first ranks | Solid and Novice")
        XCTAssertEqual(try said(push, bodyweight: nil), "Unlock your ranks | Add your bodyweight")
        XCTAssertEqual(try said([("Plank", 0, 1)], after: push), "Core | Unranked")
        let full: [(name: String, kg: Double, reps: Int)] = push + [("Back squat", 60, 8), ("Barbell row", 100, 8)]
        XCTAssertEqual(try said(full, after: full), "Trained today | Strong, Solid and Novice")

        XCTAssertNil(MuscleRanks.workoutRanks(workout("now", [("Mystery thing", 20, 8)], at: 20), sessions: [], bodyweightKg: 80))
        var untouched = workout("now", push, at: 20)
        untouched.exercises[0].sets[0].done = false
        XCTAssertEqual(MuscleRanks.workoutRanks(untouched, sessions: [], bodyweightKg: 80)?.muscles.map(\.name), ["Shoulders", "Arms"], "An exercise without a done set was not trained")
    }

    func testWeightedCoreRanksFromOneRepAndHoldsNeverDo() throws {
        let ld = LiftDetection.shared
        func core(_ name: String, kg: Double?, reps: Int, choices: [String: String] = [:]) throws -> MuscleRank {
            let done = Session(id: "s_core", splitId: "sp", name: "Core", exercises: [
                Exercise(name: name, sets: [TrainingSet(kg: kg, reps: reps, rir: 0, done: true)]),
            ], startedAt: 1, finishedAt: 2)
            return try XCTUnwrap(MuscleRanks.compute([done], bodyweightKg: 80, choices: choices).first { $0.muscle == "Core" })
        }

        for name in ["Cable crunch", "Kneeling cable crunch", "Machine crunch", "Machine abdominal crunch", "Machine rotary torso",
                     "Dumbbell side bend", "Cable side bend", "Cable woodchop", "Weighted sit-up", "Decline sit-up",
                     "Weighted hanging leg raise", "Plate Russian twist", "Kettlebell windmill", "Kettlebell Turkish get-up"] {
            XCTAssertEqual(ld.musclesFor(name), ["Core"], name)
            for reps in [1, 8, 30] {
                XCTAssertNotNil(try core(name, kg: 20, reps: reps).best, "\(name) × \(reps)")
            }
            XCTAssertNil(try core(name, kg: 0, reps: 10).best, "\(name) without weight must not rank")
        }

        // Timed work stays out even with weight on it, and so does a bar that only rolls
        for name in ["Weighted plank", "Side plank", "Hollow hold", "L-sit", "Pallof press", "Dead bug", "Barbell rollout"] {
            XCTAssertTrue(ld.detectLift(name) != .unknown, name)
            XCTAssertNil(try core(name, kg: 20, reps: 10).best, name)
        }

        // A long set counts as 8 reps, shows its real reps, and aims for 8
        let eight = try core("Cable crunch", kg: 40, reps: 8)
        let twenty = try core("Cable crunch", kg: 40, reps: 20)
        XCTAssertEqual(twenty.rank, eight.rank)
        XCTAssertEqual(twenty.progress, eight.progress)
        XCTAssertEqual(twenty.best?.reps, 20)
        let next = try XCTUnwrap(twenty.next)
        XCTAssertEqual(next.reps, 8)
        XCTAssertEqual(try core("Cable crunch", kg: next.kg, reps: next.reps).rank, twenty.rank + 1, "The next weight must reach the next rank")
        XCTAssertNil(MuscleRanks.unrankedHint(twenty))
        XCTAssertEqual(MuscleRanks.unrankedHint(try core("Plank", kg: 0, reps: 1)), "Log a cable crunch")

        // An exercise moved to Core by hand is measured on the cable crunch, and still needs weight
        let byHand = [ld.exerciseKey("Mystery ab thing"): "Core"]
        XCTAssertNotNil(try core("Mystery ab thing", kg: 40, reps: 15, choices: byHand).best)
        XCTAssertNil(try core("Mystery ab thing", kg: 0, reps: 15, choices: byHand).best)

    }

    func testLongSetsRankAsTheMostRepsThatCount() throws {
        func rank(_ name: String, _ muscle: String, kg: Double, reps: Int) throws -> MuscleRank {
            let done = Session(id: "s_long", splitId: "sp", name: "Long", exercises: [
                Exercise(name: name, sets: [TrainingSet(kg: kg, reps: reps, rir: 0, done: true)]),
            ], startedAt: 1, finishedAt: 2)
            return try XCTUnwrap(MuscleRanks.compute([done], bodyweightKg: 80).first { $0.muscle == muscle })
        }
        for (name, muscle, kg, most) in [("Bench press", "Chest", 60.0, 8), ("Pull-up", "Back", 0, 12)] {
            let capped = try rank(name, muscle, kg: kg, reps: most)
            let long = try rank(name, muscle, kg: kg, reps: most + 7)
            XCTAssertEqual(long.best?.reps, most + 7, name)
            XCTAssertEqual(long.rank, capped.rank, name)
            XCTAssertEqual(long.progress, capped.progress, name)
            XCTAssertEqual(long.next?.reps, most, name)
            XCTAssertLessThan(try rank(name, muscle, kg: kg, reps: most - 1).progress, capped.progress, name)
        }
    }

    func testSamePointIsOnePeriodEarlier() {
        func at(_ month: Int, _ day: Int) -> Int64 {
            Int64(Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 18))!.timeIntervalSince1970 * 1000)
        }
        XCTAssertEqual(Metrics.samePoint(before: at(4, 10), .day), at(4, 9))
        XCTAssertEqual(Metrics.samePoint(before: at(4, 10), .weekOfYear), at(4, 3))
        XCTAssertEqual(Metrics.samePoint(before: at(3, 31), .month), at(2, 28), "A shorter month ends on its last day")
    }

    func testDailyXPCapAndLevelProgression() {
        let now = nowMs()
        let sets = (0..<20).map { _ in TrainingSet(kg: 60, reps: 10, rir: 2, done: true) }
        let s = Session(id: "s1", splitId: "sp1", name: "Full", exercises: [Exercise(name: "Bench press", sets: sets)], startedAt: now - 1800_000, finishedAt: now)
        let prog = Metrics.progression([s])
        XCTAssertEqual(prog.rewards.first?.training, Metrics.dailyXPCap) // 20 + 12*5 = 80
        XCTAssertEqual(Metrics.levelRequirement(1), 100)
        XCTAssertEqual(Metrics.levelRequirement(10), 300)
    }

    func testSwapAndUnswapPreservesDoneSets() throws {
        let split = Split(id: "sp1", name: "Push", exercises: [
            Exercise(id: "ex1", name: "Bench press", sets: [
                TrainingSet(id: "t1", kg: 80, reps: 8, rir: 2, done: true),
                TrainingSet(id: "t2", kg: nil, reps: nil, rir: nil, done: false),
            ])
        ])
        var state = Training.initial
        state.splits = [split]
        state.active = Session(id: "act1", splitId: "sp1", name: "Push", exercises: split.exercises, startedAt: nowMs(), finishedAt: nil)
        let before = split.exercises[0]
        let swapped = try TrainingEngine.swapActiveExercise(state, id: "ex1", name: "Incline bench press", was: "Bench press", keptId: "kept1")
        XCTAssertEqual(swapped.active?.exercises.count, 2)
        XCTAssertEqual(swapped.active?.exercises[0].id, "kept1")
        XCTAssertEqual(swapped.active?.exercises[1].was, "Bench press")

        let restored = TrainingEngine.unswapActiveExercise(swapped, sessionId: "act1", before: before, keptId: "kept1")
        XCTAssertEqual(restored?.active?.exercises.count, 1)
        XCTAssertEqual(restored?.active?.exercises[0].name, "Bench press")
        XCTAssertEqual(restored?.active?.exercises[0].sets.count, 2)
    }

    func testCsvImportHevyAndStrong() throws {
        let csv = """
        title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe
        "Push","1 Mar 2025, 18:30","1 Mar 2025, 19:20","","Bench Press (Barbell)","","",0,"warmup",40,10,,,
        "Push","1 Mar 2025, 18:30","1 Mar 2025, 19:20","","Bench Press (Barbell)","","",1,"normal",80,8,,,8
        "Push","1 Mar 2025, 18:30","1 Mar 2025, 19:20","","Bench Press (Barbell)","","",2,"normal",80,8,,,
        """
        let res = try CsvImport.importCsv(text: csv, existing: .initial, unit: .kg, library: LiftDetection.shared.exerciseNames)
        XCTAssertEqual(res.app, .hevy)
        XCTAssertEqual(res.sessions.count, 1)
        XCTAssertEqual(res.sets, 2) // warmup excluded
        XCTAssertEqual(res.sessions[0].exercises[0].sets[0].rir, 2) // 10 - 8
        XCTAssertEqual(res.sessions[0].exercises[0].sets[1].rir, 0) // no RPE -> 0
    }

    func testBackupRoundTrip() throws {
        var state = Training.initial
        state.splits = [SplitTemplates.makeSplit(SplitTemplates.all[0])]
        let data = try JSONEncoder().encode(state)
        let parsed = try Backup.parse(data)
        XCTAssertEqual(parsed.splits.count, 1)
        XCTAssertEqual(parsed.splits[0].name, "Push")
    }

    func testPoundRoundTripAndPrTolerance() throws {
        let csv = """
        title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_lbs,reps,distance_km,duration_seconds,rpe
        "Push","1 Mar 2025, 18:30","1 Mar 2025, 19:20","","Bench Press (Barbell)","","",0,"normal",135,8,,,8
        """
        let res = try CsvImport.importCsv(text: csv, existing: .initial, unit: .lb, library: LiftDetection.shared.exerciseNames)
        let importedKg = try XCTUnwrap(res.sessions.first?.exercises.first?.sets.first?.kg)
        XCTAssertEqual(Format.displayWeight(importedKg, unit: .lb), "135")

        let manualKg = try XCTUnwrap(Format.weightInKg("135", unit: .lb))
        let s1 = res.sessions[0]
        let s2 = Session(
            id: "s2", splitId: s1.splitId, name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: manualKg, reps: 8, rir: 2, done: true)])],
            startedAt: s1.startedAt + 86_400_000, finishedAt: (s1.finishedAt ?? s1.startedAt) + 86_400_000
        )
        let prList = Metrics.improvements([s1, s2])
        XCTAssertTrue(prList.isEmpty)
    }

    func testAiImportWeightsCarriedIntoStartSession() throws {
        let workout = AiWorkout(name: "AI Push", exercises: [
            AiExercise(name: "Bench Press", sets: [
                AiSet(weight: 135, unit: .lb, reps: 8, rir: nil),
            ]),
        ])
        let split = try AiImport.toImportedSplit(workout)
        let started = try TrainingEngine.startSession(.initial, split: split)
        let firstSet = try XCTUnwrap(started.active?.exercises.first?.sets.first)
        XCTAssertEqual(Format.displayWeight(firstSet.kg, unit: .lb), "135")
        XCTAssertEqual(firstSet.reps, 8)

        // Suggestions are on by default: once there is a last time, the set starts blank for the hint.
        var done = started.active!
        done.exercises[0].sets[0].rir = 2
        done.exercises[0].sets[0].done = true
        done.finishedAt = done.startedAt + 60_000
        var history = Training.initial
        history.sessions = [done]
        let again = try TrainingEngine.startSession(history, split: split)
        let blank = try XCTUnwrap(again.active?.exercises.first?.sets.first)
        XCTAssertNil(blank.kg)
        XCTAssertNil(blank.reps)
    }

    func testOneRepEstimateMatchesWeight() {
        let single = TrainingSet(kg: 100, reps: 1, rir: 0, done: true)
        XCTAssertEqual(Sets.estimate(single), 100, accuracy: 1e-6)
    }

    func testFinishSessionClampsBackwardClock() throws {
        var state = Training.initial
        let start: Int64 = 1_700_000_000_000
        state.active = Session(
            id: "act1", splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)])],
            startedAt: start, finishedAt: nil
        )
        let done = try TrainingEngine.finishSession(state, now: start - 5_000)
        XCTAssertEqual(done.sessions.first?.finishedAt, start)
    }

    func testUnlimitedSplitsAndLzfseCompression() throws {
        var state = Training.initial
        state.splits = (0..<150).map { Split(id: "sp\($0)", name: "Split \($0)") }
        XCTAssertNoThrow(try validateTraining(state))
        let json = try JSONEncoder().encode(state)
        let compressed = try (json as NSData).compressed(using: .lzfse) as Data
        XCTAssertLessThan(compressed.count, json.count / 3)
        let roundTrip = try (compressed as NSData).decompressed(using: .lzfse) as Data
        let decoded = try JSONDecoder().decode(Training.self, from: roundTrip)
        XCTAssertEqual(decoded.splits.count, 150)
    }

    func testSaveWorkItemExecutesOnBackgroundQueue() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-save-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("track-neon-data.lzfse")
        let legacy = dir.appendingPathComponent("track-neon-data.json")
        try Data("{}".utf8).write(to: legacy)

        var state = Training.initial
        state.splits = [SplitTemplates.makeSplit(SplitTemplates.all[0])]

        let exp = expectation(description: "Background save completes without MainActor trap")
        let work = TrackStore.makeSaveWorkItem(snapshot: state, fileURL: target, legacyFileURL: legacy)
        let bg = DispatchQueue(label: "test.bg.save", qos: .userInitiated)
        bg.async {
            work.perform()
            exp.fulfill()
        }
        wait(for: [exp], timeout: 15)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    @MainActor
    func testLegacyJsonMigratesToLzfse() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-migrate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var initial = Training.initial
        initial.splits = [SplitTemplates.makeSplit(SplitTemplates.all[0])]
        let legacyURL = dir.appendingPathComponent("track-neon-data.json")
        try JSONEncoder().encode(initial).write(to: legacyURL)

        let store = TrackStore(directory: dir)
        XCTAssertEqual(store.state.splits.count, 1)
        store.flushSync()
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("track-neon-live.lzfse").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("track-neon-sessions.lzfse").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))

        // Reload from split files cleanly
        let reloaded = TrackStore(directory: dir)
        XCTAssertEqual(reloaded.state.splits.count, 1)
    }

    @MainActor
    func testSplitSaveSkipsRewritingSessionsWhenUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-split-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TrackStore(directory: dir)
        let now = nowMs()
        let doneSession = Session(
            id: "s1", splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)])],
            startedAt: now - 3600_000, finishedAt: now
        )
        store.commit { s in var n = s; n.sessions = [doneSession]; return n }
        store.flushSync()

        let sessionsURL = dir.appendingPathComponent("track-neon-sessions.lzfse")
        let mtime1 = try FileManager.default.attributesOfItem(atPath: sessionsURL.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.05)

        // Mutating settings only must NOT rewrite sessions file
        store.commit { s in var n = s; n.settings.restSeconds = 120; return n }
        store.flushSync()
        let mtime2 = try FileManager.default.attributesOfItem(atPath: sessionsURL.path)[.modificationDate] as? Date
        XCTAssertEqual(mtime1, mtime2)

        // Adding a new session MUST rewrite sessions file
        Thread.sleep(forTimeInterval: 0.05)
        let s2 = Session(
            id: "s2", splitId: "sp1", name: "Pull",
            exercises: [Exercise(name: "Lat pulldown", sets: [TrainingSet(kg: 60, reps: 10, rir: 1, done: true)])],
            startedAt: now - 1800_000, finishedAt: now
        )
        store.commit { s in var n = s; n.sessions.insert(s2, at: 0); return n }
        // Immediate second commit (e.g. rest/settings update within 150ms) + background flush must NOT drop s2
        store.commit { s in var n = s; n.restUntil = nil; n.settings.weeklyGoal = 4; return n }
        store.flushSync()
        let reloaded = TrackStore(directory: dir)
        XCTAssertEqual(reloaded.state.sessions.count, 2)
    }

    @MainActor
    func testMidSaveCrashRecoveryDropsDuplicateActive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-crash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = nowMs()
        let sharedId = "wk-crash-1"
        let finishedSession = Session(
            id: sharedId, splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)])],
            startedAt: now - 3600_000, finishedAt: now
        )
        let staleActive = Session(
            id: sharedId, splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)])],
            startedAt: now - 3600_000, finishedAt: nil
        )

        // First persist valid live with staleActive, then overwrite sessions with finishedSession (simulating crash between writes)
        let store = TrackStore(directory: dir)
        store.commit { s in var n = s; n.active = staleActive; return n }
        store.flushSync()
        let sessData = try (JSONEncoder().encode([finishedSession]) as NSData).compressed(using: .lzfse) as Data
        try sessData.write(to: dir.appendingPathComponent("track-neon-sessions.lzfse"), options: .atomic)

        let recovered = TrackStore(directory: dir)
        XCTAssertFalse(recovered.hasUnreadableCopy)
        XCTAssertNil(recovered.state.active)
        XCTAssertEqual(recovered.state.sessions.count, 1)
        XCTAssertEqual(recovered.state.sessions.first?.id, sharedId)
    }

    @MainActor
    func testDamagedSplitQuarantinesBothFilesTogether() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-both-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TrackStore(directory: dir)
        let now = nowMs()
        let s1 = Session(
            id: "s1", splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)])],
            startedAt: now - 3600_000, finishedAt: now
        )
        store.commit { s in var n = s; n.sessions = [s1]; return n }
        store.flushSync()

        // Corrupt live file while sessions file is intact
        try Data("not-valid-lzfse".utf8).write(to: dir.appendingPathComponent("track-neon-live.lzfse"), options: .atomic)

        let reloaded = TrackStore(directory: dir)
        XCTAssertTrue(reloaded.hasUnreadableCopy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("track-neon-live.lzfse").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("track-neon-sessions.lzfse").path))
        let quarantined = try XCTUnwrap(reloaded.unreadableData())
        let text = String(data: quarantined, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("\"live\""))
        XCTAssertTrue(text.contains("\"sessions\""))
        XCTAssertTrue(text.contains("Bench press"))

        // The kept bundle must restore in-app through Restore backup.
        let restored = try Backup.parse(quarantined)
        XCTAssertEqual(restored.sessions.map(\.id), ["s1"])
        XCTAssertEqual(restored.sessions.first?.exercises.first?.name, "Bench press")
    }

    func testBackupParseRestoresDamagedBundleHalves() throws {
        let now = nowMs()
        let s1 = Session(
            id: "s1", splitId: "sp1", name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)])],
            startedAt: now - 3600_000, finishedAt: now
        )
        let sessionsJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode([s1]))

        // Live half unreadable (kept as text), sessions half fine -> history comes back.
        let liveBroken = try JSONSerialization.data(withJSONObject: ["live": "not-json", "sessions": sessionsJSON])
        XCTAssertEqual(try Backup.parse(liveBroken).sessions.map(\.id), ["s1"])

        // Older sessions-only copy (a bare array) also restores.
        let bareArray = try JSONEncoder().encode([s1])
        XCTAssertEqual(try Backup.parse(bareArray).sessions.map(\.id), ["s1"])

        // Crash leftover: the finished workout is still active in live -> dropped on restore.
        var live = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Training.initial)) as? [String: Any] ?? [:]
        live.removeValue(forKey: "sessions")
        var stale = s1
        stale.finishedAt = nil
        live["active"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(stale))
        let crashBundle = try JSONSerialization.data(withJSONObject: ["live": live, "sessions": sessionsJSON])
        let recovered = try Backup.parse(crashBundle)
        XCTAssertNil(recovered.active)
        XCTAssertEqual(recovered.sessions.count, 1)

        // Neither half readable -> rejected.
        let nothing = try JSONSerialization.data(withJSONObject: ["live": "x", "sessions": "y"])
        XCTAssertThrowsError(try Backup.parse(nothing))
    }

    /// A phone that is locked or busy at start can't open the files yet. Nothing may be written over them.
    @MainActor
    func testFilesThatCannotBeOpenedYetAreLeftAloneAndReadAgain() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("track-locked-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let day = benchDay(0)
        let first = TrackStore(directory: dir)
        first.commit { s in var n = s; n.sessions = [day]; return n }
        first.flushSync()
        let file = dir.appendingPathComponent("track-neon-sessions.lzfse")
        let saved = try Data(contentsOf: file)
        func lock(_ on: Bool) throws { try fm.setAttributes([.posixPermissions: on ? 0o000 : 0o644], ofItemAtPath: file.path) }

        try lock(true)
        let early = TrackStore(directory: dir)
        XCTAssertTrue(early.state.sessions.isEmpty)
        early.commit { s in var n = s; n.settings.weeklyGoal = 5; return n }
        early.flushSync()
        early.beginDemo(.initial)
        XCTAssertFalse(early.reloadIfWaiting(), "The tutorial's made-up data stays until it ends")
        try lock(false)
        XCTAssertEqual(try Data(contentsOf: file), saved)
        early.endDemo()
        XCTAssertEqual(early.state.sessions.map(\.id), [day.id])
        XCTAssertFalse(early.hasUnreadableCopy)

        // Still closed on the second try: the file is put aside, never deleted.
        try lock(true)
        let late = TrackStore(directory: dir)
        XCTAssertTrue(late.reloadIfWaiting())
        XCTAssertTrue(late.hasUnreadableCopy)
        XCTAssertNotNil(late.storageError)
        XCTAssertTrue(TrackStore(directory: dir).hasUnreadableCopy, "Settings still offers it after a restart")
        let kept = try fm.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("track-neon-unreadable-") }
        XCTAssertEqual(kept.count, 1)
    }

    @MainActor
    func testMissingSessionsFallsBackToLegacyFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-fallback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = nowMs()
        var legacy = Training.initial
        legacy.sessions = [Session(
            id: "s1", splitId: "sp1", name: "Legs",
            exercises: [Exercise(name: "Back squat", sets: [TrainingSet(kg: 100, reps: 5, rir: 2, done: true)])],
            startedAt: now - 3600_000, finishedAt: now
        )]
        let legacyCompressed = try (JSONEncoder().encode(legacy) as NSData).compressed(using: .lzfse) as Data
        try legacyCompressed.write(to: dir.appendingPathComponent("track-neon-data.lzfse"), options: .atomic)
        // Simulate orphaned live file with missing sessions file
        try Data("{}".utf8).write(to: dir.appendingPathComponent("track-neon-live.lzfse"), options: .atomic)

        let recovered = TrackStore(directory: dir)
        XCTAssertEqual(recovered.state.sessions.count, 1)
        XCTAssertEqual(recovered.state.sessions.first?.name, "Legs")
    }

    func testSuggestionsDefaultOnUntilTurnedOff() {
        var settings = Settings.default
        XCTAssertTrue(settings.resolvedSuggest)
        settings.suggest = false
        XCTAssertFalse(settings.resolvedSuggest)
    }

    func testValidateTrainingRejectsOutOfRangeSetsAndDuplicateIds() {
        let now = nowMs()
        func makeState(sets: [TrainingSet], exId1: String = "e1", exId2: String? = nil) -> Training {
            var exs = [Exercise(id: exId1, name: "Bench press", sets: sets)]
            if let exId2 { exs.append(Exercise(id: exId2, name: "Row", sets: [TrainingSet(kg: 50, reps: 10, rir: 1, done: true)])) }
            var t = Training.initial
            t.sessions = [Session(id: "s1", splitId: "sp1", name: "Push", exercises: exs, startedAt: now - 1000, finishedAt: now)]
            return t
        }
        XCTAssertThrowsError(try validateTraining(makeState(sets: [TrainingSet(kg: -5, reps: 8, rir: 1, done: true)])))
        XCTAssertThrowsError(try validateTraining(makeState(sets: [TrainingSet(kg: Limits.kg + 1, reps: 8, rir: 1, done: true)])))
        XCTAssertThrowsError(try validateTraining(makeState(sets: [TrainingSet(kg: 60, reps: -1, rir: 1, done: true)])))
        XCTAssertNoThrow(try validateTraining(makeState(sets: [TrainingSet(kg: 60, reps: 0, rir: 1, done: true)])))
        XCTAssertThrowsError(try validateTraining(makeState(sets: [TrainingSet(kg: 60, reps: 8, rir: Limits.rir + 1, done: true)])))
        XCTAssertThrowsError(try validateTraining(makeState(sets: [
            TrainingSet(id: "dup", kg: 60, reps: 8, rir: 1, done: true),
            TrainingSet(id: "dup", kg: 60, reps: 8, rir: 1, done: true),
        ])))
        XCTAssertThrowsError(try validateTraining(makeState(sets: [TrainingSet(kg: 60, reps: 8, rir: 1, done: true)], exId1: "same", exId2: "same")))
        XCTAssertNoThrow(try validateTraining(makeState(sets: [TrainingSet(kg: 60, reps: 8, rir: 1, done: true)])))
    }

    func testSplitTemplatesCanonicalNamesExistInLibrary() {
        let libraryKeys = Set(LiftDetection.shared.exerciseNames.map { LiftDetection.shared.exerciseKey($0) })
        for template in SplitTemplates.all {
            for exName in template.exercises {
                XCTAssertTrue(libraryKeys.contains(LiftDetection.shared.exerciseKey(exName)), "Missing template exercise: \(exName)")
            }
        }
    }

    func testTrainingEngineMoveAndSplitNameTaken() {
        let items = ["A", "B", "C", "D"]
        XCTAssertEqual(TrainingEngine.move(items, from: 0, by: 2), ["B", "C", "A", "D"])
        XCTAssertEqual(TrainingEngine.move(items, from: 3, by: -3), ["D", "A", "B", "C"])

        let splits = [Split(id: "1", name: "Push"), Split(id: "2", name: "Pull")]
        XCTAssertNotNil(TrainingEngine.splitNameTaken(splits, name: "  push "))
        XCTAssertNil(TrainingEngine.splitNameTaken(splits, name: "Push", except: "1"))
        XCTAssertNil(TrainingEngine.splitNameTaken(splits, name: "Legs"))
    }

    func testFormatAndExerciseSearch() {
        XCTAssertEqual(Format.duration(90), "1:30")
        XCTAssertEqual(Format.duration(3661), "61:01")
        XCTAssertEqual(Format.plural(1, "set"), "1 set")
        XCTAssertEqual(Format.plural(3, "set"), "3 sets")
        XCTAssertEqual(Format.weightInKg("100", unit: .kg) ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(Format.weightInKg("220.462", unit: .lb) ?? 0, 100, accuracy: 0.05)

        let ranked = ExerciseSearch.rankedExercises(names: ["Incline bench press", "Bench press", "Dumbbell curl"], query: "bench", usage: ["incline bench press": 10])
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked.first, "Bench press")
    }

    @MainActor
    func testMotionPacing() {
        XCTAssertGreaterThanOrEqual(Motion.paced(10), 0.14)
        XCTAssertLessThanOrEqual(Motion.paced(2000), 0.55)
    }

    @MainActor
    func testUnreadableLzfseQuarantinesAsReadableJson() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("track-quarantine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let badJson = Data("{\"version\": 999, \"broken\": true}".utf8)
        let compressed = try (badJson as NSData).compressed(using: .lzfse) as Data
        try compressed.write(to: dir.appendingPathComponent("track-neon-data.lzfse"))

        let store = TrackStore(directory: dir)
        XCTAssertTrue(store.hasUnreadableCopy)
        let quarantined = store.unreadableData()
        XCTAssertEqual(quarantined, badJson)
        _ = store.removeUnreadable()
        XCTAssertFalse(store.hasUnreadableCopy)
    }

    func testBackupParseAcceptsLzfseData() throws {
        var state = Training.initial
        state.splits = [SplitTemplates.makeSplit(SplitTemplates.all[0])]
        let json = try JSONEncoder().encode(state)
        let compressed = try (json as NSData).compressed(using: .lzfse) as Data
        let parsed = try Backup.parse(compressed)
        XCTAssertEqual(parsed.splits.count, 1)
    }

    @MainActor
    func testRestTimerShiftAddSubtractAndSkip() {
        let base = nowMs() + 60_000
        TrackStore.shared.commit { s in var n = s; n.restUntil = base; return n }
        let added = RestTimer.shift(deltaSeconds: 15)
        XCTAssertNotNil(added)
        XCTAssertGreaterThanOrEqual(added!.untilMs, base + 14_000)

        let ended = RestTimer.shift(deltaSeconds: -120)
        XCTAssertNil(ended)
        XCTAssertNil(TrackStore.shared.state.restUntil)

        TrackStore.shared.commit { s in var n = s; n.restUntil = nowMs() + 60_000; return n }
        let skipped = RestTimer.shift(deltaSeconds: 0)
        XCTAssertNil(skipped)
        XCTAssertNil(TrackStore.shared.state.restUntil)

        // Expired restUntil must be cleared cleanly by RestLive.syncOnActive() (never stay stuck at 0:00)
        let active = Session(id: "act-sync", splitId: "sp1", name: "Push", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)])], startedAt: nowMs() - 60_000, finishedAt: nil)
        TrackStore.shared.commit { s in var n = s; n.active = active; n.restUntil = nowMs() - 5_000; return n }
        RestLive.syncOnActive()
        XCTAssertNil(TrackStore.shared.state.restUntil)
        TrackStore.shared.commit { s in var n = s; n.active = nil; return n }
    }

    func testSetupNotesRoundTripAndValidation() throws {
        var state = Training.initial
        let key = LiftDetection.shared.nameKey("Machine chest fly")
        state.settings.notes = [key: "Seat 4 · Wrist cuff · 1s pause"]
        XCTAssertNoThrow(try validateTraining(state))

        let data = try JSONEncoder().encode(state)
        let parsed = try Backup.parse(data)
        XCTAssertEqual(parsed.settings.notes?[key], "Seat 4 · Wrist cuff · 1s pause")

        var tooLong = Training.initial
        tooLong.settings.notes = [key: String(repeating: "a", count: Limits.cue + 1)]
        XCTAssertThrowsError(try validateTraining(tooLong))
    }

    func testEditHistorySessionKeepsXPAndRecountsSets() {
        let now = nowMs()
        let s1 = Session(id: "s1", splitId: "sp1", name: "Push", exercises: [
            Exercise(id: "e1", name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true), TrainingSet(kg: 60, reps: 8, rir: 1, done: true)]),
            Exercise(id: "e2", name: "Row", sets: [TrainingSet(kg: 40, reps: 10, rir: 1, done: true)]),
        ], startedAt: now - 3_600_000, finishedAt: now)
        let xp = Metrics.stabilizeSessionRewards([s1])[0].xpEarned
        XCTAssertNotNil(xp)

        var bench = s1.exercises[0]
        bench.sets = Sets.repeatLastGroup(bench)
        bench.sets[0].kg = 80
        let result = Metrics.editHistorySession([s1], id: "s1", exercises: [bench, Exercise(id: "e2", name: "Row", sets: [])])
        XCTAssertEqual(result.before?.exercises, s1.exercises)
        let edited = result.sessions[0]
        XCTAssertEqual(edited.xpEarned, xp)
        XCTAssertEqual(edited.exercises.map(\.id), ["e1"])
        XCTAssertEqual(Sets.loggedCount(edited.exercises), 3)
        XCTAssertEqual(Metrics.volume(edited), 1600, accuracy: 0.001) // 80x8 + 60x8 + 60x8
        XCTAssertNil(Metrics.editHistorySession([s1], id: "missing", exercises: []).before)
    }

    func testEditHistorySessionRecountsXPOnlyWhenSetCountChanges() {
        let now = nowMs()
        let s1 = Session(id: "s1", splitId: "sp1", name: "Push", exercises: [
            Exercise(id: "e1", name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)]),
        ], startedAt: now - 3_600_000, finishedAt: now)
        let xp = Metrics.stabilizeSessionRewards([s1])[0].xpEarned!

        var heavier = s1.exercises[0]
        heavier.sets[0].kg = 100
        XCTAssertEqual(Metrics.editHistorySession([s1], id: "s1", exercises: [heavier]).sessions[0].xpEarned, xp)

        var more = s1.exercises[0]
        more.sets = Sets.repeatLastGroup(more)
        let added = Metrics.editHistorySession([s1], id: "s1", exercises: [more, Sets.newExercise("Row")])
        XCTAssertEqual(added.sessions[0].xpEarned, xp + Metrics.xpPerSet)
        XCTAssertEqual(added.sessions[0].exercises.count, 2)
    }

    func testHistoryEditAddsAndRemovesWholeSidePairs() {
        let ex = Exercise(name: "Lunge", sets: [
            TrainingSet(id: "l1", kg: 20, reps: 10, rir: 1, done: true, side: .left),
            TrainingSet(id: "r1", kg: 20, reps: 10, rir: 1, done: true, side: .right),
        ])
        let added = Sets.repeatLastGroup(ex)
        XCTAssertEqual(added.count, 4)
        XCTAssertEqual(added.suffix(2).map(\.side), [.left, .right])
        XCTAssertTrue(added.allSatisfy(\.done))
        XCTAssertEqual(Set(added.map(\.id)).count, 4)
        XCTAssertEqual(Sets.loggedCount([Exercise(name: "Lunge", sets: added)]), 2)
        XCTAssertEqual(Sets.removingGroup(added, containing: "r1").map(\.id), added.suffix(2).map(\.id))
    }

    /// One set of the same bench press, `day` days after a fixed Monday, so no workout breaks a record.
    private func benchDay(_ day: Int64) -> Session {
        let monday = Metrics.weekStart(1_750_000_000_000)
        let start = monday + day * 86_400_000 + 12 * 3_600_000
        return Session(id: "day\(day)", splitId: "", name: "Push", exercises: [
            Exercise(id: "e\(day)", name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)]),
        ], startedAt: start, finishedAt: start + 3_600_000)
    }

    func testImportedWorkoutsEarnBadgesOnTheirOwnDays() {
        func awards(_ sessions: [Session], _ id: String) -> [String] {
            (sessions.first { $0.id == id }?.questAwards ?? []).map(\.questId)
        }
        let imported = Metrics.awardMissedQuests([benchDay(1), benchDay(0)])
        let first = benchDay(0)
        XCTAssertEqual(imported.first { $0.id == "day0" }?.questAwards, [QuestAward(questId: "first-session", earnedAt: first.finishedAt!, xp: 20)])
        XCTAssertEqual(awards(imported, "day1"), ["two-sessions"])
        XCTAssertEqual(Metrics.awardMissedQuests(imported), imported)

        // Older workouts arriving later never take a badge you already have.
        let own = Metrics.awardMissedQuests([benchDay(9)])
        let later = Metrics.awardMissedQuests(CsvImport.addImported(existing: own, imported: [benchDay(0)]))
        XCTAssertEqual(awards(later, "day0"), [])
        XCTAssertEqual(awards(later, "day9"), ["first-session", "two-sessions"])

        // Removing the import gives its badges to your own workouts, and undo puts everything back.
        let all = Metrics.awardMissedQuests(CsvImport.addImported(existing: imported, imported: [benchDay(7), benchDay(8), benchDay(9)]))
        XCTAssertEqual(awards(all, "day7"), ["three-days"])
        XCTAssertEqual(awards(all, "day9"), ["three-in-week", "five-sessions"])
        let gone = all.filter { ["day0", "day1"].contains($0.id) }
        let left = Metrics.removeSessions(all, ids: ["day0", "day1"])
        XCTAssertEqual(awards(left, "day7"), ["three-days", "first-session"])
        XCTAssertEqual(awards(left, "day8"), ["two-sessions"])
        XCTAssertEqual(Metrics.returnSessions(left, removed: gone), all)

        // Deleting one workout works the same way.
        let one = Metrics.removeHistorySession(all, id: "day1")
        XCTAssertEqual(awards(one.sessions, "day7"), ["three-days", "two-sessions"])
        let back = Metrics.restoreHistorySession(one.sessions, session: one.removed!, at: one.index)
        XCTAssertEqual(back.map(\.questAwards), all.map(\.questAwards))
    }

    func testBadgeCountsAreForNowAndNextIsTheClosest() {
        let raw = [benchDay(14), benchDay(7), benchDay(0)]
        let during = Metrics.questCounts(raw, at: benchDay(15).startedAt)
        XCTAssertEqual(during[.sessions], 3)
        XCTAssertEqual(during[.streak], 3)
        XCTAssertEqual(during[.weeklySessions], 1)
        let after = Metrics.questCounts(raw, at: benchDay(35).startedAt)
        XCTAssertEqual(after[.sessions], 3)
        XCTAssertEqual(after[.streak], 0)
        XCTAssertEqual(after[.weeklySessions], 0)

        // Nothing is awarded in `raw`: the full ones wait for the next workout and are not "next".
        let items = Metrics.questProgress(raw)
        XCTAssertEqual(items.first { $0.quest.id == "two-sessions" }?.quest.count(in: during), 2)
        XCTAssertEqual(Metrics.nextQuest(items, counts: during)?.id, "five-sessions")
    }

    func testFreshBestsCountOnlyEarlierWorkouts() {
        let now = nowMs()
        func session(_ id: String, kg: Double, at: Int64) -> Session {
            Session(id: id, splitId: "sp1", name: "Push", exercises: [
                Exercise(id: "e-\(id)", name: "Bench press", sets: [TrainingSet(kg: kg, reps: 5, rir: 1, done: true)]),
            ], startedAt: at - 1000, finishedAt: at)
        }
        let all = [session("a", kg: 80, at: now - 200_000), session("b", kg: 90, at: now - 100_000), session("c", kg: 100, at: now)]
        // A later heavier workout must not take the best away from the one being shared.
        XCTAssertEqual(Metrics.freshBestIds(all, session: all[1]), ["e-b"])
        XCTAssertEqual(Metrics.freshBestIds(all, session: all[0]), [])
        XCTAssertEqual(Metrics.freshBestIds(all, session: all[2]), ["e-c"])
    }

    func testWorkoutShareLines() {
        let now = nowMs()
        let earlier = Session(id: "a", splitId: "sp1", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 5, rir: 1, done: true)]),
        ], startedAt: now - 300_000_000, finishedAt: now - 299_000_000)
        let s = Session(id: "b", splitId: "sp1", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 100, reps: 5, rir: 1, done: true)]),
            Exercise(name: "Row", sets: [TrainingSet(kg: 50, reps: 10, rir: 1, done: true)]),
        ], startedAt: now - 52 * 60_000, finishedAt: now)
        let lines = WorkoutShare.lines([earlier, s], session: s, unit: .kg)
        XCTAssertEqual(lines.top, "PUSH · \(Format.shortDay(now).uppercased()) · 52m")
        XCTAssertEqual(lines.label, "VOLUME")
        XCTAssertEqual(lines.volume, Format.total(1000, unit: .kg))
        XCTAssertEqual(lines.unit, "kg")
        XCTAssertEqual(lines.bottom, "2 exercises · 2 sets · 1 new best")
        XCTAssertEqual(lines.topLifts.count, 2)
        XCTAssertEqual(lines.topLifts[0].name, "Bench press")
        XCTAssertTrue(lines.topLifts[0].isPR)
        XCTAssertEqual(lines.topLifts[1].name, "Row")
        XCTAssertFalse(lines.topLifts[1].isPR)
        XCTAssertEqual(Format.hoursMinutes(110), "1h 50m")
        XCTAssertEqual(Format.hoursMinutes(120), "2h")
    }

    func testSharedSplitRoundTripAndValidation() throws {
        let split = Split(name: "Push A", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(), TrainingSet(), TrainingSet()]),
            Exercise(name: "Single-arm cable lateral raise", sets: [
                TrainingSet(side: .left), TrainingSet(side: .right),
                TrainingSet(side: .left), TrainingSet(side: .right),
            ]),
        ])
        let encoded = Backup.encodeSplit(split)
        XCTAssertTrue(encoded.hasPrefix("Track Split: Push A\n"))
        let decoded = try Backup.parseSharedSplit(encoded)
        XCTAssertNotEqual(decoded.id, split.id)
        XCTAssertEqual(decoded.name, "Push A")
        XCTAssertEqual(decoded.exercises.map(\.name), ["Bench press", "Single-arm cable lateral raise"])
        XCTAssertEqual(Sets.setCount(decoded.exercises[0].sets), 3)
        XCTAssertEqual(Sets.sidesMode(decoded.exercises[0]), .both)
        XCTAssertEqual(Sets.setCount(decoded.exercises[1].sets), 2)
        XCTAssertEqual(Sets.sidesMode(decoded.exercises[1]), .left)
        XCTAssertEqual(Backup.uniqueSplitName("Push A", existing: [split]), "Push A (2)")
        XCTAssertThrowsError(try Backup.parseSharedSplit("not a split"))
    }

    func testCalendarShareDataAndRenderSizes() {
        let cal = Calendar.current
        let dec1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
        let dec5a = cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 9))!
        let dec5b = cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 18))!
        let nov28 = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 10))!
        func makeSession(_ id: String, at date: Date) -> Session {
            let ms = Int64(date.timeIntervalSince1970 * 1000)
            return Session(id: id, splitId: "sp1", name: "Push", exercises: [
                Exercise(name: "Bench press", sets: [TrainingSet(kg: 100, reps: 5, rir: 1, done: true)]),
            ], startedAt: ms - 45 * 60_000, finishedAt: ms)
        }
        let sessions = [makeSession("a", at: dec1), makeSession("b", at: dec5a), makeSession("c", at: dec5b), makeSession("d", at: nov28)]
        let data = CalendarShareData.build(sessions: sessions, month: dec1, unit: .kg)
        XCTAssertEqual(data.daysInMonth, 31)
        XCTAssertEqual(data.trainedDays, [1, 5])
        XCTAssertEqual(data.gymDayCount, 2)
        XCTAssertEqual(data.workoutCount, 3)
        XCTAssertEqual(CalendarShareRenderer.render(data, shape: .story).size, CalendarShareRenderer.storySize)
        XCTAssertEqual(CalendarShareRenderer.render(data, shape: .square).size, CalendarShareRenderer.squareSize)
        let clear = CalendarShareRenderer.render(data, shape: .square, transparent: true)
        XCTAssertEqual(clear.size, CalendarShareRenderer.squareSize)
        if let cg = clear.cgImage {
            var px = [UInt8](repeating: 0, count: 4)
            px.withUnsafeMutableBytes { buf in
                let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ctx?.draw(cg, in: CGRect(x: 0, y: -CGFloat(cg.height - 1), width: CGFloat(cg.width), height: CGFloat(cg.height)))
            }
            XCTAssertEqual(px[3], 0)
        }
    }

    func testAuditEdgeCases() throws {
        // 1. 21-set split round-trip & trailing separator rejection
        let heavy = Split(name: "Volume", exercises: [
            Exercise(name: "Bench press", sets: (0..<21).map { _ in TrainingSet() }),
        ])
        let decoded = try Backup.parseSharedSplit(Backup.encodeSplit(heavy))
        XCTAssertEqual(Sets.setCount(decoded.exercises[0].sets), 21)
        XCTAssertThrowsError(try Backup.parseSharedSplit("Track Split: Bad\n- Bench press ·"))

        // 2. Unilateral half-logged set does not count as a completed group
        let uni = Exercise(name: "Single-arm row", sets: [
            TrainingSet(kg: 30, reps: 10, rir: 2, done: true, side: .left),
            TrainingSet(kg: 30, reps: 10, rir: 2, done: false, side: .right),
        ])
        XCTAssertEqual(Sets.loggedCount([uni]), 0)
        var uniDone = uni
        uniDone.sets[1].done = true
        XCTAssertEqual(Sets.loggedCount([uniDone]), 1)

        // 3. Corrupted full backup (version present) must not silently downgrade to sessions-only
        let badFull = Data(#"{"version":1,"settings":{"notes":["bad-shape"]},"splits":[],"sessions":[]}"#.utf8)
        XCTAssertThrowsError(try Backup.parse(badFull))

        // 4. Add from Backup merges missing setup notes without overwriting existing ones
        var here = Training.initial
        here.settings.notes = ["bench press": "Keep mine"]
        var incoming = Training.initial
        incoming.settings.notes = ["bench press": "Other", "squat": "Belt on"]
        let merged = try Backup.addFromBackup(here: here, backup: incoming)
        XCTAssertEqual(merged.settings.notes?["bench press"], "Keep mine")
        XCTAssertEqual(merged.settings.notes?["squat"], "Belt on")
    }

    func testOpenAuditBugFixes() throws {
        // #5 Extreme dates rejected by validateTraining and never overflow sessionMinutes
        var bad = Training.initial
        bad.sessions = [Session(id: newId(), splitId: "sp1", name: "Bad", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 5, rir: 1, done: true)]),
        ], startedAt: Int64.min / 2, finishedAt: Int64.max / 2)]
        XCTAssertThrowsError(try validateTraining(bad)) { err in
            XCTAssertTrue(err.localizedDescription.contains("Session dates"))
        }
        XCTAssertGreaterThan(Metrics.sessionMinutes(bad.sessions[0]), 0)

        // #13 Backup.parse preserves real validation error message
        var badBw = Training.initial
        badBw.settings.bodyweight = 999
        let badBwData = try JSONEncoder().encode(badBw)
        XCTAssertThrowsError(try Backup.parse(badBwData)) { err in
            XCTAssertEqual(err.localizedDescription, "Bodyweight is out of range.")
        }

        // #8 Unilateral detection on pasted split and AI import
        let pasted = try Backup.parseSharedSplit("Track Split: Arms\n- Single-arm row · 2")
        XCTAssertEqual(pasted.exercises[0].sets.count, 4)
        XCTAssertEqual(pasted.exercises[0].sets[0].side, .left)
        XCTAssertEqual(pasted.exercises[0].sets[1].side, .right)

        let aiDraft = AiWorkout(name: "Back", exercises: [
            AiExercise(name: "Single-arm row", sets: [AiSet(weight: 30, unit: .kg, reps: 10, rir: 2)]),
        ])
        let aiSplit = try AiImport.toImportedSplit(aiDraft)
        XCTAssertEqual(aiSplit.exercises[0].sets.count, 2)
        XCTAssertEqual(aiSplit.exercises[0].sets[0].side, .left)
        XCTAssertEqual(aiSplit.exercises[0].sets[1].side, .right)

        // #9 Bench press & Benchpress unify in Rank countedNames and CSV, while nameKey fallback keeps legacy overrides
        let now = nowMs()
        let s1 = Session(id: newId(), splitId: "sp1", name: "A", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 5, rir: 1, done: true)]),
            Exercise(name: "Benchpress", sets: [TrainingSet(kg: 85, reps: 5, rir: 1, done: true)]),
        ], startedAt: now - 600_000, finishedAt: now)
        let counted = MuscleRanks.countedNames([s1])
        XCTAssertEqual(counted.count, 1)
        XCTAssertEqual(LiftDetection.shared.choiceFor("Benchpress", choices: ["bench press": "Chest"]), "Chest")
        let mergedCsv = CsvImport.nameImported([s1], to: [:])
        XCTAssertEqual(mergedCsv[0].exercises.count, 1)
        XCTAssertEqual(mergedCsv[0].exercises[0].sets.count, 2)
    }

    @MainActor
    func testShareSheetLayoutInvariants() {
        let bwSeg = SegControl(options: ["Hide", "Show"], selected: 0, compact: true)
        let bwRow = ListRowButton(title: "Bodyweight", trailingView: bwSeg, minHeight: Tokens.Size.row)
        let sheet = ShareSheetController(title: "Share rank", subtitle: "Overall", extraRow: bwRow, extraSeg: bwSeg) {
            ShareCard.month(.init(top: "NOVEMBER 2026", label: "VOLUME", volume: "0", unit: "kg", facts: []))
        }
        sheet.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        sheet.view.setNeedsLayout()
        sheet.view.layoutIfNeeded()

        let expectedCompactH = Tokens.Size.compact + 2 * Tokens.Space.s1
        XCTAssertEqual(sheet.bgSeg.bounds.height, expectedCompactH, accuracy: 0.5)
        XCTAssertEqual(bwSeg.bounds.height, expectedCompactH, accuracy: 0.5)
        XCTAssertEqual(bwSeg.bounds.width, sheet.bgSeg.bounds.width, accuracy: 0.5)

        // Switching to Clear reveals Photo row without overlapping the footer
        sheet.bgSeg.selectedIndex = 1
        sheet.bgSeg.onChange?(1)
        sheet.view.setNeedsLayout()
        sheet.view.layoutIfNeeded()
        XCTAssertFalse(sheet.photoRowWrap.isHidden)
        let settingsMaxY = sheet.settingsHost.convert(sheet.settingsHost.bounds, to: sheet.surface).maxY
        let footMinY = sheet.footContainer.convert(sheet.footContainer.bounds, to: sheet.surface).minY
        XCTAssertLessThanOrEqual(settingsMaxY, footMinY + 0.5, "Share settings card must not overlap footer")

        // Compact PillButton height matches compact SegControl height (40pt)
        let compactPill = PillButton(style: .secondary, title: "Photos", compact: true)
        let pillH = compactPill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        XCTAssertEqual(pillH, expectedCompactH, accuracy: 0.5)

        // Picking a photo reveals × without wrapping "Photo" onto 2 lines
        let dummy = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in }
        sheet.setPickedPhoto(dummy)
        sheet.view.setNeedsLayout()
        sheet.view.layoutIfNeeded()
        if let photoRow = (sheet.photoRowWrap as? UIStackView)?.arrangedSubviews.compactMap({ $0 as? ListRowButton }).first {
            XCTAssertLessThanOrEqual(photoRow.titleLabel.bounds.height, 26, "Photo title must stay on one line when × is shown")
        }
    }

    @MainActor
    func testGripSitsWhereTheRowArrowWas() {
        let row = ArrangeRowView(id: "e1", name: "Bench", detail: "3 sets")
        row.widthAnchor.constraint(equalToConstant: 361).isActive = true
        row.layoutIfNeeded()
        let grip = row.gripButton.convert(row.gripButton.bounds, to: row)
        XCTAssertEqual(row.bounds.maxX - grip.midX, Tokens.Space.s4 + Tokens.IconSize.small / 2, accuracy: 0.5)
    }

    @MainActor
    func testReorderExternalDragPreservesInitialLiftOnShortList() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Tokens.Space.s3
        stack.frame = CGRect(x: 0, y: 0, width: 361, height: 150)
        let r0 = ArrangeRowView(id: "e1", name: "Bench", detail: "3 sets") { _, _ in }
        let r1 = ArrangeRowView(id: "e2", name: "Fly", detail: "3 sets") { _, _ in }
        stack.addArrangedSubview(r0)
        stack.addArrangedSubview(r1)
        stack.layoutIfNeeded()

        let rc = StackReorderController(stack: stack) { _, _ in }
        // Holding the last exercise after an open card above collapsed gives a positive initialLift (e.g. +220pt)
        rc.beginExternalDrag(row: r1, fingerWindowY: 400, initialLift: 220)
        XCTAssertEqual(r1.transform.ty, 220, accuracy: 0.5, "Dragged row must stay under finger instead of snapping up")

        // Moving finger up 265pt glides row past slot 0
        rc.updateExternalDrag(fingerWindowY: 135)
        XCTAssertEqual(r1.transform.ty, -45, accuracy: 0.5)
    }
}
