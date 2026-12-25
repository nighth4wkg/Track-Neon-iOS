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
}
