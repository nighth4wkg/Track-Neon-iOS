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
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("track-neon-data.lzfse").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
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
    }
}
