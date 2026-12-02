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
        let lastRep = TrainingSet(kg: 80, reps: 10, rir: 2, done: true)
        let t1 = SuggestedSets.suggestedSet(last: lastRep, step: 2.5)
        XCTAssertEqual(t1?.kg, 80)
        XCTAssertEqual(t1?.reps, 11)

        let lastTop = TrainingSet(kg: 80, reps: 12, rir: 2, done: true)
        let t2 = SuggestedSets.suggestedSet(last: lastTop, step: 2.5)
        XCTAssertEqual(t2?.kg, 82.5)
        XCTAssertEqual(t2?.reps, 8)

        let hardSet = TrainingSet(kg: 80, reps: 10, rir: 0, done: true)
        let nextSet = TrainingSet(kg: nil, reps: nil, rir: nil, done: false)
        XCTAssertEqual(SuggestedSets.todayShift(sets: [hardSet, nextSet], index: 1), -1)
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
}
