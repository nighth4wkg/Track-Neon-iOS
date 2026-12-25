import XCTest
@testable import TrackNeon

/// Numbers from files, pictures and other apps: a wrong one is refused or left out, never saved and never a crash.
final class DataRulesTests: XCTestCase {
    private let start: Int64 = 1_750_000_000_000

    private func workout(_ id: String, start: Int64, xp: Int? = nil) -> Session {
        var s = Session(id: id, splitId: "", name: "Push", exercises: [
            Exercise(id: "e" + id, name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)]),
        ], startedAt: start, finishedAt: start + 3_600_000)
        s.xpEarned = xp
        return s
    }

    private func pictureSplit(_ set: AiSet) throws -> Split {
        try AiImport.toImportedSplit(AiWorkout(name: "Push", exercises: [AiExercise(name: "Bench press", sets: [set])]))
    }

    func testPictureImportRefusesNumbersTheAppCannotSave() throws {
        for kg in [Double.nan, .infinity, -1] {
            XCTAssertThrowsError(try pictureSplit(AiSet(weight: kg, unit: .kg, reps: 8, rir: 2)), "\(kg) kg")
        }
        for rir in [-1, Limits.rir + 1] {
            XCTAssertThrowsError(try pictureSplit(AiSet(weight: 80, unit: .kg, reps: 8, rir: rir)), "RIR \(rir)")
        }
        var data = Training.initial
        data.splits = [try pictureSplit(AiSet(weight: 80, unit: .kg, reps: 8, rir: Limits.rir))]
        XCTAssertNoThrow(try validateTraining(data))
    }

    func testHugeWeightsAreWrittenOut() {
        XCTAssertEqual(Format.displayWeight(80, unit: .kg), "80")
        XCTAssertEqual(Format.displayWeight(82.5, unit: .kg), "82.5")
        XCTAssertFalse(Format.displayWeight(1e30, unit: .kg).isEmpty)
    }

    func testCsvWithAnImpossibleDurationStillImports() throws {
        for duration in ["99999999999999999999", "9999999999999999h", "50m"] {
            let csv = """
            Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
            2025-03-01 18:30:00,"Push",\(duration),"Bench Press (Barbell)",1,80,8,0,0,"","",
            """
            let result = try CsvImport.importCsv(text: csv, existing: .initial, unit: .kg, library: LiftDetection.shared.exerciseNames)
            XCTAssertEqual(result.sessions.count, 1, duration)
            var data = Training.initial
            data.sessions = result.sessions
            XCTAssertNoThrow(try validateTraining(data), duration)
        }
    }

    func testXpOutOfRangeIsRefused() {
        func check(_ xp: Int) throws {
            var data = Training.initial
            data.sessions = [workout("a", start: start, xp: xp)]
            try validateTraining(data)
        }
        XCTAssertNoThrow(try check(120))
        XCTAssertThrowsError(try check(-1))
        XCTAssertThrowsError(try check(.max))
    }

    func testUndoingAnImportKeepsWorkoutsAddedSinceThen() {
        let old = workout("old", start: start), new = workout("new", start: start + 86_400_000)
        // The same time and name as the removed one, but another workout.
        let twin = workout("twin", start: start)
        let back = Metrics.returnSessions([new, twin], removed: [old])
        XCTAssertEqual(Set(back.map(\.id)), ["new", "old", "twin"])
        XCTAssertEqual(back.first?.id, "new")
    }

    func testPickedStepIsFoundUnderEveryNameOfTheExercise() {
        var settings = Settings.default
        settings.steps = [LiftDetection.shared.exerciseKey("Bench press"): 1.25]
        XCTAssertEqual(settings.pickedStep(for: "Bench press"), 1.25)
        XCTAssertEqual(settings.pickedStep(for: "bench  press"), 1.25)
        XCTAssertNil(settings.pickedStep(for: "Back squat"))
        settings.steps = [LiftDetection.shared.nameKey("Back squat"): 5]
        XCTAssertEqual(settings.pickedStep(for: "Back squat"), 5)
    }

    func testRecapAddsUpTheTimeAndFileNamesKeepTheWesternYear() throws {
        let day = Calendar.current.date(from: DateComponents(year: Calendar.current.component(.year, from: Date(timeIntervalSince1970: 1_750_000_000)), month: 6, day: 10, hour: 12))!
        let ms = Int64(day.timeIntervalSince1970 * 1000)
        let parts = Calendar.current.dateComponents([.year, .month], from: day)
        let recap = try XCTUnwrap(MonthRecap.compute([workout("a", start: ms), workout("b", start: ms + 86_400_000)], year: parts.year!, month: parts.month!, now: ms + 40 * 86_400_000))
        XCTAssertEqual(recap.minutes, 120)
        XCTAssertEqual(Format.fileDay(ms), "2025-06-10")
    }

    // MARK: - A lift swapped in for one day

    private let back = "45-degree back extension", sldl = "Cable SLDL"

    /// One lift in the split and one workout of it at 60 kg, two sets.
    private func backDay(suggest: Bool = true) -> Training {
        var state = Training.initial
        state.settings.suggest = suggest
        state.splits = [Split(id: "legs", name: "Legs", exercises: [Exercise(id: "slot", name: back, sets: [TrainingSet(), TrainingSet()])])]
        return trained(state, kg: 60, reps: 12, day: 0)
    }

    /// Starts the split, lets `change` touch the workout, does every set and finishes, the way the app saves it.
    private func trained(_ state: Training, kg: Double, reps: Int, day: Int64, change: (Training) -> Training = { $0 }) -> Training {
        let began = start + day * 86_400_000
        var state = change(try! TrainingEngine.startSession(state, split: state.splits[0], now: began))
        var active = state.active!
        for at in active.exercises.indices {
            active.exercises[at].sets = active.exercises[at].sets.map {
                $0.done ? $0 : TrainingSet(id: $0.id, kg: kg, reps: reps, rir: 1, done: true, side: $0.side)
            }
        }
        state.active = active
        var done = try! TrainingEngine.finishSession(state, now: began + 3_600_000)
        done.active = active
        done = TrainingEngine.syncRoutine(done)
        done.active = nil
        return done
    }

    private func swapped(_ state: Training, to name: String) -> Training {
        let ex = state.active!.exercises.last!
        return try! TrainingEngine.swapActiveExercise(state, id: ex.id, name: name, was: ex.was ?? ex.name)
    }

    /// What the card shows as Last for the exercise at `at`, in a workout started now.
    private func last(_ state: Training, at: Int = 0) -> Double? {
        SuggestedSets.HintContext(sessions: state.sessions, splitId: "legs").lastSet(for: state.active!.exercises[at], at: 0)?.kg
    }

    func testALiftSwappedInForOneDayLeavesTheOthersNumbersAlone() throws {
        let state = trained(backDay(), kg: 125, reps: 4, day: 3) { swapped($0, to: sldl) }
        XCTAssertEqual(state.splits[0].exercises.map(\.name), [back], "Today only")
        let next = try TrainingEngine.startSession(state, split: state.splits[0], now: start + 7 * 86_400_000)
        XCTAssertEqual(last(next), 60)
        let target = SuggestedSets.HintContext(sessions: next.sessions, splitId: "legs")
            .target(for: next.active!.exercises[0], at: 0, sessions: next.sessions, active: next.active!, settings: next.settings)
        XCTAssertLessThan(try XCTUnwrap(target).kg, 70, "The suggestion builds on back extension")
        XCTAssertEqual(last(swapped(next, to: sldl)), 125, "Swapped in again, it has its own last time")
    }

    func testStartingNumbersComeFromTheLiftItself() throws {
        // Suggestions off: the boxes start filled in with last time's numbers.
        var state = trained(backDay(suggest: false), kg: 125, reps: 4, day: 3) { swapped($0, to: sldl) }
        XCTAssertEqual(try TrainingEngine.startSession(state, split: state.splits[0]).active?.exercises[0].sets[0].kg, 60)

        // Swapped after one set: that set is back extension's last time.
        state = trained(backDay(suggest: false), kg: 125, reps: 4, day: 3) { began in
            var began = began
            began.active!.exercises[0].sets[0] = TrainingSet(kg: 65, reps: 10, rir: 1, done: true)
            return swapped(began, to: sldl)
        }
        XCTAssertEqual(try TrainingEngine.startSession(state, split: state.splits[0]).active?.exercises[0].sets[0].kg, 65)
    }

    func testALiftSwappedForGoodDoesNotInheritTheOldOnesNumbers() throws {
        var state = backDay()
        state.splits[0].exercises[0].name = sldl
        XCTAssertNil(last(try TrainingEngine.startSession(state, split: state.splits[0])))
    }

    func testTheSameLiftInTwoPlacesKeepsItsOwnNumbers() throws {
        var state = Training.initial
        state.splits = [Split(id: "legs", name: "Legs", exercises: ["heavy", "light"].map { Exercise(id: $0, name: back, sets: [TrainingSet()]) })]
        state = trained(state, kg: 40, reps: 12, day: 0) { began in
            var began = began
            began.active!.exercises[0].sets[0] = TrainingSet(kg: 80, reps: 6, rir: 1, done: true)
            return began
        }
        state.splits[0].exercises.reverse()
        let next = try TrainingEngine.startSession(state, split: state.splits[0])
        XCTAssertEqual([last(next, at: 0), last(next, at: 1)], [40, 80])
    }

    func testRepeatingADayWithASwapKeepsTheSplit() throws {
        var state = trained(backDay(), kg: 125, reps: 4, day: 3) { swapped($0, to: sldl) }
        let day = state.sessions[0]
        let again = try TrainingEngine.startSession(state, split: Split(id: day.splitId, name: day.name, exercises: day.exercises), carryOverProvided: true)
        XCTAssertEqual(last(again), 125)
        state = again
        state = TrainingEngine.syncRoutine(state)
        XCTAssertEqual(state.splits[0].exercises.map(\.name), [back])
    }
}
