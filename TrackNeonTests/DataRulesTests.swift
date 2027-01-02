import XCTest
@testable import TrackNeon

/// Numbers from files and other apps: a wrong one is refused or left out, never saved and never a crash.
final class DataRulesTests: XCTestCase {
    private let start: Int64 = 1_750_000_000_000

    private func workout(_ id: String, start: Int64, xp: Int? = nil) -> Session {
        var s = Session(id: id, splitId: "", name: "Push", exercises: [
            Exercise(id: "e" + id, name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)]),
        ], startedAt: start, finishedAt: start + 3_600_000)
        s.xpEarned = xp
        return s
    }

    /// Apple wants this file inside the app, with a reason for each of these two uses.
    func testAppCarriesItsPrivacyFile() throws {
        let url = try XCTUnwrap(Bundle(for: TrackStore.self).url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let file = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(file["NSPrivacyTracking"] as? Bool, false)
        let uses = try XCTUnwrap(file["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(uses.compactMap { $0["NSPrivacyAccessedAPITypeReasons"] as? [String] }, [["CA92.1"], ["3B52.1"]])
    }

    /// Names and notes full of the signs a list is cut at, so a cut in the wrong place would show.
    private func longHistory(_ count: Int) -> [Session] {
        (0..<count).map { i in
            var s = workout("w\(i)", start: start + Int64(i))
            s.name = [#"Push, "heavy" ],[ },{"#, #"ends with \"#, "ดันอก 💪", ""][i % 4]
            s.notes = i % 3 == 0 ? "a\n\"],[{\\\"" : nil
            return s
        }
    }

    func testLongHistoryReadInPartsIsTheSame() throws {
        for count in [0, 1, 2, 7, 400] {
            let history = longHistory(count)
            let list = try JSONEncoder().encode(history)
            XCTAssertEqual(try HistoryReader.sessions(from: list), history, "\(count) workouts")
            for parts in [1, 3, 12, 1_000] {
                let cut = try XCTUnwrap(HistoryReader.parts(of: list, count: parts))
                XCTAssertEqual(try cut.flatMap { try JSONDecoder().decode([Session].self, from: $0) }, history, "\(count) workouts, \(parts) parts")
                if count == 400, parts > 1 { XCTAssertGreaterThan(cut.count, 1, "It was never cut") }
            }
        }
    }

    /// Damaged or oddly written files get the same answer as reading them whole.
    func testPartsNeverChangeWhatCountsAsUnreadable() throws {
        let history = longHistory(40)
        let list = try JSONEncoder().encode(history)
        let text = String(decoding: list, as: UTF8.self)
        let pretty = JSONEncoder()
        pretty.outputFormatting = .prettyPrinted
        XCTAssertEqual(try HistoryReader.sessions(from: pretty.encode(history)), history)
        XCTAssertEqual(try HistoryReader.sessions(from: Data((" " + text + "\n").utf8)), history)

        var damaged = [Data(), Data("[".utf8), Data("{}".utf8), Data((text + text).utf8), Data((text + "]").utf8),
                       Data((text.dropLast() + ",,]").utf8), Data(text.replacingOccurrences(of: #""id":"w20""#, with: #""id":20"#).utf8)]
        damaged += stride(from: 1, to: list.count, by: 97).map { list.prefix($0) }
        for bad in damaged {
            XCTAssertThrowsError(try JSONDecoder().decode([Session].self, from: bad))
            XCTAssertThrowsError(try HistoryReader.sessions(from: bad), "\(bad.count) bytes")
        }
    }

    func testPickedFileOverTheLimitIsRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        var data = Training.initial
        data.questVersion = 1
        data.sessions = [workout("a", start: start)]
        let limit = Limits.fileMB * 1024 * 1024
        var bytes = try JSONEncoder().encode(data)
        bytes.append(Data(repeating: UInt8(ascii: " "), count: limit - bytes.count))
        try bytes.write(to: url)
        XCTAssertEqual(try Backup.read(url).sessions.map(\.id), ["a"], "Exactly the limit still opens")

        bytes.append(UInt8(ascii: " "))
        try bytes.write(to: url)
        XCTAssertThrowsError(try Backup.read(url)) { XCTAssertEqual($0.localizedDescription, "Choose a file up to \(Limits.fileMB) MB.") }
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
        let back = Metrics.returnSessions([new, twin], removed: [old], minted: [])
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
    func testRepeatingAnOldDayLeavesTheSplitAlone() throws {
        var state = backDay()
        let old = state.sessions[0]
        state.splits[0].name = "Lower body"
        state.splits[0].exercises[0].sets.append(TrainingSet())
        state.splits[0].exercises.append(Exercise(id: "new", name: "Leg press", sets: [TrainingSet()]))
        let split = state.splits[0]

        var again = try TrainingEngine.startSession(state, split: Split(id: old.splitId, name: old.name, exercises: old.exercises), carryOverProvided: true)
        XCTAssertEqual(TrainingEngine.syncRoutine(again).splits[0], split)
        again.active!.exercises[0].sets[0] = TrainingSet(kg: 60, reps: 12, rir: 1, done: true)
        XCTAssertNil(try TrainingEngine.finishSession(again).sessions[0].repeats, "Only the running workout needs to know")
    }

    // MARK: - Files

    func testAFileSavedAgainInExcelImports() throws {
        let rows = ["Date,Workout Name,Exercise Name,Set Order,Weight,Reps", "2024-03-01 18:30:00,Push,Bench Press,1,80,8", "2024-03-01 18:30:00,Push,Bench Press,2,80,7"]
        for ending in ["\n", "\r\n", "\r"] {
            let found = try CsvImport.importCsv(text: rows.joined(separator: ending), existing: .initial, unit: .kg, library: [])
            XCTAssertEqual(found.sessions.first?.exercises.first?.sets.map(\.reps), [8, 7], "Line ending \(ending.debugDescription)")
        }
    }

    func testAnotherAppsFileSaysWhatTrackReads() {
        XCTAssertThrowsError(try CsvImport.importCsv(text: "Name,Amount\nMilk,2", existing: .initial, unit: .kg, library: [])) {
            XCTAssertEqual($0.localizedDescription, "Not a Strong or Hevy file.")
        }
    }

    func testTheRawLiveFileKeptAsideImports() throws {
        var live = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(backDay())) as? [String: Any])
        live.removeValue(forKey: "sessions")
        XCTAssertEqual(try Backup.parse(JSONSerialization.data(withJSONObject: live)).splits.map(\.name), ["Legs"])
        live["settings"] = "broken"
        XCTAssertThrowsError(try Backup.parse(JSONSerialization.data(withJSONObject: live)))
    }

    func testALiftWithoutWeightReadsAsReps() {
        XCTAssertEqual([0, 80].map { Format.shortSet(kg: $0, reps: 12, unit: .kg) }, ["12 reps", "80 kg × 12"])
    }

    // MARK: - Exercises added or removed today

    /// Back day with leg press removed and calf raise added while training.
    private func changedDay() throws -> Training {
        var state = backDay()
        state.splits[0].exercises.append(Exercise(id: "press", name: "Leg press", sets: [TrainingSet()]))
        state = try TrainingEngine.startSession(state, split: state.splits[0], now: start)
        XCTAssertFalse(TrainingEngine.splitListChanged(state))
        state.active!.exercises.removeAll { $0.id == "press" }
        state.active!.exercises.append(Exercise(id: "calf", name: "Calf raise", sets: [TrainingSet()]))
        return state
    }

    func testOnlyThisWorkoutKeepsTheSplitsList() throws {
        var state = try changedDay()
        state.active!.exercises[0].sets.append(TrainingSet())
        XCTAssertTrue(TrainingEngine.splitListChanged(state))
        let kept = TrainingEngine.keepSplitList(state)
        XCTAssertEqual(kept.splits[0].exercises.map(\.name), [back, "Leg press"])
        XCTAssertEqual(kept.splits[0].exercises[0].sets.count, state.active!.exercises[0].sets.count, "A set count still carries over")
        XCTAssertEqual(TrainingEngine.syncRoutine(kept).splits, kept.splits, "Finishing leaves it alone")
        XCTAssertEqual(TrainingEngine.syncRoutine(state).splits[0].exercises.map(\.name), [back, "Calf raise"], "Update split")
    }

    func testASwapOrANewOrderAsksNothing() throws {
        var state = try TrainingEngine.startSession(backDay(), split: backDay().splits[0], now: start)
        state.active!.exercises[0].sets[0] = TrainingSet(kg: 60, reps: 12, rir: 1, done: true)
        state = swapped(state, to: sldl)
        XCTAssertGreaterThan(state.active!.exercises.count, 1, "The done set stays under its own name")
        XCTAssertFalse(TrainingEngine.splitListChanged(state))

        var two = backDay()
        two.splits[0].exercises.append(Exercise(id: "press", name: "Leg press", sets: [TrainingSet()]))
        two = try TrainingEngine.startSession(two, split: two.splits[0], now: start)
        two.active!.exercises.reverse()
        XCTAssertFalse(TrainingEngine.splitListChanged(two))
        XCTAssertEqual(TrainingEngine.syncRoutine(two).splits[0].exercises.map(\.name), ["Leg press", back], "The new order still reaches the split")
    }

    func testARemovedLiftKeepsItsHistory() throws {
        var state = backDay()
        state.splits[0].exercises = [Exercise(id: "press", name: "Leg press", sets: [TrainingSet()])]
        state.splits[0].exercises.append(Exercise(id: "again", name: back, sets: [TrainingSet()]))
        let next = try TrainingEngine.startSession(state, split: state.splits[0])
        XCTAssertEqual(last(next, at: 1), 60, "Added back later, it knows last time")
    }

    // MARK: - A workout left open

    private let hour: Int64 = 3_600_000

    /// A workout begun at `start`, with its one set ticked `ticked` ms later.
    private func leftOpen(ticked: Int64?) throws -> Training {
        let began = try TrainingEngine.startSession(backDay(), split: backDay().splits[0], now: start)
        guard let ticked else { return began }
        var state = began
        state.active!.exercises[0].sets[0] = TrainingSet(kg: 60, reps: 12, rir: 1, done: true)
        return TrainingEngine.stampLogged(state, after: began, now: start + ticked)
    }

    func testAForgottenWorkoutEndsAtItsLastSet() throws {
        let state = try leftOpen(ticked: hour)
        XCTAssertNil(TrainingEngine.finishForgotten(state, now: start + 5 * hour - 1))
        let saved = try XCTUnwrap(TrainingEngine.finishForgotten(state, now: start + 14 * hour))
        XCTAssertNil(saved.active)
        XCTAssertEqual(saved.sessions[0].finishedAt, start + hour)
        XCTAssertNil(saved.sessions[0].lastLoggedAt, "Only the running workout needs to know")
    }

    func testALongWorkoutStillGoingStaysOpen() throws {
        let state = try leftOpen(ticked: 5 * hour)
        XCTAssertNil(TrainingEngine.finishForgotten(state, now: start + 6 * hour - 1))
        XCTAssertNotNil(TrainingEngine.finishForgotten(state, now: start + 6 * hour))
    }

    func testAForgottenWorkoutWithNoSetStaysOpen() throws {
        var state = try leftOpen(ticked: nil)
        state.editedAt = start
        XCTAssertNil(TrainingEngine.finishForgotten(state, now: start + 14 * hour))
    }

    func testAWorkoutBegunBeforeTheUpdateEndsAtItsLastChange() throws {
        var state = try leftOpen(ticked: hour)
        state.active!.lastLoggedAt = nil
        state.editedAt = start + 2 * hour
        XCTAssertEqual(TrainingEngine.finishForgotten(state, now: start + 14 * hour)?.sessions[0].finishedAt, start + 2 * hour)
    }

    func testFinishingSoonAfterTheLastSetEndsNow() throws {
        let state = try leftOpen(ticked: hour)
        XCTAssertEqual(try TrainingEngine.finishSession(state, now: start + hour + 60_000).sessions[0].finishedAt, start + hour + 60_000)
        XCTAssertEqual(try TrainingEngine.finishSession(state, now: start + 4 * hour).sessions[0].finishedAt, start + hour, "Finish tapped hours late")
    }

    func testTheLastSetsTimeSurvivesARestart() throws {
        let state = try leftOpen(ticked: hour)
        let back = try JSONDecoder().decode(Training.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back.active?.lastLoggedAt, start + hour)
        var unticked = state
        unticked.active!.exercises[0].sets[0].done = false
        XCTAssertEqual(TrainingEngine.stampLogged(unticked, after: state, now: start + 9 * hour).active?.lastLoggedAt, start + hour)
    }

    // MARK: - On an assisted lift the weight is help, so less of it is better

    private let assisted = "Assisted pull-up"

    private func pullUps(_ id: String, help: Double, reps: Int = 8, day: Int64) -> Session {
        let began = start + day * 86_400_000
        return Session(id: id, splitId: "legs", name: "Pull", exercises: [
            Exercise(id: "e" + id, name: assisted, sets: [TrainingSet(kg: help, reps: reps, rir: 1, done: true)]),
        ], startedAt: began, finishedAt: began + 3_600_000)
    }

    func testLessHelpIsTheNewBest() throws {
        let easier = [pullUps("a", help: 30, day: 0), pullUps("b", help: 40, day: 1)]
        XCTAssertEqual(Metrics.freshBestIds(easier, session: easier[1]), [])
        XCTAssertEqual(Metrics.improvements(easier).count, 0)
        XCTAssertEqual(Metrics.personalRecords(easier).map(\.kg), [30])

        let harder = [pullUps("a", help: 30, day: 0), pullUps("b", help: 20, day: 1)]
        XCTAssertEqual(Metrics.freshBestIds(harder, session: harder[1]), ["eb"])
        XCTAssertEqual(Metrics.improvements(harder).map(\.after.kg), [20])
    }

    func testHelpIsNeverTheHeaviestLiftOfTheMonth() throws {
        var day = pullUps("a", help: 90, day: 0)
        day.exercises.append(Exercise(id: "bench", name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 1, done: true)]))
        let when = Calendar.current.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(day.finishedAt!) / 1000))
        let recap = try XCTUnwrap(MonthRecap.compute([day], year: when.year!, month: when.month!))
        XCTAssertEqual(recap.lift?.exercise, "Bench press")
        XCTAssertEqual(WorkoutShare.lines([day], session: day, unit: .kg).topLifts.first?.name, "Bench press")
    }

    func testSuggestionsTakeHelpAway() throws {
        func target(help: Double, reps: Int, rir: Int = 1, doneToday: Bool = false) -> SuggestedSets.Target? {
            var state = Training.initial
            state.settings.adapt = true
            state.settings.steps = [LiftDetection.shared.exerciseKey(assisted): 5]
            if !doneToday { state.sessions = [pullUps("a", help: help, reps: reps, day: 0)] }
            var ex = Exercise(id: "ea", name: assisted, sets: [TrainingSet()])
            if doneToday { ex.sets.insert(TrainingSet(kg: help, reps: reps, rir: rir, done: true), at: 0) }
            let active = Session(id: "now", splitId: "legs", name: "Pull", exercises: [ex], startedAt: start)
            return SuggestedSets.HintContext(sessions: state.sessions, splitId: "legs")
                .target(for: ex, at: doneToday ? 1 : 0, sessions: state.sessions, active: active, settings: state.settings)
        }
        XCTAssertEqual(target(help: 30, reps: 12)?.kg, 25, "Reached the goal last time: less help")
        XCTAssertEqual(target(help: 30, reps: 12, doneToday: true)?.kg, 25, "Reached it today: less help")
        XCTAssertEqual(target(help: 30, reps: 5, rir: 0, doneToday: true)?.kg, 35, "A rough set: more help")
        XCTAssertEqual(target(help: 3, reps: 12)?.kg, 0, "Never below none")
        for today in [false, true] {
            XCTAssertEqual(target(help: 0, reps: 12, doneToday: today)?.reps, 13, "No help left to take away: one more rep")
        }
    }

    func testAddingABackupBringsMusclesAndStepsPickedThere() throws {
        var here = Training.initial, backup = Training.initial
        here.settings.lifts = ["mine": "Chest"]
        backup.settings.lifts = ["mine": "Back", "theirs": "Biceps"]
        here.settings.steps = ["mine": 5]
        backup.settings.steps = ["mine": 1, "theirs": 2]
        let merged = try Backup.addFromBackup(here: here, backup: backup)
        XCTAssertEqual(merged.settings.lifts, ["mine": "Chest", "theirs": "Biceps"])
        XCTAssertEqual(merged.settings.steps, ["mine": 5, "theirs": 2])
    }
    func testBodyOnlyGoesByTheLiftHoweverItIsSpelled() {
        let day = trained(backDay(), kg: 0, reps: 12, day: 1) { self.swapped($0, to: "Cable crunch") }
        let hints = SuggestedSets.HintContext(sessions: day.sessions, splitId: "legs")
        XCTAssertTrue(hints.isRepsOnly("Cable crunch"))
        XCTAssertTrue(hints.isRepsOnly("Cablecrunch"))
    }

    func testHistoryDatesWorkInEitherOrder() {
        let days = [pullUps("a", help: 30, day: 0), pullUps("b", help: 30, day: 1), pullUps("c", help: 30, day: 5)]
        let first = Metrics.dayKey(days[0].finishedAt!), second = Metrics.dayKey(days[1].finishedAt!)
        XCTAssertEqual(Metrics.filterHistorySessions(days, query: "", from: first, to: second).count, 2)
        XCTAssertEqual(Metrics.filterHistorySessions(days, query: "", from: second, to: first).count, 2)
    }

    /// Clocks in São Paulo went forward at midnight on Sunday 20 October 2013, so that day began at 01:00.
    func testAWeekStaysWholeWhereClocksChangeAtMidnight() {
        let zone = NSTimeZone.default
        defer { NSTimeZone.default = zone }
        NSTimeZone.default = TimeZone(identifier: "America/Sao_Paulo")!
        func noon(_ day: Int) -> Int64 {
            Int64(Calendar.current.date(from: DateComponents(year: 2013, month: 10, day: day, hour: 12))!.timeIntervalSince1970 * 1000)
        }
        let days = [9, 15, 20].map { day in
            Session(id: "d\(day)", splitId: "legs", name: "Pull", exercises: [], startedAt: noon(day) - 1000, finishedAt: noon(day))
        }
        XCTAssertEqual(Metrics.weekStart(noon(20)), Metrics.weekStart(noon(15)))
        XCTAssertEqual(Metrics.weeklyStreak(days, at: noon(20)), 2)
        XCTAssertEqual(Metrics.weeklySessions(days, at: noon(20)).count, 2)
    }
}
