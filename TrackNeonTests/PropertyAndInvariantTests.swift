import UIKit
import XCTest
@testable import TrackNeon

/// Workout pages the tests put on screen. One can outlive its window and keep redrawing.
@MainActor
private let shownPages = NSHashTable<WorkoutViewController>.weakObjects()

/// Leaves demo mode, captures both the real state behind demo mode and any active demo state,
/// and returns a restore closure that puts the real state back first and re-enters demo mode if needed.
@MainActor
private func beginIsolatedStore() -> () -> Void {
    // The last test's page would write its own open exercise into this one
    shownPages.allObjects.forEach { $0.isExiting = true }
    let wasDemo = TrackStore.shared.isDemoMode
    let savedDemo = wasDemo ? TrackStore.shared.state : nil
    if wasDemo { TrackStore.shared.endDemo() }
    let savedReal = TrackStore.shared.state
    return {
        RestAlert.cancel()
        RestLive.end()
        TrackStore.shared.commit { _ in savedReal }
        if let demo = savedDemo { TrackStore.shared.beginDemo(demo) }
    }
}

final class PropertyAndInvariantTests: XCTestCase {

    private func makeExercise(_ name: String, sets count: Int) -> Exercise {
        var ex = Sets.withSets(Sets.newExercise(name))
        while Sets.setCount(ex.sets) < count { ex.sets = Sets.addSet(ex) }
        return ex
    }

    // MARK: - Invariant 1: Sets unilateral pairing & set-count conservation
    func testProperty_SetsUnilateralConservation() {
        var rng = SeededRNG(seed: 101)
        let names = ["Bench press", "Single-arm row", "One-arm cable curl", "Leg press", "Unilateral leg extension"]

        for _ in 0..<200 {
            let name = rng.pick(names)
            var ex = makeExercise(name, sets: rng.int(in: 1...5))
            let unilateral = Sets.usesSides(ex)
            let initialCount = Sets.setCount(ex.sets)

            // Add a set: setCount grows by exactly 1; unilateral adds a complete L/R pair
            ex.sets = Sets.addSet(ex)
            XCTAssertEqual(Sets.setCount(ex.sets), initialCount + 1)
            if unilateral {
                XCTAssertEqual(ex.sets.count % 2, 0, "Unilateral sets must always stay paired")
            }
            XCTAssertEqual(Sets.setLabels(ex.sets).count, ex.sets.count)

            // Randomly mark sets done and verify 0 <= doneCount <= setCount
            for i in ex.sets.indices where rng.bool() {
                ex.sets[i].done = true
            }
            let done = Sets.doneCount(ex.sets)
            XCTAssertGreaterThanOrEqual(done, 0)
            XCTAssertLessThanOrEqual(done, Sets.setCount(ex.sets))

            // Remove a random set group: setCount shrinks by exactly 1 and leaves no orphan half-pair
            let victim = rng.pick(ex.sets).id
            let beforeRem = Sets.setCount(ex.sets)
            ex.sets = Sets.removingGroup(ex.sets, containing: victim)
            XCTAssertEqual(Sets.setCount(ex.sets), beforeRem - 1)
            if unilateral {
                XCTAssertEqual(ex.sets.count % 2, 0, "removingGroup must never leave an orphan L/R half-pair")
            }
        }
    }

    // MARK: - Invariant 2: TrainingEngine closure under validateTraining + empty RIR -> 0 + session preservation
    func testProperty_TrainingEngineLifecycleAndValidationClosure() throws {
        var rng = SeededRNG(seed: 202)
        let lifts = ["Bench press", "Barbell squat", "Single-arm row", "Lat pulldown", "Pull-up"]
        let baseNow: Int64 = 1_760_000_000_000

        for trial in 0..<120 {
            let exCount = rng.int(in: 1...4)
            let splitExercises = (0..<exCount).map { _ in
                makeExercise(rng.pick(lifts), sets: rng.int(in: 1...3))
            }
            let split = Split(id: "sp_\(trial)", name: "Split \(trial)", exercises: splitExercises)
            var state = Training.initial
            state.splits = [split]

            // Start session
            let startTs = baseNow + Int64(trial) * 86_400_000
            state = try TrainingEngine.startSession(state, split: split, now: startTs)
            try validateTraining(state)

            // Complete at least 1 set with random weights/reps and empty (nil) RIR -> must normalize to 0
            guard var active = state.active else { XCTFail("active must exist"); return }
            for ei in active.exercises.indices {
                for si in active.exercises[ei].sets.indices {
                    var s = active.exercises[ei].sets[si]
                    s.kg = Double(rng.int(in: 10...140))
                    s.reps = rng.int(in: 1...15)
                    s.rir = rng.bool() ? nil : rng.int(in: 0...4)
                    let toggled = try TrainingEngine.toggleDone(s, bodyweight: false, unit: .kg)
                    XCTAssertTrue(toggled.done)
                    XCTAssertEqual(toggled.rir, s.rir ?? 0, "Empty RIR must normalize to 0 on toggleDone")
                    active.exercises[ei].sets[si] = toggled
                }
            }
            state.active = active
            try validateTraining(state)

            // Finish session
            let finishTs = startTs + Int64(rng.int(in: 5...90)) * 60_000
            let prevSessionCount = state.sessions.count
            let finished = try TrainingEngine.finishSession(state, now: finishTs)
            try validateTraining(finished)
            XCTAssertNil(finished.active)
            XCTAssertEqual(finished.sessions.count, prevSessionCount + 1)
            XCTAssertGreaterThan(Metrics.sessionMinutes(finished.sessions[0]), 0)

            // Edit history session preserves other sessions & validates cleanly
            let editedRes = Metrics.editHistorySession(finished.sessions, id: finished.sessions[0].id, exercises: finished.sessions[0].exercises)
            XCTAssertNotNil(editedRes.before)
            var afterEdit = finished
            afterEdit.sessions = editedRes.sessions
            try validateTraining(afterEdit)
        }
    }

    // MARK: - Invariant 3: Shared split round-trip & boundary rejection
    func testProperty_BackupSplitRoundTripAndValidationRejection() throws {
        var rng = SeededRNG(seed: 303)
        let lifts = ["Bench press", "Single-arm row", "Cable fly", "Leg press", "Lateral raise"]

        for trial in 0..<100 {
            let exs = (0..<rng.int(in: 1...5)).map { _ in
                makeExercise(rng.pick(lifts), sets: rng.int(in: 1...4))
            }
            let split = Split(id: "s\(trial)", name: "Push \(trial)", exercises: exs)
            let encoded = Backup.encodeSplit(split)
            let parsed = try Backup.parseSharedSplit(encoded)
            XCTAssertEqual(parsed.name, split.name)
            XCTAssertEqual(parsed.exercises.count, split.exercises.count)
            for (orig, dec) in zip(split.exercises, parsed.exercises) {
                XCTAssertEqual(Sets.setCount(dec.sets), Sets.setCount(orig.sets))
                XCTAssertEqual(Sets.usesSides(dec), Sets.usesSides(orig))
            }
        }

        // Extreme dates and out-of-range settings must always be rejected
        let badTimestamps: [(Int64, Int64)] = [
            (Int64.min / 2, Int64.max / 2),
            (Limits.minTimestamp - 1, 1000),
            (1_760_000_000_000, 1_750_000_000_000), // finished before started
        ]
        for (st, fin) in badTimestamps {
            var bad = Training.initial
            bad.sessions = [Session(id: "bad", splitId: "sp", name: "Bad", exercises: [
                Exercise(name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 1, done: true)]),
            ], startedAt: st, finishedAt: fin)]
            XCTAssertThrowsError(try validateTraining(bad))
        }
    }

    // MARK: - Invariant 4: CsvImport fuzzer (never crashes, skips warmups, validates output)
    func testProperty_CsvImportFuzzerNeverCrashesAndSkipsWarmups() {
        var rng = SeededRNG(seed: 404)
        let lifts = ["Bench Press (Barbell)", "Single-Arm Dumbbell Row", "Lat Pulldown (Cable)", "Squat (Barbell)"]
        let warmKinds = ["W", "warmup", "warm-up"]

        for trial in 0..<80 {
            let sep = rng.bool() ? "," : ";"
            let isHevy = rng.bool()
            var lines: [String] = []
            if isHevy {
                lines.append(["title", "start_time", "end_time", "exercise_title", "set_type", "weight_kg", "reps", "rpe"].joined(separator: sep))
            } else {
                lines.append(["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight (kg)", "Reps", "RPE"].joined(separator: sep))
            }
            var expectedWorkingRows = 0
            let rowCount = rng.int(in: 2...12)
            for r in 0..<rowCount {
                let lift = rng.pick(lifts)
                let isWarm = rng.int(in: 0...4) == 0
                let w = rng.int(in: 20...140)
                let reps = rng.int(in: 3...15)
                if !isWarm { expectedWorkingRows += 1 }
                if isHevy {
                    let kind = isWarm ? rng.pick(warmKinds) : "normal"
                    let fields = ["\"Workout \(trial)\"", "\"14 Oct 2026, 18:00\"", "\"14 Oct 2026, 19:00\"", "\"\(lift)\"", kind, "\(w)", "\(reps)", "8.5"]
                    lines.append(fields.joined(separator: sep))
                } else {
                    let kind = isWarm ? "W" : "\(r + 1)"
                    lines.append(["2026-10-14 18:00:00", "Workout \(trial)", "60m", lift, kind, "\(w)", "\(reps)", "8.5"].joined(separator: sep))
                }
            }
            let csv = lines.joined(separator: "\n")
            if expectedWorkingRows > 0 {
                do {
                    let res = try CsvImport.importCsv(text: csv, existing: .initial, unit: .kg, library: LiftDetection.shared.withOwnNames(.initial))
                    XCTAssertEqual(res.sessions.count, 1)
                    XCTAssertEqual(res.sets, expectedWorkingRows, "Warm-up sets must be excluded from imported set count")
                    let order = res.names.map { ($0.sets, $0.name) }
                    XCTAssertTrue(zip(order, order.dropFirst()).allSatisfy { ($1.0, $0.1) < ($0.0, $1.1) }, "Most sets first, equal counts by name, the same on every launch")
                    var candidate = Training.initial
                    candidate.sessions = res.sessions
                    try validateTraining(candidate)
                } catch {
                    XCTFail("Valid randomized CSV failed on trial \(trial): \(error)")
                }
            }
        }

        // Malformed / garbage inputs must throw cleanly, never crash
        for garbage in ["", ",,,", "Date,Workout Name\nbad", "\"unterminated,quote\n1,2,3", "title,start_time,exercise_title,reps,weight_kg\nA,not-a-date,Bench,8,60"] {
            XCTAssertThrowsError(try CsvImport.importCsv(text: garbage, existing: .initial, unit: .kg, library: []))
        }
    }

    // MARK: - Invariant 5: LiftDetection.exerciseKey equivalence & legacy choiceFor fallback
    func testProperty_ExerciseKeyEquivalence() {
        var rng = SeededRNG(seed: 505)
        let bases = ["Bench press", "Incline dumbbell press", "Lat pulldown", "Single-arm row", "Leg press"]
        for base in bases {
            let expected = LiftDetection.shared.exerciseKey(base)
            for _ in 0..<25 {
                var variant = base
                if rng.bool() { variant = variant.uppercased() }
                if rng.bool() { variant = variant.replacingOccurrences(of: " ", with: "") }
                if rng.bool() { variant = variant.replacingOccurrences(of: " ", with: "-") }
                if rng.bool() { variant = "  \(variant)  " }
                XCTAssertEqual(LiftDetection.shared.exerciseKey(variant), expected, "Mismatch for variant: \(variant)")
                XCTAssertEqual(LiftDetection.shared.choiceFor(variant, choices: [base.lowercased(): "Chest"]), "Chest")
            }
        }
    }

    // MARK: - Invariant 6: MuscleRanks overallRank bounds & monotonicity
    func testProperty_OverallRankBoundsAndMonotonicity() {
        var rng = SeededRNG(seed: 606)
        let topIdx = MuscleRanks.ranks.count - 1
        let dummyBest = BestRankLift(exercise: "Bench press", kg: 80, reps: 8, kind: .weight)

        for _ in 0..<150 {
            let n = rng.int(in: 1...5)
            var list = (0..<n).map { i -> MuscleRank in
                let r = rng.int(in: 0...topIdx)
                let p = r == topIdx ? 1.0 : rng.double(in: 0.0...0.99)
                return MuscleRank(muscle: "M\(i)", rank: r, progress: p, best: dummyBest, next: nil)
            }
            let (ov1, pt1) = MuscleRanks.overallRank(list)
            XCTAssertGreaterThanOrEqual(ov1, 0)
            XCTAssertLessThanOrEqual(ov1, topIdx)
            XCTAssertGreaterThanOrEqual(pt1, 0)
            XCTAssertLessThanOrEqual(pt1, 1.0)

            // Increasing any muscle's rank must never decrease overall score
            let bumpIdx = rng.int(in: 0...(n - 1))
            if list[bumpIdx].rank < topIdx {
                let cur = list[bumpIdx]
                list[bumpIdx] = MuscleRank(muscle: cur.muscle, rank: cur.rank + 1, progress: cur.progress, best: cur.best, next: nil)
                let (ov2, pt2) = MuscleRanks.overallRank(list)
                XCTAssertGreaterThanOrEqual(Double(ov2) + pt2 + 1e-9, Double(ov1) + pt1, "Overall rank must be monotone")
            }
        }
    }

    // MARK: - Invariant 7: StackReorderController finger-glue across random list sizes & lifts
    @MainActor
    func testProperty_ReorderFingerGlueAcrossShortAndLongLists() {
        var rng = SeededRNG(seed: 707)
        for _ in 0..<40 {
            let count = rng.int(in: 2...8)
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = Tokens.Space.s3
            stack.frame = CGRect(x: 0, y: 0, width: 361, height: CGFloat(count) * 76)
            var rows: [ArrangeRowView] = []
            for i in 0..<count {
                let r = ArrangeRowView(id: "e\(i)", name: "Lift \(i)", detail: "3 sets") { _, _ in }
                stack.addArrangedSubview(r)
                rows.append(r)
            }
            stack.layoutIfNeeded()

            let pickedIdx = rng.int(in: 0...(count - 1))
            let lift = CGFloat(rng.int(in: 0...300))
            let rc = StackReorderController(stack: stack) { _, _ in }
            rc.beginDrag(row: rows[pickedIdx], fingerWindowY: 450, initialLift: lift)
            XCTAssertEqual(rows[pickedIdx].transform.ty, lift, accuracy: 0.5, "Row must start glued at initialLift=\(lift) for count=\(count)")

            // Halfway back to its own slot: always inside the list, so the row moves exactly as far as the finger
            rc.updateDrag(fingerWindowY: 450 - lift / 2)
            XCTAssertEqual(rows[pickedIdx].transform.ty, lift / 2, accuracy: 0.5, "Row must move with the finger, initialLift=\(lift) count=\(count)")
            if pickedIdx > 0 {
                let above = -rows[0].bounds.height / 2
                rc.updateDrag(fingerWindowY: 450 - lift + above)
                XCTAssertEqual(rows[pickedIdx].transform.ty, above, accuracy: 0.5, "Row must also move above its own slot, initialLift=\(lift) count=\(count)")
            }
            rc.endDrag(onSettled: nil)
        }
    }

    // MARK: - Invariant 8: ShareSheet layout across all iPhone widths (375 SE, 393 Pro, 430 Pro Max)
    @MainActor
    func testProperty_ShareSheetLayoutAcrossAllPhoneWidths() throws {
        let sizes: [CGSize] = [
            CGSize(width: 375, height: 667), // iPhone SE
            CGSize(width: 393, height: 852), // iPhone 15/16 Pro
            CGSize(width: 430, height: 932), // iPhone Pro Max
        ]
        let expectedCompactH = Tokens.Size.compact + 2 * Tokens.Space.s1
        let dummyPhoto = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in }

        for size in sizes {
            let bwSeg = SegControl(options: ["Hide", "Show"], selected: 0, compact: true)
            let bwRow = ListRowButton(title: "Bodyweight", trailingView: bwSeg, minHeight: Tokens.Size.row)
            let sheet = ShareSheetController(title: "Share rank", subtitle: "Overall", extraRow: bwRow, extraSeg: bwSeg) {
                ShareCard.month(.init(top: "NOVEMBER 2026", label: "VOLUME", volume: "0", unit: "kg", facts: []))
            }
            sheet.view.frame = CGRect(origin: .zero, size: size)
            sheet.view.setNeedsLayout()
            sheet.view.layoutIfNeeded()

            // Dark -> Clear -> Pick photo -> Clear photo
            for step in 0..<3 {
                if step == 1 {
                    sheet.bgSeg.selectedIndex = 1
                    sheet.bgSeg.onChange?(1)
                } else if step == 2 {
                    sheet.setPickedPhoto(dummyPhoto)
                }
                sheet.view.setNeedsLayout()
                sheet.view.layoutIfNeeded()

                XCTAssertEqual(sheet.bgSeg.bounds.height, expectedCompactH, accuracy: 0.5)
                XCTAssertEqual(bwSeg.bounds.height, expectedCompactH, accuracy: 0.5)
                XCTAssertEqual(bwSeg.bounds.width, sheet.bgSeg.bounds.width, accuracy: 0.5)
                let settingsMaxY = sheet.settingsHost.convert(sheet.settingsHost.bounds, to: sheet.surface).maxY
                let footMinY = sheet.footContainer.convert(sheet.footContainer.bounds, to: sheet.surface).minY
                XCTAssertLessThanOrEqual(settingsMaxY, footMinY + 0.5, "Settings overlapped footer at \(size) step \(step)")
                if step >= 1 {
                    XCTAssertFalse(sheet.photoRowWrap.isHidden)
                    let photoRow = try XCTUnwrap((sheet.photoRowWrap as? UIStackView)?.arrangedSubviews.compactMap { $0 as? ListRowButton }.first)
                    XCTAssertLessThanOrEqual(photoRow.titleLabel.bounds.height, 26, "Photo wrapped at \(size) step \(step)")
                }
            }
        }

        // The Photos pill beside the switches is as tall as they are
        let pill = PillButton(style: .secondary, title: "Photos", compact: true)
        XCTAssertEqual(pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height, expectedCompactH, accuracy: 0.5)
    }

    // MARK: - Regression: ExerciseCardView must never get stuck with alpha == 0 after offscreen or interrupted toggle
    @MainActor
    func testRegression_ExerciseCardNeverStuckInvisibleAfterToggle() {
        let ex = makeExercise("Bench press", sets: 2)
        let card = ExerciseCardView(exerciseId: ex.id)
        let cbs = ExerciseCardView.Callbacks(
            onOpen: {}, onOptions: {}, onEditSetupNote: {}, onRemoveExercise: {},
            onArmHeader: { _ in }, onArmSet: { _, _ in }, onRemoveSet: { _ in }, onAddSet: {},
            onWhySet: { _, _, _ in }, onEditSet: { _, _, _, _ in }, onToggleSet: { _, _, _, _, _ in }
        )
        func makeCfg(expanded: Bool) -> ExerciseCardView.Config {
            ExerciseCardView.Config(
                exercise: ex, index: 0, isExpanded: expanded, isCurrent: true,
                unit: .kg, restSeconds: 180, autoLog: true, muscle: "Chest", lastFirst: nil,
                prKg: nil, bodyOnly: false, repsOnly: false, step: 2.5, setupNote: nil,
                armedHeader: false, armedSetId: nil, justCompletedSetId: nil,
                lastSetText: { _ in nil }, lastSetObj: { _ in nil }, suggested: { _ in nil }
            )
        }
        // Start closed, then toggle open with animateToggle=true, then finishToggleVisibility without applyToggleAlphas
        // (simulates view.window == nil, maxDist < 1, or interrupted UIViewPropertyAnimator)
        card.configure(makeCfg(expanded: false), callbacks: cbs, animateToggle: false)
        card.configure(makeCfg(expanded: true), callbacks: cbs, animateToggle: true)
        card.finishToggleVisibility()

        // Every visible subview in clip must have alpha == 1 (never stuck invisible)
        let clip = card.subviews.last!
        let visibleSubs = clip.subviews.filter { !$0.isHidden }
        XCTAssertFalse(visibleSubs.isEmpty)
        for v in visibleSubs {
            XCTAssertEqual(v.alpha, 1, accuracy: 0.01, "Visible card subview got stuck at alpha=\(v.alpha)")
        }

        // Non-bodyweight lifts like 45-degree back extension must require weight when checking
        XCTAssertFalse(LiftDetection.shared.isBodyweight("45-degree back extension"))
        XCTAssertTrue(LiftDetection.shared.isBodyweight("Pull-up"))
        XCTAssertThrowsError(try TrainingEngine.toggleDone(TrainingSet(kg: nil, reps: 10, rir: 0, done: false), bodyweight: false, unit: .kg))

        // Numeric SunkField replaces existing value on first keystroke without highlight, then appends normally
        let numField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)
        numField.text = "7"
        numField.sendActions(for: .editingDidBegin)
        let firstAllow = numField.textField(numField, shouldChangeCharactersIn: NSRange(location: 1, length: 0), replacementString: "1")
        XCTAssertFalse(firstAllow)
        XCTAssertEqual(numField.text, "1")
        let secondAllow = numField.textField(numField, shouldChangeCharactersIn: NSRange(location: 1, length: 0), replacementString: "0")
        XCTAssertTrue(secondAllow)
    }

    // MARK: - Regressions for Claude Shortcut Audit (A3, A4 Buddhist, A5 lb, B1, C3 unit-switch race, TrackSwitch)
    @MainActor
    func testRegressions_ClaudeAuditFixes() throws {
        // A4: CsvImport.parseTime parses Gregorian years (lint enforces Calendar(identifier: .gregorian))
        let tz = TimeZone(identifier: "Asia/Bangkok") ?? .current
        let ms = try XCTUnwrap(CsvImport.parseTime("2024-03-01 18:30:00", timeZone: tz))
        let namedMs = try XCTUnwrap(CsvImport.parseTime("1 Mar 2024, 18:30", timeZone: tz))
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = tz
        XCTAssertEqual(greg.component(.year, from: Date(timeIntervalSince1970: Double(ms) / 1000)), 2024)
        XCTAssertEqual(greg.component(.year, from: Date(timeIntervalSince1970: Double(namedMs) / 1000)), 2024)

        // A5: Learned lb weight step preserves exact 5 lb / 2.5 lb / 10 lb increments
        let now = nowMs()
        let lbSessions = [100.0, 105.0, 110.0, 115.0].enumerated().map { idx, lb in
            Session(id: "lb\(idx)", splitId: "sp", name: "Push", exercises: [
                Exercise(name: "Bench press", sets: [TrainingSet(kg: lb / Limits.lbPerKg, reps: 8, rir: 1, done: true)]),
            ], startedAt: now - Int64(idx + 1) * 86_400_000, finishedAt: now - Int64(idx + 1) * 86_400_000 + 3_600_000)
        }
        let stepKg = SuggestedSets.weightStep(sessions: lbSessions, name: "Bench press", unit: .lb, currentKg: 110.0 / Limits.lbPerKg)
        XCTAssertEqual(stepKg * Limits.lbPerKg, 5.0, accuracy: 0.02, "Learned 5 lb step must stay 5.0 lb, not 4.96 lb")

        // A3: Swap > Always with a 140-char name clamps the split & active exercise so validateTraining still passes
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let targetEx = Exercise(id: "ex_a3", name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: false)])
        let splitA3 = Split(id: "sp_a3", name: "Push", exercises: [targetEx])
        let activeA3 = Session(id: "sess_a3", splitId: splitA3.id, name: splitA3.name, exercises: [targetEx], startedAt: now)
        var stateA3 = Training.initial
        stateA3.splits = [splitA3]
        stateA3.active = activeA3
        TrackStore.shared.commit { _ in stateA3 }
        let workoutVC = WorkoutViewController()
        workoutVC.swapFor = .split
        workoutVC.performSwap(target: targetEx, newName: String(repeating: "A", count: 140), inSplit: true, confirm: false)
        XCTAssertEqual(TrackStore.shared.state.splits.first?.exercises.first?.name.count, Limits.name)
        XCTAssertEqual(TrackStore.shared.state.active?.exercises.first?.name.count, Limits.name)
        XCTAssertNoThrow(try validateTraining(TrackStore.shared.state), "Swap > Always with >100-char name must still pass validateTraining")

        // C7: unreadableFiles() exports main + extra copies with unchanged bytes so Backup.parse still accepts a {"live","sessions"} main copy
        let tmpDir = try temporaryFolder()
        let liveObj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Training.initial))
        let mainBytes = try JSONSerialization.data(withJSONObject: ["live": liveObj, "sessions": []], options: [.sortedKeys])
        let extraBytes = Data("{\"corrupt\":true}".utf8)
        try mainBytes.write(to: tmpDir.appendingPathComponent("track-neon-unreadable.json"))
        try extraBytes.write(to: tmpDir.appendingPathComponent("track-neon-unreadable-1700000000000.json"))
        let c7Store = TrackStore(directory: tmpDir)
        let exported = c7Store.unreadableFiles()
        XCTAssertEqual(exported.count, 2, "Main copy and extra copy must be exported as separate files")
        XCTAssertEqual(exported[0].data, mainBytes, "Main copy bytes must be unchanged")
        XCTAssertEqual(exported[1].data, extraBytes, "Extra copy bytes must be unchanged")
        XCTAssertNoThrow(try Backup.parse(exported[0].data), "Valid {live,sessions} main copy must still pass Backup.parse")

        // TrackSwitch: toggling updates isOn and VoiceOver accessibilityValue
        let sw = TrackSwitch(isOn: false)
        XCTAssertEqual(sw.accessibilityValue, "Off")
        sw.setOn(true, animated: false)
        XCTAssertTrue(sw.isOn)
        XCTAssertEqual(sw.accessibilityValue, "On")

        // C3 (#2): Toggling kg/lb disables Import button immediately while off-main re-read runs
        let csv = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,RPE\n2024-03-01 18:00:00,Push,45m,Bench Press (Barbell),1,100,8,9"
        let found = try CsvImport.importCsv(text: csv, existing: .initial, unit: .kg, library: [])
        let importVC = CsvImportSheetController()
        _ = importVC.view
        importVC.showPreview(fileName: "strong.csv", rawText: csv, found: found)
        XCTAssertTrue(importVC.previewImportBtn?.isEnabled == true)
        importVC.previewUnitSeg?.onChange?(1)
        XCTAssertFalse(importVC.previewImportBtn?.isEnabled ?? true, "Import button must disable while kg/lb re-read is in flight")
    }

    // MARK: - Feature #1: Import -> See Your Rank + shared MuscleRanks.overallRank & closestWin
    @MainActor
    func testImportRankRevealAndClosestWin() {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let sess = Session(
            id: "s_imp_rank",
            splitId: "sp_imp",
            name: "Push",
            exercises: [
                Exercise(name: "Bench press", sets: [TrainingSet(kg: 90, reps: 8, rir: 1, done: true)]),
                Exercise(name: "Back squat", sets: [TrainingSet(kg: 110, reps: 8, rir: 1, done: true)]),
            ],
            startedAt: now - 3_600_000,
            finishedAt: now
        )
        var st = Training.initial
        st.sessions = [sess]
        st.settings.bodyweight = nil
        TrackStore.shared.commit { _ in st }

        let ranked = MuscleRanks.compute([sess], bodyweightKg: 76, choices: [:]).filter { $0.best != nil }
        XCTAssertFalse(ranked.isEmpty)
        let closest = MuscleRanks.closestWin(ranked)
        XCTAssertNotNil(closest)
        XCTAssertEqual(closest?.progress, ranked.filter { $0.next != nil }.map(\.progress).max())

        let found = CsvImportResult(app: .strong, sessions: [sess], skipped: 0, capped: 0, bad: 0, sets: 2, unit: .kg, range: (now, now), names: [])
        let vc = CsvImportSheetController()
        _ = vc.view

        func allLabels(in v: UIView) -> [String] {
            var out: [String] = []
            if let l = v as? UILabel, let t = l.text { out.append(t) }
            if let b = v as? UIControl, let a = b.accessibilityLabel { out.append(a) }
            for sub in v.subviews { out.append(contentsOf: allLabels(in: sub)) }
            return out
        }

        // Without bodyweight: shows bodyweight form ("Unlock your ranks"), not rank card yet
        vc.showDone(fileName: "strong.csv", found: found, added: 1)
        let noBwLabels = allLabels(in: vc.bodyStack)
        XCTAssertTrue(noBwLabels.contains("Unlock your ranks"), "Imported sheet without bodyweight must show bodyweight form")
        XCTAssertFalse(noBwLabels.contains("See your Rank"), "See your Rank must not appear before bodyweight is saved")

        // After bodyweight saved: reveals rank card and both See your Rank + See History buttons
        TrackStore.shared.commit { s in var n = s; n.settings.bodyweight = 76; return n }
        vc.showDone(fileName: "strong.csv", found: found, added: 1)
        let withBwLabels = allLabels(in: vc.bodyStack)
        XCTAssertTrue(withBwLabels.contains("Your rank"), "Imported sheet with bodyweight must reveal rank card")
        let winTitle = closest.map(MuscleRanks.closestWinTitle) ?? ""
        XCTAssertTrue(withBwLabels.contains { $0.hasPrefix(winTitle) }, "Import names the closest win the way the Rank page does")
        XCTAssertTrue(withBwLabels.contains("See your Rank"), "Imported sheet with rank must offer See your Rank")
        XCTAssertTrue(withBwLabels.contains("See History"), "Imported sheet must keep See History")
    }

    // MARK: - Feature #1 Polish: Only one green button at a time on Imported bodyweight form
    @MainActor
    func testImportBodyweightPrimarySwap() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let sess = Session(
            id: "s_imp_swap",
            splitId: "sp_swap",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 90, reps: 8, rir: 1, done: true)])],
            startedAt: now - 3_600_000,
            finishedAt: now
        )
        var st = Training.initial
        st.sessions = [sess]
        st.settings.bodyweight = nil
        TrackStore.shared.commit { _ in st }

        let found = CsvImportResult(app: .strong, sessions: [sess], skipped: 0, capped: 0, bad: 0, sets: 1, unit: .kg, range: (now, now), names: [])
        let vc = CsvImportSheetController()
        _ = vc.view
        vc.showDone(fileName: "strong.csv", found: found, added: 1)

        let field = try XCTUnwrap(subviews(SunkField.self, in: vc.bodyStack).first)
        let pills = subviews(PillButton.self, in: vc.bodyStack)
        let saveBtn = try XCTUnwrap(pills.first { $0.title == "Save" })
        let seeHistoryBtn = try XCTUnwrap(pills.first { $0.title == "See History" })

        // Empty: Save stays .primary but disabled with neutral .control surface; See History is green (.primary)
        XCTAssertEqual(saveBtn.currentStyle, .primary, "Empty bodyweight Save must keep primary style")
        XCTAssertFalse(saveBtn.isEnabled, "Empty bodyweight Save must be disabled")
        XCTAssertEqual(saveBtn.bgView.surfaceKind, .control, "Disabled primary Save must render with neutral control surface")
        XCTAssertEqual(seeHistoryBtn.currentStyle, .primary, "See History must be primary green while Save is empty")
        XCTAssertEqual(seeHistoryBtn.bgView.surfaceKind, .green, "See History must be the only green button while Save is empty")

        // Valid weight: Save turns green (enabled), See History turns grey (secondary)
        field.text = "76"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(saveBtn.currentStyle, .primary, "Valid bodyweight Save must stay primary")
        XCTAssertTrue(saveBtn.isEnabled, "Valid bodyweight Save must be enabled")
        XCTAssertEqual(saveBtn.bgView.surfaceKind, .green, "Enabled Save must render green")
        XCTAssertEqual(seeHistoryBtn.currentStyle, .secondary, "See History must turn secondary grey when Save is valid")
        XCTAssertEqual(seeHistoryBtn.bgView.surfaceKind, .control, "See History must render grey when Save is valid")

        // Cleared: both swap back cleanly
        field.text = ""
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(saveBtn.currentStyle, .primary, "Cleared bodyweight Save must keep primary style")
        XCTAssertFalse(saveBtn.isEnabled, "Cleared bodyweight Save must disable again")
        XCTAssertEqual(saveBtn.bgView.surfaceKind, .control, "Cleared Save must return to neutral control surface")
        XCTAssertEqual(seeHistoryBtn.currentStyle, .primary, "See History must return to primary green when cleared")

        // Default makeBodyweightForm (Rank & Settings) uses the same disabled primary Save look
        let defaultForm = RankViewController.makeBodyweightForm(line: UILabel(), onDone: nil)
        let defaultSave = try XCTUnwrap(subviews(PillButton.self, in: defaultForm).first { $0.title == "Save" })
        XCTAssertEqual(defaultSave.currentStyle, .primary, "Rank/Settings bodyweight form must keep primary Save style")
        XCTAssertFalse(defaultSave.isEnabled)
        XCTAssertEqual(defaultSave.bgView.surfaceKind, .control)
    }

    // MARK: - Sheet height cap must scroll instead of squashing labels
    @MainActor
    func testSheetNeverSquashesLabelsWhenHeightCapped() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let sess = Session(
            id: "s_sheet_cap",
            splitId: "sp_cap",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 90, reps: 8, rir: 1, done: true)])],
            startedAt: now - 3_600_000,
            finishedAt: now
        )
        var st = Training.initial
        st.sessions = [sess]
        st.settings.bodyweight = nil
        TrackStore.shared.commit { _ in st }

        let found = CsvImportResult(app: .strong, sessions: [sess], skipped: 0, capped: 0, bad: 0, sets: 1, unit: .kg, range: (now, now), names: [])
        let vc = CsvImportSheetController()
        // Simulate a sheet capped to 300pt height (e.g. keyboard open above the keypad)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 300))
        vc.view.frame = host.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(vc.view)
        vc.showDone(fileName: "strong.csv", found: found, added: 1)
        host.setNeedsLayout()
        host.layoutIfNeeded()

        func visibleLabels(in root: UIView) -> [UILabel] {
            if root.isHidden || root.alpha <= 0.01 { return [] }
            var out: [UILabel] = []
            if let l = root as? UILabel, let t = l.text, !t.isEmpty { out.append(l) }
            for sub in root.subviews { out.append(contentsOf: visibleLabels(in: sub)) }
            return out
        }

        let labels = visibleLabels(in: vc.bodyStack)
        XCTAssertGreaterThanOrEqual(labels.count, 5, "Imported sheet must contain visible summary and bodyweight labels")
        for lbl in labels {
            let needed = lbl.sizeThatFits(CGSize(width: max(1, lbl.bounds.width), height: .greatestFiniteMagnitude)).height
            XCTAssertGreaterThanOrEqual(
                lbl.bounds.height,
                floor(needed) - 1,
                "Label '\(lbl.text ?? "")' was squashed to \(lbl.bounds.height)pt (needed \(needed)pt)"
            )
        }
        XCTAssertGreaterThan(vc.scrollView.contentSize.height, vc.scrollView.bounds.height, "Capped sheet body must scroll instead of squashing labels")
    }

    // MARK: - Bodyweight form: too-low error shows only on blur, too-high / non-numeric shows at once
    @MainActor
    func testBodyweightFormLowNumberErrorOnBlurOnly() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        var st = Training.initial
        st.settings.bodyweight = nil
        st.settings.unit = .kg
        TrackStore.shared.commit { _ in st }

        let line = UILabel()
        let form = RankViewController.makeBodyweightForm(line: line, onDone: nil)
        let field = try XCTUnwrap(subviews(SunkField.self, in: form).first)
        func isRed() -> Bool {
            XCTAssertEqual(field.isInvalid, line.textColor == Tokens.Color.red, "The box and its line turn red together")
            return field.isInvalid
        }
        let saveBtn = try XCTUnwrap(subviews(PillButton.self, in: form).first { $0.title == "Save" })

        // Typing "7" (on the way to "76"): no error while typing, Save stays disabled
        field.text = "7"
        field.sendActions(for: .editingChanged)
        XCTAssertFalse(isRed(), "Too-low weight '7' must not flash an error while typing")
        XCTAssertFalse(saveBtn.isEnabled, "Save must stay disabled for '7'")

        // Losing focus with "7": error now appears
        field.sendActions(for: .editingDidEnd)
        XCTAssertTrue(isRed(), "Too-low weight '7' must show error after losing focus")
        XCTAssertFalse(saveBtn.isEnabled)

        // Too high shows at once while typing
        field.text = "999"
        field.sendActions(for: .editingChanged)
        XCTAssertTrue(isRed(), "Too-high weight must show error immediately while typing")
        XCTAssertFalse(saveBtn.isEnabled)

        // Non-number shows at once while typing
        field.text = "abc"
        field.sendActions(for: .editingChanged)
        XCTAssertTrue(isRed(), "Non-numeric input must show error immediately while typing")
        XCTAssertFalse(saveBtn.isEnabled)

        // Valid weight clears error and enables Save
        field.text = "76"
        field.sendActions(for: .editingChanged)
        XCTAssertFalse(isRed(), "Valid weight '76' must hide error")
        XCTAssertTrue(saveBtn.isEnabled, "Valid weight '76' must enable Save")
    }

    // MARK: - Sheet scroll offset stays 0 when body fits and resets to 0 after height cap clears
    @MainActor
    func testSheetOffsetStaysZeroWhenBodyFitsAndResetsAfterCap() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        // 1. Sheet that fits (e.g. Rename workout): offset must stay 0 when a field is focused
        let fitSheet = TrackSheetController(title: "Rename workout")
        let fitField = SunkField(placeholder: "Workout name")
        let fitSave = PillButton(style: .primary, title: "Save")
        let fitForm = UIStackView(arrangedSubviews: [fitField, fitSave])
        fitForm.axis = .vertical; fitForm.spacing = Tokens.Space.s3
        let fitHost = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 500))
        fitSheet.view.frame = fitHost.bounds
        fitSheet.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        fitHost.addSubview(fitSheet.view)
        fitSheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        fitSheet.bodyStack.addArrangedSubview(fitForm)
        fitHost.setNeedsLayout()
        fitHost.layoutIfNeeded()

        fitSheet.activeField = fitField
        fitSheet.scrollFocusedIntoView(animated: false)
        XCTAssertEqual(fitSheet.scrollView.contentOffset.y, 0, accuracy: 0.5, "Offset must stay 0 when the sheet body fits")
        XCTAssertEqual(fitSheet.topFade.alpha, 0, "Header fade must stay hidden at rest")

        // 2. Capped sheet scrolls when needed, then resets to 0 when its full height returns
        let now = nowMs()
        let sess = Session(
            id: "s_sheet_reset",
            splitId: "sp_reset",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 90, reps: 8, rir: 1, done: true)])],
            startedAt: now - 3_600_000,
            finishedAt: now
        )
        var st = Training.initial
        st.sessions = [sess]
        st.settings.bodyweight = nil
        TrackStore.shared.commit { _ in st }

        let found = CsvImportResult(app: .strong, sessions: [sess], skipped: 0, capped: 0, bad: 0, sets: 1, unit: .kg, range: (now, now), names: [])
        let impSheet = CsvImportSheetController()
        let impHost = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 300))
        impSheet.view.frame = impHost.bounds
        impSheet.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        impHost.addSubview(impSheet.view)
        impSheet.showDone(fileName: "strong.csv", found: found, added: 1)
        impHost.setNeedsLayout()
        impHost.layoutIfNeeded()

        let bwField = try XCTUnwrap(subviews(SunkField.self, in: impSheet.bodyStack).first)
        impSheet.activeField = bwField
        impSheet.scrollFocusedIntoView(animated: false)
        XCTAssertGreaterThan(impSheet.scrollView.contentOffset.y, 0, "Capped sheet must scroll focused field and Save into view")
        XCTAssertGreaterThan(impSheet.topFade.alpha, 0, "Scrolled content must fade under the header")

        // Give the sheet its full height back (keyboard closed)
        impHost.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        impHost.setNeedsLayout()
        impHost.layoutIfNeeded()
        XCTAssertEqual(impSheet.scrollView.contentOffset.y, 0, accuracy: 0.5, "Offset must reset to 0 once the sheet fits again")
        XCTAssertEqual(impSheet.topFade.alpha, 0, accuracy: 0.05, "Header fade must hide again at the top")
    }

    // MARK: - Batch Item 1: Finish early confirmation + split preservation + L+R behavior
    @MainActor
    func testBatch1_FinishEarlyDecisionAndSplitPreserved() throws {
        let now = nowMs()
        let ex1 = Exercise(id: "ex1", name: "Bench press", sets: [
            TrainingSet(kg: 80, reps: 8, rir: 1, done: false),
            TrainingSet(kg: 80, reps: 8, rir: 1, done: false),
            TrainingSet(kg: 80, reps: 8, rir: 1, done: false),
        ])
        let ex2 = Exercise(id: "ex2", name: "Lateral raise", sets: [
            TrainingSet(kg: 12, reps: 12, rir: 1, done: false),
        ])
        let sp = Split(id: "sp_fin", name: "Push", exercises: [ex1, ex2])
        var active = Session(id: "sess_fin", splitId: sp.id, name: sp.name, exercises: [ex1, ex2], startedAt: now - 600_000)

        // 0 done -> block
        XCTAssertEqual(WorkoutViewController.finishDecision(for: active), .block)

        // 1 of 4 done -> ask(1, 4, hasHalfPair: false)
        active.exercises[0].sets[0].done = true
        XCTAssertEqual(WorkoutViewController.finishDecision(for: active), .ask(done: 1, planned: 4, hasHalfPair: false))

        // finishSession saves only the 1 done set, drops empty ex2, and keeps all sets on the split
        var st = Training.initial
        st.splits = [sp]
        st.active = active
        let finished = try TrainingEngine.finishSession(st, now: now)
        XCTAssertEqual(finished.sessions.first?.exercises.count, 1)
        XCTAssertEqual(finished.sessions.first?.exercises.first?.sets.count, 1)
        XCTAssertEqual(finished.splits.first?.exercises.count, 2, "Split must keep all exercises")
        XCTAssertEqual(finished.splits.first?.exercises.first?.sets.count, 3, "Split must keep all 3 planned sets")

        // All done -> finish directly
        for ei in active.exercises.indices {
            for si in active.exercises[ei].sets.indices { active.exercises[ei].sets[si].done = true }
        }
        XCTAssertEqual(WorkoutViewController.finishDecision(for: active), .finish)
    }

    // MARK: - Batch Item 2: Add exercise mid-workout opens AND scrolls the newly added card into view (20+ exercises)
    @MainActor
    func testBatch2_AddExerciseOpensNewCard() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let initialExercises = (1...22).map { i in
            Exercise(id: "ex_init_\(i)", name: "Exercise \(i)", sets: [
                TrainingSet(kg: 60, reps: 8, rir: 1, done: false),
                TrainingSet(kg: 60, reps: 8, rir: 1, done: false),
            ])
        }
        var st = Training.initial
        st.active = Session(id: "sess_add", splitId: "sp_add", name: "Full Body", exercises: initialExercises, startedAt: now)
        TrackStore.shared.commit { _ in st }

        let wvc = WorkoutViewController()
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        wvc.view.frame = host.bounds
        host.addSubview(wvc.view)
        host.layoutIfNeeded()
        XCTAssertLessThanOrEqual(wvc.scrollView.contentOffset.y, 0, "Should start at top of 22-exercise list")

        _ = wvc.addExercise(named: "Dumbbell curl")
        host.layoutIfNeeded()
        let added = try XCTUnwrap(TrackStore.shared.state.active?.exercises.last)
        XCTAssertEqual(added.name, "Dumbbell curl")
        XCTAssertEqual(wvc.openedId, added.id, "Newly added exercise must automatically become openedId")
        XCTAssertGreaterThan(wvc.scrollView.contentOffset.y, 500, "Scroll view must scroll down to reveal the 23rd exercise")
        let card = try XCTUnwrap(wvc.cardsById[added.id])
        let cardInView = card.convert(card.bounds, to: wvc.view)
        XCTAssertGreaterThanOrEqual(cardInView.minY, 0, "Added card top must be inside viewport")
        XCTAssertLessThan(cardInView.minY, wvc.view.bounds.height - 80, "Added card must be scrolled into visible area")
    }

    // MARK: - Batch Item 3: Floating Next / Done keyboard bar in Edit Workout
    @MainActor
    func testBatch3_EditWorkoutKeyboardBar() throws {
        let now = nowMs()
        let sess = Session(
            id: "s_edit_kb",
            splitId: "sp_kb",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [
                TrainingSet(kg: 80, reps: 8, rir: 1, done: true),
                TrainingSet(kg: 80, reps: 8, rir: 1, done: true),
            ])],
            startedAt: now - 3_600_000,
            finishedAt: now
        )
        let vc = EditSessionSheetController(session: sess)
        _ = vc.view

        let allFields = subviews(SunkField.self, in: vc.view)
        XCTAssertGreaterThanOrEqual(allFields.count, 6)
        XCTAssertNotNil(allFields[0].onNextField, "Weight field must chain to Reps via onNextField")
        XCTAssertNil(allFields.last?.onNextField, "Last RIR field must have no next field")

        let prevActive = SunkField.activeField
        defer { SunkField.activeField = prevActive }
        SunkField.activeField = allFields[0]
        vc.keyboardHeight = 300
        vc.updateKeyboardPill()
        XCTAssertFalse(vc.kbPill.isHidden, "Floating keyboard pill must appear when typing in Edit Workout")
        XCTAssertFalse(vc.kbNextBtn.isHidden, "Next button must be visible when another field follows")
    }

    // MARK: - Batch Item 4: WorkoutViewController rest pill uses one keyboard offset in layout and keyboard updates
    @MainActor
    func testBatch4_WorkoutRestPillConsistentKeyboardOffset() {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        var st = Training.initial
        st.active = Session(id: "sess_kb_pad", splitId: "sp_pad", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: false)])
        ], startedAt: now)
        TrackStore.shared.commit { _ in st }

        let wvc = WorkoutViewController()
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        wvc.view.frame = host.bounds
        host.addSubview(wvc.view)
        wvc.keyboardHeight = 300
        wvc.view.setNeedsLayout()
        wvc.view.layoutIfNeeded()

        XCTAssertEqual(wvc.restBottomConstraint.constant, -(300 + Tokens.Space.s2), accuracy: 0.5, "viewDidLayoutSubviews must use Tokens.Space.s2, matching keyboardChanged")
    }

    /// iOS posts the keyboard change from inside its own animation. The bar was last laid out for a rest,
    /// so its buttons and width must already be right when it shows, not slide there.
    @MainActor
    func testKeyboardBarOpensWithItsButtonsInPlace() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        var st = Training.initial
        st.active = Session(id: "sess_kb_open", splitId: "sp_open", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: false)])
        ], startedAt: nowMs())
        TrackStore.shared.commit { _ in st }

        let wvc = WorkoutViewController()
        let window = realWindow(wvc, width: 393)
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let keys = CGRect(x: 0, y: window.bounds.height - 300, width: window.bounds.width, height: 300)
        UIView.animate(withDuration: 1) {
            NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: keys, UIResponder.keyboardAnimationDurationUserInfoKey: 0.25,
            ])
        }

        let done = try XCTUnwrap(subviews(PillButton.self, in: wvc.restPill).last)
        XCTAssertFalse(wvc.restPill.isHidden)
        XCTAssertLessThan(done.convert(done.bounds, to: wvc.restPill).maxX, wvc.restPill.bounds.width, "Done sits inside the bar")
        for view in [wvc.restPill, done] {
            let sliding = (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("bounds") || $0.hasPrefix("position") }
            XCTAssertEqual(sliding, [], "The bar opens with its final shape")
        }
    }

    // MARK: - Batch Item 5: Lock-Screen Log set resolves shown numbers, logs set, starts rest, and hides when done
    @MainActor
    func testBatch5_LockScreenLogNextSet() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let active = Session(
            id: "sess_lock",
            splitId: "sp_lock",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [
                TrainingSet(kg: 80, reps: 8, rir: 1, done: true),
                TrainingSet(kg: 80, reps: 8, rir: 1, done: false),
            ])],
            startedAt: now - 300_000
        )
        var st = Training.initial
        st.active = active
        st.settings.restSeconds = 90
        TrackStore.shared.commit { _ in st }

        let next = try XCTUnwrap(RestTimer.nextLoggableSet(in: TrackStore.shared.state))
        XCTAssertEqual(next.label, "80 kg × 8")
        XCTAssertTrue(RestTimer.logNextSet(now: now))
        XCTAssertEqual(TrackStore.shared.state.active?.exercises.first?.sets[1].done, true)
        XCTAssertEqual(TrackStore.shared.state.restUntil, now + 90_000)
        XCTAssertNil(RestTimer.nextLoggableSet(in: TrackStore.shared.state), "No Log button target when all sets are done")
    }

    /// Bench taken, so the second exercise is open: the Lock Screen logs that one, also after iOS closed the app.
    @MainActor
    func testLockScreenLogsTheExerciseItShows() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore(); RestLive.openExercise = nil }

        var st = Training.initial
        st.active = Session(id: "sess_order", splitId: "sp_order", name: "Push", exercises: [
            Exercise(id: "bench", name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1)]),
            Exercise(id: "press", name: "Leg press", sets: [TrainingSet(kg: 150, reps: 10, rir: 1), TrainingSet()]),
        ], startedAt: nowMs() - 300_000)
        TrackStore.shared.commit { _ in st }

        RestLive.openExercise = "press"
        RestLive.syncNextSet()
        XCTAssertEqual(RestLive.lastSyncedNextSetLabel, "150 kg × 10")

        RestLive.openExercise = nil
        XCTAssertTrue(RestTimer.logNextSet(exercise: "press"))
        let after = try XCTUnwrap(TrackStore.shared.state.active)
        XCTAssertEqual(after.exercises.map { $0.sets[0].done }, [false, true])
        XCTAssertEqual(RestLive.lastSyncedNextSetLabel, RestTimer.nextLoggableSet(in: TrackStore.shared.state, open: "press")?.label, "It stays on that exercise")

        TrackStore.shared.commit { s in
            var n = s; n.active!.exercises[1].sets[1].done = true; return n
        }
        XCTAssertEqual(RestTimer.nextLoggableSet(in: TrackStore.shared.state, open: "press")?.exercise, "bench", "Done with it: back to the first one left")
        XCTAssertFalse(RestTimer.logNextSet(exercise: "press"), "A second tap must not log bench")
        XCTAssertFalse(try XCTUnwrap(TrackStore.shared.state.active).exercises[0].sets[0].done)
    }

    /// A closed page left in memory redraws on every tap and writes its own open exercise over the right one.
    @MainActor
    func testClosedWorkoutPageLeavesMemory() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        var st = Training.initial
        st.active = Session(id: "sess_closed", splitId: "sp_closed", name: "Push", exercises: [
            Exercise(id: "closed", name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1)]),
        ], startedAt: nowMs())
        TrackStore.shared.commit { _ in st }

        let nav = TrackNavigationController(rootViewController: UIViewController())
        let win = realWindow(nav, width: 393)
        defer { win.isHidden = true }
        weak var closed: WorkoutViewController?
        try autoreleasepool {
            let page = WorkoutViewController()
            nav.pushViewController(page, animated: true)
            settle(win)
            let row = try XCTUnwrap(page.cardsById["closed"]?.setRowViews.values.first)
            XCTAssertTrue(row.kgField.becomeFirstResponder(), "Closed with the keyboard up, as on a phone")
            nav.popViewController(animated: true)
            settle(win)
            closed = page
        }
        runLoop { closed == nil }
        XCTAssertNil(closed, "The workout page must leave memory once it is closed")
    }

    // MARK: - Batch Item 6: Split options has one way to send a split: Share split (Copy is inside it)
    @MainActor
    func testBatch6_ShareSplitIsTheOneWayToSendIt() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let sp = Split(id: "sp_share_test", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(), TrainingSet()]),
        ])
        var st = Training.initial
        st.splits = [sp]
        TrackStore.shared.commit { _ in st }

        let vc = SplitViewController(splitId: sp.id)
        let win = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        win.rootViewController = vc
        win.makeKeyAndVisible()
        vc.openSplitOptions()

        let presented = try XCTUnwrap(vc.presentedViewController as? TrackSheetController)
        _ = presented.view
        func rowTitles(in root: UIView) -> [String] {
            var out: [String] = []
            if let r = root as? ListRowButton, let t = r.accessibilityLabel { out.append(t) }
            for sub in root.subviews { out.append(contentsOf: rowTitles(in: sub)) }
            return out
        }
        let titles = rowTitles(in: presented.bodyStack)
        XCTAssertTrue(titles.contains("Share split"), "Split options must include Share split")
        XCTAssertFalse(titles.contains("Copy split"), "Share split already has Copy inside")
    }

    @MainActor
    func testAFastSecondTapLeavesOneSymbolOnTheButton() throws {
        let btn = ControlButton(icon: Tokens.symbol("arrow.up.arrow.down"))
        for name in ["checkmark", "arrow.up.arrow.down", "checkmark"] {
            let next = try XCTUnwrap(Tokens.symbol(name))
            btn.changeSymbol(to: next)
            let icons = btn.subviews.compactMap { $0 as? UIImageView }
            XCTAssertEqual(icons.count, 2, "Taps reuse the two pictures")
            let shown = icons.filter { $0.alpha == 1 }
            XCTAssertEqual(shown.map(\.image), [next])
            XCTAssertEqual(shown.first?.transform, .identity)
        }
    }

    @MainActor
    func testLastTimesRepsGoUnderOnlyALongWeight() {
        XCTAssertEqual(SetRowView.lastLines("146.25×10"), ["146.25", "×10"])
        for short in ["80×8", "109×10", "46.25×9", "–"] {
            XCTAssertEqual(SetRowView.lastLines(short), [short])
        }
    }

    // MARK: - Batch Item 7: Mid-set callout fires for the next rank only
    @MainActor
    func testBatch7_MidSetCalloutNextRankOnly() throws {
        let now = nowMs()
        let prev = Session(
            id: "s_prev_call",
            splitId: "sp_c",
            name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: 75, reps: 8, rir: 1, done: true)])],
            startedAt: now - 86_400_000,
            finishedAt: now - 82_800_000
        )

        // Heavier than ever but still the same rank -> no callout
        let recordCallout = Metrics.midSetCallout(
            sessions: [prev],
            exerciseName: "Bench Press",
            candidateKg: 77.5,
            candidateReps: 8,
            unit: .kg,
            bodyweightKg: 76
        )
        XCTAssertNil(recordCallout, "A plain record must not show a callout")

        // Crossing next rank tier -> "→ Chest Strong"
        let rankCallout = try XCTUnwrap(Metrics.midSetCallout(
            sessions: [prev],
            exerciseName: "Bench Press",
            candidateKg: 95,
            candidateReps: 8,
            unit: .kg,
            bodyweightKg: 76
        ))
        XCTAssertTrue(rankCallout.hasSuffix(" rank"), "Expected rank-up callout, got: \(rankCallout)")

        // Matching prior set -> no callout
        let none = Metrics.midSetCallout(
            sessions: [prev],
            exerciseName: "Bench Press",
            candidateKg: 75,
            candidateReps: 8,
            unit: .kg,
            bodyweightKg: 76
        )
        XCTAssertNil(none, "Matching prior set must not show a callout")
    }

    // MARK: - Review Fix 1: Lock Screen numbers match Workout grey hints (swapped, extra set, bodyweight-logged)
    @MainActor
    func testFix1_LockScreenMatchesWorkoutHints() throws {
        let now = nowMs()
        // Newest session (other split): Bench Press 100x8 (must NOT be used for unswapped Split A!)
        // + Incline Dumbbell Press 30x10 (MUST be used when swapped!) + Ring rows 0x12 (logged bodyweight-only)
        let otherSplitSess = Session(
            id: "s_other",
            splitId: "sp_other",
            name: "Upper",
            exercises: [
                Exercise(id: "o1", name: "Bench Press", sets: [TrainingSet(kg: 100, reps: 8, rir: 2, done: true)]),
                Exercise(id: "o2", name: "Incline Dumbbell Press", sets: [TrainingSet(kg: 30, reps: 10, rir: 2, done: true)]),
                Exercise(id: "o3", name: "Custom band walk", sets: [TrainingSet(kg: 0, reps: 12, rir: 2, done: true)]),
            ],
            startedAt: now - 86_400_000,
            finishedAt: now - 82_800_000
        )
        // Previous session for Split A: Bench Press has only 1 set (80x8)
        let splitASess = Session(
            id: "s_splitA",
            splitId: "sp_A",
            name: "Push",
            exercises: [
                Exercise(id: "a1", name: "Bench Press", sets: [TrainingSet(kg: 80, reps: 8, rir: 2, done: true)]),
            ],
            startedAt: now - 2 * 86_400_000,
            finishedAt: now - 2 * 86_400_000 + 3_600_000
        )

        var st = Training.initial
        st.sessions = [otherSplitSess, splitASess]
        st.settings.suggest = true

        // 1a. Set past last time's count on Split A (Bench Press set index 1 when last session only had 1 set -> falls back to sets.last = 80x8)
        let benchExtra = Exercise(id: "a1", name: "Bench Press", sets: [
            TrainingSet(kg: 80, reps: 9, rir: 2, done: true),
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
        ])
        st.active = Session(id: "act_1", splitId: "sp_A", name: "Push", exercises: [benchExtra], startedAt: now)
        let ctx = SuggestedSets.HintContext(sessions: st.sessions, splitId: "sp_A")
        let appHintExtra = try XCTUnwrap(ctx.target(for: benchExtra, at: 1, sessions: st.sessions, active: st.active!, settings: st.settings))
        let lockExtra = try XCTUnwrap(RestTimer.nextLoggableSet(in: st))
        XCTAssertEqual(lockExtra.kg, appHintExtra.kg, accuracy: 0.01, "Extra set past last session count must match app grey hint")
        XCTAssertEqual(lockExtra.reps, appHintExtra.reps)

        // 1b. Swapped exercise uses newest session across all splits (Incline Dumbbell Press 30x10)
        let swappedEx = Exercise(id: "a1", name: "Incline Dumbbell Press", was: "Bench Press", sets: [
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
        ])
        st.active = Session(id: "act_2", splitId: "sp_A", name: "Push", exercises: [swappedEx], startedAt: now)
        let appHintSwap = try XCTUnwrap(ctx.target(for: swappedEx, at: 0, sessions: st.sessions, active: st.active!, settings: st.settings))
        let lockSwap = try XCTUnwrap(RestTimer.nextLoggableSet(in: st))
        XCTAssertEqual(lockSwap.kg, appHintSwap.kg, accuracy: 0.01, "Swapped exercise must match app grey hint")
        XCTAssertEqual(lockSwap.reps, appHintSwap.reps)

        // 1c. Exercise previously logged as bodyweight (kg == 0) uses reps-only hint (kg == 0, reps + 1)
        let bwEx = Exercise(id: "bw1", name: "Custom band walk", was: "Row", sets: [
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
        ])
        st.active = Session(id: "act_3", splitId: "sp_A", name: "Push", exercises: [bwEx], startedAt: now)
        let appHintBw = try XCTUnwrap(ctx.target(for: bwEx, at: 0, sessions: st.sessions, active: st.active!, settings: st.settings))
        let lockBw = try XCTUnwrap(RestTimer.nextLoggableSet(in: st))
        XCTAssertEqual(appHintBw.kg, 0, accuracy: 0.01)
        XCTAssertEqual(lockBw.kg, 0, accuracy: 0.01, "Bodyweight-logged exercise must stay 0 kg on Lock Screen")
        XCTAssertEqual(lockBw.reps, appHintBw.reps)
    }

    // MARK: - Review Fix 2: Lock Screen next-set label updates when numbers change in app without rest changing
    @MainActor
    func testFix2_LockScreenUpdatesWhenNextSetChanges() {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let ex = Exercise(id: "ex_sync", name: "Bench Press", sets: [
            TrainingSet(id: "s1", kg: 80, reps: 8, rir: 1, done: false),
        ])
        var st = Training.initial
        st.active = Session(id: "sess_sync", splitId: "sp_sync", name: "Push", exercises: [ex], startedAt: now)
        TrackStore.shared.commit { _ in st }

        let wvc = WorkoutViewController()
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        wvc.view.frame = host.bounds
        host.addSubview(wvc.view)
        host.layoutIfNeeded()
        XCTAssertEqual(RestLive.lastSyncedNextSetLabel, "80 kg × 8")

        // Edit the next set's numbers in the app without starting or ending rest
        TrackStore.shared.commit { cur in
            var n = cur
            n.active?.exercises[0].sets[0].kg = 85
            n.active?.exercises[0].sets[0].reps = 6
            return n
        }
        XCTAssertEqual(RestLive.lastSyncedNextSetLabel, "85 kg × 6", "Live Activity next-set label must update when next set numbers change")
    }

    // MARK: - Review Fix 2b: syncNextSet 500-workout timing (uncached vs cached HintContext)
    @MainActor
    func testFix2b_SyncNextSet500WorkoutsBenchmark() {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let lifts = ["Bench Press", "Overhead Press", "Barbell row", "Back squat", "Romanian deadlift"]
        let sessions500: [Session] = (0..<500).map { i in
            let ts = now - Int64(500 - i) * 86_400_000
            let exs = lifts.enumerated().map { idx, name in
                let kg = Double(50 + idx * 10 + (i % 10))
                return Exercise(name: name, sets: [
                    TrainingSet(kg: kg, reps: 8, rir: 2, done: true),
                    TrainingSet(kg: kg, reps: 8, rir: 1, done: true),
                    TrainingSet(kg: kg, reps: 7, rir: 1, done: true),
                ])
            }
            return Session(id: "sync_bench_\(i)", splitId: "sp_sb", name: "Full", exercises: exs, startedAt: ts, finishedAt: ts + 3_600_000)
        }

        let activeEx = Exercise(id: "ex_sb", name: "Bench Press", sets: [
            TrainingSet(kg: nil, reps: nil, rir: nil, done: false),
        ])
        var st = Training.initial
        st.sessions = sessions500
        st.settings.suggest = true
        st.active = Session(id: "act_sb", splitId: "sp_sb", name: "Full", exercises: [activeEx], startedAt: now)
        TrackStore.shared.commit { _ in st }

        // Before: uncached (builds fresh HintContext + weightStep over 500 workouts) — take fastest of 5 runs
        var uncachedBest = Double.greatestFiniteMagnitude
        var uncachedLabel: String?
        for _ in 0..<5 {
            RestLive.end()
            let t0 = CFAbsoluteTimeGetCurrent()
            RestLive.syncNextSet(state: st)
            uncachedBest = min(uncachedBest, (CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
            uncachedLabel = RestLive.lastSyncedNextSetLabel
        }

        // After: passing cached HintContext + cached step — take fastest of 5 runs
        let cachedCtx = SuggestedSets.HintContext(sessions: st.sessions, splitId: "sp_sb")
        let cachedStep = cachedCtx.step(for: activeEx, sessions: st.sessions, active: st.active!, settings: st.settings)
        var cachedBest = Double.greatestFiniteMagnitude
        var cachedLabel: String?
        for _ in 0..<5 {
            RestLive.end()
            let t1 = CFAbsoluteTimeGetCurrent()
            RestLive.syncNextSet(state: st, hintContext: cachedCtx, stepFor: { _ in cachedStep })
            cachedBest = min(cachedBest, (CFAbsoluteTimeGetCurrent() - t1) * 1000.0)
            cachedLabel = RestLive.lastSyncedNextSetLabel
        }

        print(String(format: "BENCH_SYNC_NEXT_500: uncached=%.2fms cached=%.2fms", uncachedBest, cachedBest))
        XCTAssertEqual(cachedLabel, uncachedLabel, "Cached syncNextSet must produce identical label to uncached")
        XCTAssertNotNil(cachedLabel)
        XCTAssertLessThan(cachedBest, 5.0, "Cached syncNextSet with 500 workouts must stay under 5ms (got \(cachedBest)ms)")
        XCTAssertLessThan(cachedBest, uncachedBest / 3.0, "Cached syncNextSet must be at least 3x faster than uncached (cached=\(cachedBest)ms uncached=\(uncachedBest)ms)")
    }

    // MARK: - Review Fix 3: Half L+R pair is NOT saved on finish early, ask text says so, counts match
    @MainActor
    func testFix3_FinishEarlyDropsHalfLeftRightPair() throws {
        let now = nowMs()
        let bench = Exercise(id: "ex_b", name: "Bench press", sets: [
            TrainingSet(kg: 80, reps: 8, rir: 1, done: true),
        ])
        let splitSquat = Exercise(id: "ex_lr", name: "Bulgarian split squat", sets: [
            TrainingSet(kg: 20, reps: 10, rir: 1, done: true, side: .left),
            TrainingSet(kg: 20, reps: 10, rir: 1, done: false, side: .right),
        ])
        let active = Session(id: "sess_lr", splitId: "sp_lr", name: "Legs", exercises: [bench, splitSquat], startedAt: now - 300_000)

        let decision = WorkoutViewController.finishDecision(for: active)
        XCTAssertEqual(decision, .ask(done: 1, planned: 2, hasHalfPair: true))
        let msg = WorkoutViewController.finishAskMessage(hasHalfPair: true)
        XCTAssertTrue(msg.lowercased().contains("half") || msg.lowercased().contains("l/r"), "Ask text must explain half L/R pairs won't be saved, got: \(msg)")

        var st = Training.initial
        st.active = active
        let finished = try TrainingEngine.finishSession(st, now: now)
        let saved = try XCTUnwrap(finished.sessions.first)
        XCTAssertEqual(Sets.loggedSetCount(saved), 1, "Saved History set count must match the ask's count (1)")
        XCTAssertEqual(saved.exercises.count, 1, "Exercise with only a half-done L+R pair must not be saved")
        XCTAssertEqual(saved.exercises.first?.name, "Bench press")

        // Only a half-done L+R pair -> block & finishSession throws
        let onlyHalf = Session(id: "sess_lr2", splitId: "sp_lr", name: "Legs", exercises: [splitSquat], startedAt: now - 300_000)
        XCTAssertEqual(WorkoutViewController.finishDecision(for: onlyHalf), .block)
        var stHalf = Training.initial
        stHalf.active = onlyHalf
        XCTAssertThrowsError(try TrainingEngine.finishSession(stHalf, now: now))
    }

    // MARK: - Review Fix 4: Mid-set callout counts today's done sets
    @MainActor
    func testFix4_MidSetCalloutCountsTodayDoneSets() throws {
        let now = nowMs()
        let prev = Session(
            id: "s_prev_today",
            splitId: "sp_t",
            name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: 75, reps: 8, rir: 1, done: true)])],
            startedAt: now - 86_400_000,
            finishedAt: now - 82_800_000
        )
        let active = Session(
            id: "s_active_today",
            splitId: "sp_t",
            name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [
                TrainingSet(kg: 95, reps: 8, rir: 1, done: true),
                TrainingSet(kg: 95, reps: 8, rir: nil, done: false),
            ])],
            startedAt: now - 600_000
        )

        // 95 kg × 8 reaches the next rank; once set 1 did it today, set 2 must not say it again
        func callout(active: Session?) -> String? {
            Metrics.midSetCallout(
                sessions: [prev],
                active: active,
                exerciseName: "Bench Press",
                candidateKg: 95,
                candidateReps: 8,
                unit: .kg,
                bodyweightKg: 76
            )
        }
        XCTAssertTrue(try XCTUnwrap(callout(active: nil)).hasSuffix(" rank"))
        XCTAssertNil(callout(active: active), "Set 2 must not repeat the rank set 1 already reached today")
    }

    // MARK: - Review Fix 5: Mid-set callout 500-workout timing & CalloutBaseline cache parity
    @MainActor
    func testFix5_MidSetCallout500WorkoutsBenchmarkAndCache() throws {
        let now = nowMs()
        let lifts = ["Bench Press", "Overhead Press", "Barbell row", "Back squat", "Romanian deadlift"]
        let sessions500: [Session] = (0..<500).map { i in
            let ts = now - Int64(500 - i) * 86_400_000
            let exs = lifts.enumerated().map { idx, name in
                let kg = Double(50 + idx * 10 + (i % 10))
                return Exercise(name: name, sets: [
                    TrainingSet(kg: kg, reps: 8, rir: 2, done: true),
                    TrainingSet(kg: kg, reps: 8, rir: 1, done: true),
                    TrainingSet(kg: kg, reps: 7, rir: 1, done: true),
                ])
            }
            return Session(id: "bench_\(i)", splitId: "sp_b", name: "Full", exercises: exs, startedAt: ts, finishedAt: ts + 3_600_000)
        }

        var uncachedBest = Double.greatestFiniteMagnitude
        var uncached: String?
        for _ in 0..<5 {
            let t0 = CFAbsoluteTimeGetCurrent()
            uncached = Metrics.midSetCallout(
                sessions: sessions500,
                exerciseName: "Bench Press",
                candidateKg: 95,
                candidateReps: 8,
                unit: .kg,
                bodyweightKg: 76
            )
            uncachedBest = min(uncachedBest, (CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
        }

        let baseline = Metrics.CalloutBaseline(sessions: sessions500, bodyweightKg: 76)
        var cachedBest = Double.greatestFiniteMagnitude
        var cached: String?
        for _ in 0..<5 {
            let t1 = CFAbsoluteTimeGetCurrent()
            cached = Metrics.midSetCallout(
                sessions: sessions500,
                exerciseName: "Bench Press",
                candidateKg: 95,
                candidateReps: 8,
                unit: .kg,
                bodyweightKg: 76,
                baseline: baseline
            )
            cachedBest = min(cachedBest, (CFAbsoluteTimeGetCurrent() - t1) * 1000.0)
        }

        print(String(format: "BENCH_CALLOUT_500: uncached=%.2fms cached=%.2fms", uncachedBest, cachedBest))
        XCTAssertEqual(cached, uncached, "Cached baseline must produce identical callout to uncached scan")
        XCTAssertTrue(try XCTUnwrap(cached).hasSuffix(" rank"))
        XCTAssertLessThan(cachedBest, 5.0, "Cached midSetCallout with 500 workouts must stay under 5ms (got \(cachedBest)ms)")
        XCTAssertLessThan(cachedBest, uncachedBest / 3.0, "Cached lookup must be at least 3x faster than uncached scan (cached=\(cachedBest)ms uncached=\(uncachedBest)ms)")
    }

    // MARK: - Leaving the app while typing
    @MainActor
    func testLeavingTheAppKeepsWhatIsBeingTyped() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        func leave() { NotificationCenter.default.post(name: .trackKeepTyping, object: nil) }

        // A weight typed into an open set is saved; the set isn't ticked and the keyboard stays
        let exercise = Exercise(id: "kt", name: "Bench Press", sets: [
            TrainingSet(id: "kt1", kg: nil, reps: nil, rir: nil, done: false),
            TrainingSet(id: "kt2", kg: 80, reps: 8, rir: 1, done: true),
        ])
        let (win, wvc) = mountWorkoutInRealWindow(Session(id: "s_kt", splitId: "sp", name: "Push", exercises: [exercise], startedAt: nowMs()))
        defer { win.endEditing(true); win.isHidden = true }
        wvc.openedId = exercise.id
        wvc.render(animated: false)
        func set(_ i: Int) throws -> TrainingSet { try XCTUnwrap(TrackStore.shared.state.active?.exercises[0].sets[i]) }
        let open = try XCTUnwrap(wvc.cardsById[exercise.id]?.setRowViews["kt1"])
        XCTAssertTrue(open.kgField.becomeFirstResponder())
        open.kgField.text = "82.5"
        leave()
        XCTAssertEqual(try set(0).kg, 82.5)
        XCTAssertFalse(try set(0).done, "Leaving the app must not tick a set")
        XCTAssertTrue(open.kgField.isFirstResponder, "The keyboard stays for when the app comes back")

        // A ticked set whose box is empty for a moment keeps its tick and its numbers
        let ticked = try XCTUnwrap(wvc.cardsById[exercise.id]?.setRowViews["kt2"])
        XCTAssertTrue(ticked.repsField.becomeFirstResponder())
        ticked.repsField.text = ""
        leave()
        XCTAssertTrue(try set(1).done)
        XCTAssertEqual(try set(1).reps, 8)
        ticked.repsField.text = "9"
        leave()
        XCTAssertEqual(try set(1).reps, 9)
        XCTAssertTrue(try set(1).done)
    }

    @MainActor
    func testLeavingTheAppKeepsTheWorkoutNoteBeingTyped() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let now = nowMs()
        var st = Training.initial
        st.sessions = [Session(id: "s_note", splitId: "sp", name: "Push", exercises: [
            Exercise(name: "Bench Press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)]),
        ], startedAt: now - 3_600_000, finishedAt: now)]
        TrackStore.shared.commit { _ in st }
        let page = SessionViewController(sessionId: "s_note")
        let win = realWindow(page, width: 393)
        defer { win.endEditing(true); win.isHidden = true }

        let note = try XCTUnwrap(subviews(UITextView.self, in: page.view).first)
        XCTAssertTrue(note.becomeFirstResponder())
        note.text = "Felt strong"
        NotificationCenter.default.post(name: .trackKeepTyping, object: nil)
        XCTAssertEqual(TrackStore.shared.state.sessions.first?.notes, "Felt strong")
        XCTAssertTrue(note.isFirstResponder && note.window != nil, "The page must not be drawn again under the keyboard")
    }

    // MARK: - New user pages and Edit workout errors
    @MainActor
    private func realWindow(_ root: UIViewController, width: CGFloat) -> UIWindow {
        let win: UIWindow
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
            ?? UIApplication.shared.connectedScenes.first as? UIWindowScene {
            win = UIWindow(windowScene: scene)
        } else {
            win = UIWindow(frame: .zero)
        }
        win.frame = CGRect(x: 0, y: 0, width: width, height: 852)
        win.rootViewController = root
        if let page = root as? WorkoutViewController { shownPages.add(page) }
        win.makeKeyAndVisible()
        win.layoutIfNeeded()
        return win
    }

    @MainActor
    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { sub in ((sub as? T).map { [$0] } ?? []) + subviews(type, in: sub) }
    }

    @MainActor
    func testEditWorkoutSavePointsAtTheWrongBox() throws {
        let now = nowMs()
        let session = Session(id: "s_cue", splitId: "sp", name: "Push", exercises: [
            Exercise(name: "Bench Press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)]),
            Exercise(name: "Overhead Press", sets: [TrainingSet(kg: 50, reps: 8, rir: 1, done: true)]),
        ], startedAt: now - 3_600_000, finishedAt: now)
        let editVC = EditSessionSheetController(session: session)
        let win = realWindow(editVC, width: 393)
        defer { win.isHidden = true }

        let reps = subviews(SunkField.self, in: editVC.view).filter { $0.accessibilityLabel == "Reps, set 1" }
        XCTAssertEqual(reps.count, 2)
        // The second exercise starts closed: Save must open it and put the cursor in its empty box
        reps[1].text = ""
        reps[1].sendActions(for: .editingChanged)
        // A slow Mac can stall for longer than the shake lasts: slow only this box, so the shake is still there to see
        reps[1].layer.speed = 0.05
        editVC.save()
        XCTAssertTrue(reps[1].isInvalid, "The empty box must turn red")
        XCTAssertTrue(reps[1].isFirstResponder, "The cursor must land in the empty box")
        XCTAssertFalse(reps[0].isInvalid, "A correct box must stay normal")
        XCTAssertNil(reps[1].layer.animation(forKey: Motion.shakeKey), "The shake must wait for the card to open")
        runLoop { reps[1].layer.animation(forKey: Motion.shakeKey) != nil }
        XCTAssertNotNil(reps[1].layer.animation(forKey: Motion.shakeKey), "The box must shake once its card is open")

        reps[1].text = "8"
        reps[1].sendActions(for: .editingChanged)
        XCTAssertFalse(reps[1].isInvalid, "Typing must clear the red")

        // Every wrong box turns red at once, the cursor starts at the first
        let row = subviews(SunkField.self, in: try XCTUnwrap(reps[1].superview))
        XCTAssertEqual(row.count, 3)
        for (box, text) in zip(row, ["", "", "99"]) {
            box.text = text
            box.sendActions(for: .editingChanged)
        }
        editVC.save()
        XCTAssertTrue(row.allSatisfy(\.isInvalid), "Every wrong box must turn red at once")
        XCTAssertTrue(row[0].isFirstResponder, "The cursor must start at the first wrong box")

        // A finished set reads an empty RIR as 0, so that box stays normal
        row[2].text = ""
        row[2].sendActions(for: .editingChanged)
        editVC.save()
        XCTAssertEqual(row.map(\.isInvalid), [true, true, false])
    }

    @MainActor
    func testBodyFigureCoversEveryRankedMuscleAndFitsSmallPhone() {
        let parts = BodyShapes.front + BodyShapes.back
        XCTAssertEqual(Set(parts.compactMap(\.muscle)), Set(MuscleRanks.muscles), "The body must show exactly the muscles Track ranks")
        for part in parts {
            let points = BodyShapes.points(part.outline)
            XCTAssertGreaterThan(points.count, 3)
            XCTAssertTrue(points.allSatisfy { (0...BodyShapes.box.width / 2).contains($0.at.x) && (0...BodyShapes.box.height).contains($0.at.y) })
        }

        let restore = beginIsolatedStore()
        defer { restore() }
        TrackStore.shared.commit { _ in .initial }
        let win = realWindow(RankViewController(), width: 320)
        defer { win.isHidden = true }
        let bodies = subviews(BodyView.self, in: win)
        XCTAssertEqual(bodies.count, 2, "A new user's Rank page shows the body from the front and the back")
        for body in bodies {
            let frame = body.convert(body.bounds, to: win)
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, 320)
            XCTAssertEqual(frame.width / frame.height, 0.5, accuracy: 0.01)
        }
    }

    @MainActor
    func testRankPageColoursTheBodyAndFitsSmallPhones() throws {
        let restore = beginIsolatedStore()
        defer { restore() }
        let now = nowMs()
        let session = Session(id: "s_body", splitId: "sp", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 90, reps: 8, rir: 1, done: true)]),
            Exercise(name: "Romanian deadlift", sets: [TrainingSet(kg: 105, reps: 8, rir: 1, done: true)]),
            Exercise(name: "Cable crunch", sets: [TrainingSet(kg: 40, reps: 8, rir: 1, done: true)]),
        ], startedAt: now - 3_600_000, finishedAt: now)

        // CI uploads this folder with the tour's pictures
        let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)

        for sessions in [[session], []] {
            var st = Training.initial
            st.sessions = sessions
            st.settings.bodyweight = 76
            TrackStore.shared.commit { _ in st }
            let ranked = MuscleRanks.compute(sessions, bodyweightKg: 76, choices: [:]).filter { $0.best != nil }
            XCTAssertEqual(ranked.isEmpty, sessions.isEmpty)

            for width in [CGFloat(320), 375] {
                let win = realWindow(RankViewController(), width: width)
                defer { win.isHidden = true }
                let shot = UIGraphicsImageRenderer(bounds: win.bounds).pngData { _ in _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
                try? shot.write(to: shotDir.appendingPathComponent("unit-rank-\(Int(width))-\(sessions.isEmpty ? "unranked" : "ranked").png"))

                let bodies = subviews(BodyView.self, in: win)
                XCTAssertEqual(bodies.count, 1, "The Rank page shows one side of the body at a time")
                let front = try XCTUnwrap(bodies.first)
                let fills = (front.layer.sublayers ?? []).compactMap { ($0 as? CAShapeLayer)?.fillColor }
                for (i, color) in Tokens.Color.bodyRank.enumerated() {
                    XCTAssertEqual(fills.contains(color.cgColor), ranked.contains { $0.rank == i }, "Only a rank someone holds may colour the body")
                }
                XCTAssertLessThanOrEqual(front.convert(front.bounds, to: win).maxX, width - Tokens.Space.s4)

                for label in subviews(UILabel.self, in: win) where label.numberOfLines == 0 {
                    let needs = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                    XCTAssertLessThanOrEqual(needs.height, label.bounds.height + 1, "Cut off at \(width): \(label.text ?? "")")
                }
                let word = try XCTUnwrap(subviews(UILabel.self, in: win).first {
                    $0.numberOfLines == 1 && $0.text == (ranked.isEmpty ? "Unranked" : MuscleRanks.ranks[MuscleRanks.overallRank(ranked).rank])
                })
                XCTAssertGreaterThanOrEqual(word.bounds.width + 0.5, word.intrinsicContentSize.width, "The rank word must not be cut")

                let backButton = try XCTUnwrap(subviews(UIButton.self, in: win).first { $0.accessibilityLabel == "Back view" })
                backButton.sendActions(for: .touchUpInside)
                let after = subviews(BodyView.self, in: win)
                XCTAssertEqual(after.count, 1)
                XCTAssertFalse(after.first === front, "Back view must swap the body")
            }
        }
    }

    /// Every state of the finish page on three phone widths: nothing cut, and a day without badges fits the screen.
    @MainActor
    func testFinishPageFitsInEveryState() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)

        let day: Int64 = 86_400_000, start = nowMs() - 20 * day
        func workout(_ n: Int, _ lifts: [(String, Double)]) -> Session {
            Session(id: "finish_\(n)", splitId: "sp", name: "Push", exercises: lifts.map { name, kg in
                Exercise(name: name, sets: (0..<3).map { _ in TrainingSet(kg: kg, reps: 8, rir: 1, done: true) })
            }, startedAt: start + Int64(n) * day, finishedAt: start + Int64(n) * day + 3_360_000)
        }
        let push: [(String, Double)] = [("Bench press", 85), ("Overhead press", 50), ("Barbell curl", 32.5)]
        let before = (1...7).map { workout($0, push) }
        let states: [(name: String, sessions: [Session], bodyweight: Double?, title: String, word: String?)] = [
            ("normal", before + [workout(8, push)], 80, "Chest, shoulders, arms", nil),
            ("rank-up", before + [workout(8, [("Overhead press", 65)])], 80, "Shoulders are", "Strong"),
            ("no-bodyweight", [workout(1, push)], nil, "Unlock your ranks", nil),
            ("first", [workout(1, push)], 80, "Your first ranks", nil),
        ]
        for state in states {
            var st = Training.initial
            st.sessions = state.sessions
            st.settings.bodyweight = state.bodyweight
            TrackStore.shared.commit { _ in st }
            let pages = [CGFloat(320), 375, 393].map { width -> (CGFloat, CompleteViewController, UIWindow) in
                let page = CompleteViewController(sessionId: state.sessions.last!.id)
                return (width, page, realWindow(page, width: width))
            }
            defer { pages.forEach { $0.2.isHidden = true } }
            // Past the entrance, the hold and the swap to the new rank
            runLoop(seconds: 2)

            for (width, page, win) in pages {
                let at = "\(state.name) at \(Int(width))"
                let shot = UIGraphicsImageRenderer(bounds: win.bounds).pngData { _ in _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
                try? shot.write(to: shotDir.appendingPathComponent("unit-finish-\(state.name)-\(Int(width)).png"))

                let labels = subviews(UILabel.self, in: win).filter { label in
                    sequence(first: label as UIView, next: \.superview).allSatisfy { !$0.isHidden }
                }
                XCTAssertTrue(labels.contains { $0.text == state.title }, at)
                if let word = state.word {
                    XCTAssertTrue(labels.contains { $0.text == word }, "The new rank has replaced the old one, \(at)")
                }
                for label in labels {
                    let needs = label.sizeThatFits(CGSize(width: label.numberOfLines == 1 ? .greatestFiniteMagnitude : label.bounds.width, height: .greatestFiniteMagnitude))
                    XCTAssertLessThanOrEqual(needs.height, label.bounds.height + 1, "Cut off, \(at): \(label.text ?? "")")
                    if label.numberOfLines == 1 {
                        XCTAssertLessThanOrEqual(needs.width, label.bounds.width + 1, "Cut off, \(at): \(label.text ?? "")")
                    }
                }

                let bodies = subviews(BodyView.self, in: win)
                XCTAssertEqual(bodies.count, 2, at)
                for body in bodies {
                    let frame = body.convert(body.bounds, to: win)
                    XCTAssertGreaterThanOrEqual(frame.minX, 2 * Tokens.Space.s4 - 1, at)
                    XCTAssertLessThanOrEqual(frame.maxX, width - 2 * Tokens.Space.s4 + 1, at)
                    XCTAssertGreaterThanOrEqual(frame.height, width - 4 * Tokens.Space.s4 - 2 * Tokens.Space.s6 - 1, "The bodies stay big, \(at)")
                }
                let scroll = try XCTUnwrap(subviews(UIScrollView.self, in: page.view).first)
                if state.sessions.count > 1 && width == 393 {
                    XCTAssertLessThanOrEqual(scroll.contentSize.height, scroll.bounds.inset(by: scroll.adjustedContentInset).height + 1, "A day without badges must not scroll, \(at)")
                }
            }

            if state.bodyweight == nil {
                let (_, page, win) = pages[2]
                let row = try XCTUnwrap(subviews(CardRowButton.self, in: win).first { $0.accessibilityLabel == state.title })
                row.sendActions(for: .touchUpInside)
                XCTAssertTrue(page.presentedViewController is TrackSheetController, "The card asks for the bodyweight")
                TrackStore.shared.commit { s in var n = s; n.settings.bodyweight = 80; return n }
                runLoop(seconds: 0.5)
                XCTAssertEqual(row.accessibilityLabel, "Your first ranks", "The entered bodyweight shows its ranks at once")
            }
        }
    }

    @MainActor
    func testPopUpTurnsIntoTheNextOne() throws {
        let page = UIViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        func wait() { settle(win) }
        let before = win.subviews.count

        let first = TrackSheetController(title: "First")
        var closes = 0
        first.onDismissed = { closes += 1 }
        page.present(first, animated: false)
        wait()

        let second = TrackSheetController(title: "Second")
        var closesBeforeNext = 0
        first.turnInto { closesBeforeNext = closes; page.topMostPresenter.present(second, animated: true) }
        XCTAssertTrue(page.topMostPresenter === second, "The next pop-up starts in the same tap")
        XCTAssertEqual(closesBeforeNext, 1, "The first has closed before the next one opens")
        wait()
        XCTAssertTrue(page.topMostPresenter === second)
        for view in sequence(first: second.surface as UIView, next: { $0.superview }) { XCTAssertFalse(view.isHidden, "The next pop-up shows") }
        XCTAssertEqual(first.presentationController?.containerView?.isHidden, true, "The first one doesn't")
        XCTAssertEqual(second.topFade.alpha, 0, "Nothing is dimmed before it scrolls")
        XCTAssertEqual(closes, 1)
        XCTAssertEqual(second.surface.alpha, 1)
        XCTAssertEqual(second.surface.transform, .identity)
        XCTAssertEqual(subviews(GradientSurfaceView.self, in: win).filter { $0.bounds.width == second.surface.bounds.width && $0 !== second.surface && $0 !== first.surface }.count, 0, "The flying card must be gone")

        second.turnInto {}
        wait()
        XCTAssertNil(page.presentedViewController)
        XCTAssertEqual(win.subviews.count, before, "With no next pop-up nothing may stay over the page")

        // Two changes in a row, then closed as its X does: all of them go, and the page can open another at once.
        let sheets = ["A", "B", "C"].map { TrackSheetController(title: $0) }
        var gone: [Int] = []
        for (i, sheet) in sheets.enumerated() { sheet.onDismissed = { gone.append(i) } }
        page.present(sheets[0], animated: false)
        wait()
        sheets[0].turnInto { page.topMostPresenter.present(sheets[1], animated: true) }
        wait()
        sheets[1].turnInto { page.topMostPresenter.present(sheets[2], animated: true) }
        wait()
        let last = TrackSheetController(title: "Last")
        sheets[2].dismiss(animated: true) { page.present(last, animated: false) }
        wait()
        XCTAssertEqual(gone, [0, 1, 2], "Each pop-up closes once, in order")
        XCTAssertTrue(page.presentedViewController === last, "The page is free as soon as the last one has closed")
        last.dismiss(animated: false)
        wait()
        XCTAssertEqual(win.subviews.count, before)
    }

    @MainActor
    func testChartNumbersRideOnTheirBars() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        // Same sets every week, other weights: Sets makes every bar as tall as the highest.
        let week: Int64 = 7 * 86_400_000
        let sessions = [40.0, 100, 60].enumerated().map { i, kg in
            let start = nowMs() - Int64(i) * week - 3_600_000
            return Session(id: "s_bar\(i)", splitId: "sp", name: "Push", exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: kg, reps: 8, rir: 1, done: true)])], startedAt: start, finishedAt: start + 1_800_000)
        }
        TrackStore.shared.commit { s in var n = s; n.sessions = sessions; return n }

        let page = ProgressViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        let host = try XCTUnwrap(subviews(UIStackView.self, in: page.view).first { $0.accessibilityIdentifier == "progressChart" })
        let seg = try XCTUnwrap(subviews(SegControl.self, in: page.view).first)
        seg.onChange?(1)

        let bars = subviews(UIView.self, in: host).filter { $0.layer.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner] }
            .map { $0.convert($0.bounds, to: host) }
        let leaving = host.subviews.compactMap { $0 as? UILabel }.filter { $0.text?.isEmpty == false }
        XCTAssertGreaterThanOrEqual(bars.count, 3)
        XCTAssertGreaterThanOrEqual(leaving.count, 6, "Three words in the head and three numbers fade out over the new chart")
        for word in leaving {
            XCTAssertFalse(bars.contains { $0.insetBy(dx: 0, dy: 1).intersects(word.frame) }, "A bar runs over \(word.text ?? "")")
        }
    }

    @MainActor
    func testFinishFromTheLockScreenAlwaysAsks() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let done = [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)]
        let active = Session(id: "s_link", splitId: "sp", name: "Push", exercises: [Exercise(name: "Bench Press", sets: done)], startedAt: nowMs() - 60_000, finishedAt: nil)
        TrackStore.shared.commit { s in var n = s; n.active = active; return n }

        let nav = TrackNavigationController(rootViewController: UIViewController())
        let win = realWindow(nav, width: 393)
        defer { win.isHidden = true }
        SceneDelegate.follow(try XCTUnwrap(WorkoutLink.finish), in: nav)
        XCTAssertTrue(nav.topViewController is WorkoutViewController)
        XCTAssertNotNil(nav.presentedViewController, "It asks first")
        XCTAssertEqual(TrackStore.shared.state.active?.id, "s_link", "Nothing ends without a yes")
    }

    /// Coming back hours later, with the workout page or its last question still open.
    @MainActor
    func testAWorkoutLeftOpenIsSavedAndUndoBringsItBack() throws {
        let restoreStore = beginIsolatedStore()
        let appNav = SceneDelegate.navController
        defer {
            SceneDelegate.navController = appNav
            restoreStore()
        }
        let hour: Int64 = 3_600_000
        for asking in [false, true] {
            // Leg press was removed while training, so Finish has a question
            let bench = Exercise(id: "lo_b", name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)])
            let press = Exercise(id: "lo_p", name: "Leg press", sets: [TrainingSet()])
            var open = Session(id: "s_lo", splitId: "sp_lo", name: "Push", exercises: [bench], startedAt: nowMs() - 9 * hour)
            open.lastLoggedAt = open.startedAt + hour
            var st = Training.initial
            st.splits = [Split(id: "sp_lo", name: "Push", exercises: [bench, press])]
            st.active = open
            TrackStore.shared.commit { _ in st }

            let page = WorkoutViewController()
            shownPages.add(page)
            let nav = TrackNavigationController(rootViewController: RootTabController())
            nav.pushViewController(page, animated: false)
            let win = realWindow(nav, width: 393)
            defer { win.isHidden = true }
            SceneDelegate.navController = nav
            settle(win)
            if asking {
                page.finishTapped()
                settle(win)
                XCTAssertTrue(page.presentedViewController is AskSheetController, "Finish asks about the split")
            }

            ToastManager.shared.onScreenChanged() // an Undo from another test would join this one
            SceneDelegate.saveForgottenWorkout()
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let toast = try XCTUnwrap(scenes.flatMap(\.windows).compactMap { $0 as? ToastWindow }.first)
            let message = subviews(UIView.self, in: toast) // held here, so a frozen Mac can't take Undo away
            settle(win)

            XCTAssertTrue(message.contains { ($0 as? UILabel)?.text == "Workout saved." })
            XCTAssertFalse(subviews(UILabel.self, in: toast).contains { $0.text == "No active workout." }, "It is saved once")
            XCTAssertNil(nav.presentedViewController)
            XCTAssertTrue(nav.topViewController is RootTabController, "The workout page closes")
            let saved = TrackStore.shared.state
            XCTAssertNil(saved.active)
            XCTAssertEqual(saved.sessions.map(\.id), ["s_lo"])
            XCTAssertEqual(saved.sessions.first?.finishedAt, open.lastLoggedAt, "It ends at its last set")
            XCTAssertEqual(saved.splits.first?.exercises.map(\.name), ["Bench press", "Leg press"], "Nobody was asked, so the split stays")
            if !asking {
                let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
                try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
                let shot = UIGraphicsImageRenderer(bounds: win.bounds).pngData { _ in
                    _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true)
                    _ = toast.drawHierarchy(in: toast.bounds, afterScreenUpdates: true)
                }
                try? shot.write(to: shotDir.appendingPathComponent("unit-left-open-message.png"))
            }

            let undo = try XCTUnwrap(message.compactMap { $0 as? UIButton }.last { $0.currentTitle == "Undo" })
            XCTAssertGreaterThanOrEqual(undo.bounds.width.rounded(.up), undo.intrinsicContentSize.width.rounded(.down), "A long message must not squash Undo")
            undo.sendActions(for: .touchUpInside)
            let back = TrackStore.shared.state
            XCTAssertEqual(back.active?.id, "s_lo", "Undo brings the workout back")
            XCTAssertEqual(back.active?.exercises, open.exercises)
            XCTAssertTrue(back.sessions.isEmpty)
            XCTAssertTrue(TrainingEngine.splitListChanged(back), "Finish can still ask about the split")
            SceneDelegate.saveForgottenWorkout()
            XCTAssertNotNil(TrackStore.shared.state.active, "Back to training: not saved again right away")
        }
    }

    @MainActor
    func testWorkoutOpensFromHomesCardAndGoesBackToIt() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let active = Session(id: "s_card", splitId: "sp", name: "Push", exercises: [Exercise(name: "Bench Press", sets: [TrainingSet()])], startedAt: nowMs() - 60_000, finishedAt: nil)
        TrackStore.shared.commit { s in var n = s; n.active = active; return n }

        let tabs = RootTabController()
        let nav = TrackNavigationController(rootViewController: tabs)
        let win = realWindow(nav, width: 393)
        defer { win.isHidden = true }
        func wait() { settle(win) }
        wait()
        /// Where the workout page's scroll view and Finish button have settled.
        func places() throws -> [CGFloat] {
            let page = try XCTUnwrap(nav.topViewController?.view)
            let scroll = try XCTUnwrap(subviews(UIScrollView.self, in: page).first)
            let finish = try XCTUnwrap(subviews(PillButton.self, in: page).first { $0.title == "Finish" })
            return [scroll.contentOffset.y, scroll.contentInset.top, finish.convert(finish.bounds, to: nil).minY]
        }
        nav.pushViewController(WorkoutViewController(), animated: true)
        wait()
        let slid = try places()
        nav.popToRootViewController(animated: false)
        wait()
        let lift = try XCTUnwrap(CardLift(tabs.workoutCard), "Home's card is in sight")
        nav.push(WorkoutViewController(), from: lift)
        let page = try XCTUnwrap(nav.topViewController as? WorkoutViewController)
        runLoop { page.view.superview is GradientSurfaceView }
        XCTAssertTrue(page.view.superview is GradientSurfaceView, "The page grows inside the card")
        XCTAssertEqual(page.view.bounds.size, win.bounds.size, "The card must not stretch the page")
        let finish = try XCTUnwrap(subviews(PillButton.self, in: page.view).first { $0.title == "Finish" })
        XCTAssertEqual(finish.alpha, 0, "The travelling button stands in for the page's own")
        wait()
        XCTAssertEqual(finish.alpha, 1)
        XCTAssertEqual(page.view.viewWithTag(MorphTag.name)?.alpha, 1)
        XCTAssertEqual(try places(), slid, "The page lands where a plain slide puts it")
        XCTAssertNil(page.view.mask)
        XCTAssertEqual(page.view.alpha, 1)
        XCTAssertEqual(page.view.convert(page.view.bounds, to: nil), win.bounds)

        TrackStore.shared.commit { s in
            var n = s
            n.active?.exercises[0].sets[0] = TrainingSet(kg: 80, reps: 8, rir: 1, done: true)
            return n
        }
        nav.popViewController(animated: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let card = try XCTUnwrap(tabs.workoutCard)
        XCTAssertTrue(subviews(UILabel.self, in: card).contains { $0.text == "1 of 1 set done" }, "The card is right while the page still shrinks into it")
        wait()
        XCTAssertTrue(nav.topViewController === tabs)
        XCTAssertNil(page.view.window)
        XCTAssertEqual(tabs.workoutCard?.alpha, 1)

        // By finger: the page turns into the card in step with it, and there is never a second card.
        // Measured while Home is on screen: off screen, iOS answers 0, 0 for where the card is.
        let resting = try XCTUnwrap(tabs.workoutCard)
        let small = resting.convert(resting.bounds, to: nil)
        let goOn = try XCTUnwrap(resting.viewWithTag(MorphTag.button))
        let to = goOn.convert(goOn.bounds, to: nil)
        XCTAssertGreaterThan(small.minY, 0)
        nav.push(WorkoutViewController(), from: CardLift(tabs.workoutCard))
        wait()
        let swiped = try XCTUnwrap(nav.topViewController as? WorkoutViewController)
        let settled = try places()
        let home = try XCTUnwrap(tabs.workoutCard)
        let finishPill = try XCTUnwrap(swiped.view.viewWithTag(MorphTag.button))
        let from = finishPill.convert(finishPill.bounds, to: nil)
        func shell() -> GradientSurfaceView? { swiped.view.superview?.subviews.compactMap { $0 as? GradientSurfaceView }.last }
        func drag(to share: CGFloat) throws {
            nav.dragBack(.changed, x: win.bounds.width * share, speed: 0)
            let box = try XCTUnwrap(shell(), "The page moves inside the card").frame
            XCTAssertEqual(box.minX, small.minX * share, accuracy: 0.5, "It must not float along with the finger")
            XCTAssertEqual(box.minY, small.minY * share, accuracy: 0.5)
            XCTAssertEqual(box.height, win.bounds.height + (small.height - win.bounds.height) * share, accuracy: 0.5)
            XCTAssertEqual(home.alpha, 0, "Home's own card would be a second card")
            XCTAssertEqual(shell()?.alpha, 1)
            let pills = try subviews(GradientSurfaceView.self, in: XCTUnwrap(shell())).filter { $0.surfaceKind == .green && $0 !== shell() }
            XCTAssertEqual(pills.count, 1, "One green button, never two")
            let pill = try XCTUnwrap(pills.first).convert(XCTUnwrap(pills.first).bounds, to: nil)
            if share == 0 { XCTAssertEqual(pill.minX, from.minX, accuracy: 1, "It leaves from Finish"); XCTAssertEqual(pill.width, from.width, accuracy: 1) }
            if share == 1 { XCTAssertEqual(pill.minX, to.minX, accuracy: 1, "It lands on Continue workout"); XCTAssertEqual(pill.minY, to.minY, accuracy: 1); XCTAssertEqual(pill.width, to.width, accuracy: 1) }
        }
        nav.dragBack(.began, x: 0, speed: 0)
        runLoop(seconds: 0.1)
        for share in [0, 0.3, 0.8, 1, 0.2] as [CGFloat] { try drag(to: share) }
        nav.dragBack(.ended, x: win.bounds.width * 0.2, speed: 0)
        wait()
        XCTAssertTrue(nav.topViewController === swiped, "Let go early: the workout grows back")
        XCTAssertEqual(try places(), settled)
        XCTAssertEqual(swiped.view.alpha, 1)
        XCTAssertNil(shell())
        XCTAssertEqual(home.alpha, 1)

        nav.dragBack(.began, x: 0, speed: 0)
        runLoop(seconds: 0.1)
        try drag(to: 0.5)
        nav.dragBack(.ended, x: win.bounds.width * 0.5, speed: 0)
        XCTAssertEqual(home.alpha, 0, "Still one card while it lands")
        wait()
        XCTAssertTrue(nav.topViewController === tabs)
        XCTAssertNil(swiped.view.window)
        XCTAssertEqual(tabs.workoutCard?.alpha, 1)

        // A quick flick: the finger is up before iOS starts the way back.
        nav.push(WorkoutViewController(), from: CardLift(tabs.workoutCard))
        wait()
        let flicked = try XCTUnwrap(nav.topViewController as? WorkoutViewController)
        nav.dragBack(.began, x: 0, speed: 1500)
        nav.dragBack(.changed, x: 25, speed: 1500)
        nav.dragBack(.ended, x: 25, speed: 1500)
        var heights: [CGFloat] = []
        runLoop {
            if let box = flicked.view.superview?.subviews.compactMap({ $0 as? GradientSurfaceView }).last?.layer.presentation()?.frame { heights.append(box.height) }
            return flicked.view.window == nil
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(heights.min()), small.height - 1, "The card shrinks from the page, it never grows out of nothing")
        wait()
        XCTAssertTrue(nav.topViewController === tabs)
        XCTAssertEqual(tabs.workoutCard?.alpha, 1)
    }

    @MainActor
    func testSpringEndsWhereItShouldWithoutSwingingPast() {
        for kick in [-3, 0, 4, 50] as [CGFloat] {
            let way = (0...60).map { Motion.spring(CGFloat($0) / 60, kick: kick) }
            XCTAssertEqual(way[0], 0, accuracy: 0.0001)
            XCTAssertEqual(way[60], 1, accuracy: 0.0001)
            XCTAssertTrue(zip(way, way.dropFirst()).allSatisfy { $0 <= $1 }, "It never turns back, kick \(kick)")
        }
    }

    func testLockScreenCardOffersTheRightNextStep() {
        let now = Date()
        var state = RestAttributes.ContentState(startedAt: now, until: now, setsDone: 1, setsPlanned: 2, nextSetLabel: "80 kg × 8")
        XCTAssertTrue(state.canLog)
        state.nextSetLabel = nil
        XCTAssertFalse(state.isFinished, "A set without numbers is still a set to do")
        state.setsDone = 2
        XCTAssertTrue(state.isFinished)
        state.setsPlanned = 0
        XCTAssertFalse(state.isFinished)
    }

    @MainActor
    func testRiseBuzzEndsWithTheBoom() throws {
        let pattern = try Haptics.risePattern(hits: [0.75, 2, 3.25], tail: 1)
        XCTAssertEqual(pattern.duration, 4.25, accuracy: 0.05, "The buzz must last until the boom has died away")
    }

    /// Reads the page's own pixels: the rank word can climb while the body stays Novice blue.
    @MainActor
    func testTutorialWelcomeBodyClimbsToElite() throws {
        XCTAssertFalse(Motion.isReduced, "Reduce Motion shows the finished body at once, so nothing would be tested")
        let page = TutorialWelcomeViewController(onNext: {})
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)

        /// The rank whose colour the middle of the chest is closest to.
        func chestRank(_ shot: String) throws -> Int {
            let body = try XCTUnwrap(subviews(BodyView.self, in: win).first)
            XCTAssertGreaterThan(body.bounds.height, 0, "The body must have a size")
            // A point well inside the right chest muscle, in the figure's own 200 x 400 box
            let chest = body.convert(CGPoint(x: body.bounds.width * 0.6, y: body.bounds.height * 0.24), to: win)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(bounds: win.bounds, format: format).image { _ in
                _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: shotDir.appendingPathComponent("unit-welcome-\(shot).png"))
            let pixel = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: chest.x.rounded(), y: chest.y.rounded(), width: 1, height: 1)))
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgba = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            func distance(_ color: UIColor) -> CGFloat {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
                color.getRed(&r, green: &g, blue: &b, alpha: nil)
                return abs(r * 255 - CGFloat(rgba[0])) + abs(g * 255 - CGFloat(rgba[1])) + abs(b * 255 - CGFloat(rgba[2]))
            }
            return try XCTUnwrap(Tokens.Color.rank.indices.min { distance(Tokens.Color.rank[$0]) < distance(Tokens.Color.rank[$1]) })
        }

        XCTAssertEqual(try chestRank("start"), 1, "The body starts as Novice")
        runLoop(seconds: Motion.travel * 10)
        XCTAssertEqual(try chestRank("end"), MuscleRanks.ranks.count - 1, "The body must reach Elite's colour, not only the word")
    }

    // MARK: - Item 7: Partly green tick reproduction (real window, animations on, multiple delays)
    @MainActor
    private func mountWorkoutInRealWindow(_ active: Session) -> (UIWindow, WorkoutViewController) {
        var st = Training.initial
        st.active = active
        TrackStore.shared.commit { _ in st }
        let win: UIWindow
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
            ?? UIApplication.shared.connectedScenes.first as? UIWindowScene {
            win = UIWindow(windowScene: scene)
        } else {
            win = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        win.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let wvc = WorkoutViewController()
        win.rootViewController = wvc
        shownPages.add(wvc)
        win.makeKeyAndVisible()
        win.layoutIfNeeded()
        return (win, wvc)
    }

    /// Counts turns, not seconds: a Mac that freezes for a minute uses up one turn, not the whole wait.
    @MainActor
    private func runLoop(seconds: TimeInterval = 30, until isDone: () -> Bool = { false }) {
        for _ in 0..<Int(seconds / 0.02) where !isDone() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// A second, then until no page or pop-up is on its way: on a Mac that freezes the second alone is gone too early.
    @MainActor
    private func settle(_ win: UIWindow) {
        runLoop(seconds: 1)
        runLoop {
            guard let root = win.rootViewController else { return true }
            return sequence(first: root, next: { $0.presentedViewController })
                .allSatisfy { $0.transitionCoordinator == nil && !$0.isBeingPresented && !$0.isBeingDismissed }
        }
    }

    @MainActor
    private func waitForCardAnimatorToFinish(_ wvc: WorkoutViewController) {
        runLoop { wvc.cardAnimator == nil }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    @MainActor
    private func assertDoneBtnFullSize(_ row: SetRowView, context: String) {
        let expected = Tokens.Size.control
        let btn = row.doneBtn
        let bg = btn.bgView
        XCTAssertFalse(btn.isHidden, "\(context): doneBtn should be visible")
        XCTAssertEqual(btn.frame.origin.x, 0, accuracy: 0.5, "\(context): doneBtn.x=\(btn.frame.origin.x)")
        XCTAssertEqual(btn.frame.origin.y, 0, accuracy: 0.5, "\(context): doneBtn.y=\(btn.frame.origin.y)")
        XCTAssertEqual(btn.frame.width, expected, accuracy: 0.5, "\(context): doneBtn.width=\(btn.frame.width) expected \(expected)")
        XCTAssertEqual(btn.frame.height, expected, accuracy: 0.5, "\(context): doneBtn.height=\(btn.frame.height) expected \(expected)")
        XCTAssertEqual(bg.frame.origin.x, 0, accuracy: 0.5, "\(context): bgView.x=\(bg.frame.origin.x)")
        XCTAssertEqual(bg.frame.origin.y, 0, accuracy: 0.5, "\(context): bgView.y=\(bg.frame.origin.y)")
        XCTAssertEqual(bg.frame.width, expected, accuracy: 0.5, "\(context): bgView.width=\(bg.frame.width) expected \(expected)")
        XCTAssertEqual(bg.frame.height, expected, accuracy: 0.5, "\(context): bgView.height=\(bg.frame.height) expected \(expected)")
    }

    @MainActor
    func testItem7a_PartlyGreenTick_OpenAThenOpenB() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        var anyInterrupted = false
        // 0: a slow Mac can use up the whole animation in the shortest wait.
        for delay in [0, 0.01, 0.03, 0.06] {
            let now = nowMs()
            let ex0 = Exercise(id: "i7a_0", name: "Bench Press", sets: [
                TrainingSet(id: "i7a_0_1", kg: 80, reps: 8, rir: 1, done: false),
            ])
            let exA = Exercise(id: "i7a_A", name: "Overhead Press", sets: [
                TrainingSet(id: "i7a_A_1", kg: 50, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7a_A_2", kg: 50, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7a_A_3", kg: 50, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7a_A_4", kg: 50, reps: 8, rir: 1, done: false),
            ])
            let exB = Exercise(id: "i7a_B", name: "Back squat", sets: [
                TrainingSet(id: "i7a_B_1", kg: 100, reps: 6, rir: 1, done: false),
                TrainingSet(id: "i7a_B_2", kg: 100, reps: 6, rir: 1, done: false),
                TrainingSet(id: "i7a_B_3", kg: 100, reps: 6, rir: 1, done: false),
            ])
            let (win, wvc) = mountWorkoutInRealWindow(Session(id: "s_i7a", splitId: "sp_7", name: "Push", exercises: [ex0, exA, exB], startedAt: now))
            defer { win.isHidden = true }

            // Open card A for the first time with animations on
            wvc.openedId = exA.id
            wvc.render(animated: true)
            if delay > 0 { RunLoop.main.run(until: Date().addingTimeInterval(delay)) }

            let wasRunning = wvc.cardAnimator?.isRunning == true
            let rowAtInterrupt = wvc.cardsById[exA.id]?.setRowViews["i7a_A_1"]
            let midBtnFrame = rowAtInterrupt?.doneBtn.layer.presentation()?.frame ?? rowAtInterrupt?.doneBtn.frame ?? .zero
            let midBgFrame = rowAtInterrupt?.doneBtn.bgView.layer.presentation()?.frame ?? rowAtInterrupt?.doneBtn.bgView.frame ?? .zero
            print("ITEM7a delay=\(delay)s interrupted=\(wasRunning) doneBtn=\(midBtnFrame) bgView=\(midBgFrame)")
            if wasRunning { anyInterrupted = true }

            // Interrupt by opening card B, wait for animations to finish
            wvc.openedId = exB.id
            wvc.render(animated: true)
            waitForCardAnimatorToFinish(wvc)

            // Return to card A, wait for animations to finish, then tick set 1
            wvc.openedId = exA.id
            wvc.render(animated: true)
            waitForCardAnimatorToFinish(wvc)

            let rowA = try XCTUnwrap(wvc.cardsById[exA.id]?.setRowViews["i7a_A_1"])
            rowA.undoneBtn.sendActions(for: .touchUpInside)
            waitForCardAnimatorToFinish(wvc)
            assertDoneBtnFullSize(rowA, context: "Item7a delay=\(delay)s")
        }
        XCTAssertTrue(anyInterrupted, "not tested: Item7a cardAnimator was never running at interruption")
    }

    @MainActor
    func testItem7b_PartlyGreenTick_OpenAThenTick() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        var anyInterrupted = false
        for delay in [0, 0.01, 0.03, 0.06] { // 0: see 7a
            let now = nowMs()
            let ex0 = Exercise(id: "i7b_0", name: "Bench Press", sets: [
                TrainingSet(id: "i7b_0_1", kg: 80, reps: 8, rir: 1, done: false),
            ])
            let exA = Exercise(id: "i7b_A", name: "Overhead Press", sets: [
                TrainingSet(id: "i7b_A_1", kg: 50, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7b_A_2", kg: 50, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7b_A_3", kg: 50, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7b_A_4", kg: 50, reps: 8, rir: 1, done: false),
            ])
            let exB = Exercise(id: "i7b_B", name: "Back squat", sets: [
                TrainingSet(id: "i7b_B_1", kg: 100, reps: 6, rir: 1, done: false),
            ])
            let (win, wvc) = mountWorkoutInRealWindow(Session(id: "s_i7b", splitId: "sp_7", name: "Push", exercises: [ex0, exA, exB], startedAt: now))
            defer { win.isHidden = true }

            // Open card A for the first time with animations on
            wvc.openedId = exA.id
            wvc.render(animated: true)
            if delay > 0 { RunLoop.main.run(until: Date().addingTimeInterval(delay)) }

            let wasRunning = wvc.cardAnimator?.isRunning == true
            let rowA = try XCTUnwrap(wvc.cardsById[exA.id]?.setRowViews["i7b_A_1"])
            let midBtnFrame = rowA.doneBtn.layer.presentation()?.frame ?? rowA.doneBtn.frame
            let midBgFrame = rowA.doneBtn.bgView.layer.presentation()?.frame ?? rowA.doneBtn.bgView.frame
            print("ITEM7b delay=\(delay)s interrupted=\(wasRunning) doneBtn=\(midBtnFrame) bgView=\(midBgFrame)")
            if wasRunning { anyInterrupted = true }

            // Tick its first set mid-animation
            rowA.undoneBtn.sendActions(for: .touchUpInside)
            waitForCardAnimatorToFinish(wvc)
            assertDoneBtnFullSize(rowA, context: "Item7b delay=\(delay)s")
        }
        XCTAssertTrue(anyInterrupted, "not tested: Item7b cardAnimator was never running at interruption")
    }

    @MainActor
    func testItem7c_PartlyGreenTick_AddSetTwiceThenTick() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        var anyInterrupted = false
        for delay in [0, 0.01, 0.03, 0.06] { // 0: see 7a
            let now = nowMs()
            let ex0 = Exercise(id: "i7c_0", name: "Bench Press", sets: [
                TrainingSet(id: "i7c_0_1", kg: 80, reps: 8, rir: 1, done: false),
                TrainingSet(id: "i7c_0_2", kg: 80, reps: 8, rir: 1, done: false),
            ])
            let ex1 = Exercise(id: "i7c_1", name: "Overhead Press", sets: [
                TrainingSet(id: "i7c_1_1", kg: 50, reps: 8, rir: 1, done: false),
            ])
            let (win, wvc) = mountWorkoutInRealWindow(Session(id: "s_i7c", splitId: "sp_7", name: "Push", exercises: [ex0, ex1], startedAt: now))
            defer { win.isHidden = true }

            // Add first new set
            TrackStore.shared.commit { state in
                TrainingEngine.updateActiveExercise(state, exerciseId: ex0.id) { cur in
                    var c = cur; c.sets = Sets.addSet(cur); return c
                }
            }
            let addedId1 = try XCTUnwrap(TrackStore.shared.state.active?.exercises[0].sets.last?.id)
            if delay > 0 { RunLoop.main.run(until: Date().addingTimeInterval(delay)) }

            let wasRunning = wvc.cardAnimator?.isRunning == true
            let row1 = try XCTUnwrap(wvc.cardsById[ex0.id]?.setRowViews[addedId1])
            let midBtnFrame = row1.doneBtn.layer.presentation()?.frame ?? row1.doneBtn.frame
            let midBgFrame = row1.doneBtn.bgView.layer.presentation()?.frame ?? row1.doneBtn.bgView.frame
            print("ITEM7c delay=\(delay)s interrupted=\(wasRunning) doneBtn=\(midBtnFrame) bgView=\(midBgFrame)")
            if wasRunning { anyInterrupted = true }

            // Add second new set mid-animation
            TrackStore.shared.commit { state in
                TrainingEngine.updateActiveExercise(state, exerciseId: ex0.id) { cur in
                    var c = cur; c.sets = Sets.addSet(cur); return c
                }
            }
            let addedId2 = try XCTUnwrap(TrackStore.shared.state.active?.exercises[0].sets.last?.id)
            waitForCardAnimatorToFinish(wvc)

            let row1Done = try XCTUnwrap(wvc.cardsById[ex0.id]?.setRowViews[addedId1])
            let row2Done = try XCTUnwrap(wvc.cardsById[ex0.id]?.setRowViews[addedId2])
            row1Done.undoneBtn.sendActions(for: .touchUpInside)
            row2Done.undoneBtn.sendActions(for: .touchUpInside)
            waitForCardAnimatorToFinish(wvc)
            assertDoneBtnFullSize(row1Done, context: "Item7c set1 delay=\(delay)s")
            assertDoneBtnFullSize(row2Done, context: "Item7c set2 delay=\(delay)s")
        }
        XCTAssertTrue(anyInterrupted, "not tested: Item7c cardAnimator was never running at interruption")
    }

    // MARK: - Slop Fix 1: Lock Screen synced label matches logNextSet after ticking a new weight that changes weightStep
    @MainActor
    func testSlop1_LockScreenStepMatchesAfterTickingNewWeight() {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        // History has 2 distinct Bench Press weights (60, 65) -> < 3 distinct, so step falls back to estimatedStep = 2.5 kg
        let hist1 = Session(
            id: "s_slop1_1", splitId: "sp_slop1", name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: 60, reps: 10, rir: 2, done: true)])],
            startedAt: now - 3 * 86_400_000, finishedAt: now - 3 * 86_400_000 + 3_600_000
        )
        let hist2 = Session(
            id: "s_slop1_2", splitId: "sp_slop1", name: "Push",
            exercises: [Exercise(name: "Bench Press", sets: [TrainingSet(kg: 65, reps: 10, rir: 2, done: true)])],
            startedAt: now - 2 * 86_400_000, finishedAt: now - 2 * 86_400_000 + 3_600_000
        )
        // Active workout: Set 1 typed 70 kg x 12 (not ticked yet -> step is still 2.5 kg), Set 2 blank
        let activeEx = Exercise(id: "ex_slop1", name: "Bench Press", sets: [
            TrainingSet(id: "set_s1", kg: 70, reps: 12, rir: 2, done: false),
            TrainingSet(id: "set_s2", kg: nil, reps: nil, rir: nil, done: false),
        ])
        var st = Training.initial
        st.sessions = [hist2, hist1]
        st.settings.suggest = true
        st.settings.repGoal = 12
        st.active = Session(id: "act_slop1", splitId: "sp_slop1", name: "Push", exercises: [activeEx], startedAt: now)
        TrackStore.shared.commit { _ in st }

        let wvc = WorkoutViewController()
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        wvc.view.frame = host.bounds
        host.addSubview(wvc.view)
        host.layoutIfNeeded()

        // Render populates cachedWeightSteps for 70 kg with step = 2.5 kg.
        // Now tick Set 1 (70 kg x 12) -> 3 distinct done weights [60, 65, 70] -> learned step becomes 5.0 kg -> next set = 75 kg x 8.
        TrackStore.shared.commit { cur in
            var n = cur
            n.active?.exercises[0].sets[0].done = true
            return n
        }
        let freshLabel = RestTimer.nextLoggableSet(in: TrackStore.shared.state)?.label
        XCTAssertEqual(freshLabel, "75 kg × 8", "Fresh nextLoggableSet must learn the 5 kg step after ticking 70 kg")
        XCTAssertEqual(RestLive.lastSyncedNextSetLabel, freshLabel, "Synced Lock Screen label must match fresh nextLoggableSet after ticking a new weight")
    }

    // MARK: - Slop Fix 2.1: Suggested kg and reps placeholder uses Tokens.Color.placeholder and keeps plain .placeholder text
    @MainActor
    func testSlop2_1_SuggestedPlaceholderUsesTokenColor() throws {
        let row = SetRowView(setId: "s_ph")
        let set = TrainingSet(id: "s_ph", kg: nil, reps: nil, rir: nil, done: false)
        let hint = SuggestedSets.Target(kg: 80, reps: 8, rir: 2, rule: .same)
        row.configure(
            set: set, label: "1", isNext: true, unit: .kg, autoLog: true, prKg: nil,
            hint: hint, lastText: "80×8", lastObj: nil, armed: false, justCompleted: false, callbacks: nil
        )
        XCTAssertEqual(row.kgField.placeholder, "80", "kgField.placeholder must remain readable for readInput(fillHint:)")
        XCTAssertEqual(row.repsField.placeholder, "8", "repsField.placeholder must remain readable for readInput(fillHint:)")
        let kgColor = row.kgField.attributedPlaceholder?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        let repsColor = row.repsField.attributedPlaceholder?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        XCTAssertEqual(kgColor, Tokens.Color.placeholder, "kgField placeholder must use Tokens.Color.placeholder")
        XCTAssertEqual(repsColor, Tokens.Color.placeholder, "repsField placeholder must use Tokens.Color.placeholder")
    }

    // MARK: - Slop Fix 3.8: TrackNavigationController owns a single TopFadeView above pushed pages covering the status bar
    @MainActor
    func testSlop3_8_NavigationControllerHasSingleTopFadeOverStatusBar() throws {
        let root = UIViewController()
        let nav = TrackNavigationController(rootViewController: root)
        let win = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        win.rootViewController = nav
        win.makeKeyAndVisible()
        nav.pushViewController(LiftViewController(exerciseName: "Bench Press"), animated: false)
        win.layoutIfNeeded()
        defer { win.isHidden = true }

        let fades = nav.view.subviews.compactMap { $0 as? TopFadeView }
        XCTAssertEqual(fades.count, 1, "TrackNavigationController must own exactly one TopFadeView")
        let fade = try XCTUnwrap(fades.first)
        XCTAssertTrue(nav.view.subviews.last === fade, "TopFadeView must sit above pushed page content")
        XCTAssertEqual(fade.frame.minY, 0, accuracy: 0.5, "TopFadeView must start at the top edge")
        XCTAssertEqual(fade.frame.width, nav.view.bounds.width, accuracy: 0.5, "TopFadeView must span full width")
        XCTAssertGreaterThanOrEqual(fade.frame.maxY, nav.view.safeAreaInsets.top, "TopFadeView must cover the entire status bar")
    }

    // MARK: - Feature #5: Share from Complete keeps Dark default, shows Photo row, switches to Clear on photo & back on remove
    @MainActor
    func testCompleteSharePhotoFlow() {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }

        let now = nowMs()
        let sess = Session(
            id: "s_share_complete",
            splitId: "sp_sh",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)])],
            startedAt: now - 3_600_000,
            finishedAt: now
        )
        var st = Training.initial
        st.sessions = [sess]
        TrackStore.shared.commit { _ in st }

        let vc = WorkoutShareSheetController(sessionId: sess.id, showPhotoRowOnDark: true)
        _ = vc.view

        // Starts on Dark with Photo row visible and Ink hidden
        XCTAssertFalse(vc.isTransparent, "Share from Complete must default to Dark")
        XCTAssertFalse(vc.photoRowWrap.isHidden, "Photo row must be visible on Dark when opened from Complete")
        XCTAssertTrue(vc.inkRowWrap.isHidden, "Ink must stay hidden on Dark")

        // Picking a photo from Dark switches to Clear BEFORE refresh and keeps Ink hidden
        let sample = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        vc.setPickedPhoto(sample)
        XCTAssertTrue(vc.isTransparent, "Picking a photo from Dark must switch background to Clear")
        XCTAssertFalse(vc.photoRowWrap.isHidden, "Photo row must remain visible with a photo")
        XCTAssertTrue(vc.inkRowWrap.isHidden, "Ink must stay hidden when a photo is picked")

        // Removing a photo that was picked from Dark returns to Dark with Photo row still showing
        vc.setPickedPhoto(nil)
        XCTAssertFalse(vc.isTransparent, "Removing a photo picked from Dark must return to Dark")
        XCTAssertFalse(vc.photoRowWrap.isHidden, "Photo row must stay visible after returning to Dark")
        XCTAssertTrue(vc.inkRowWrap.isHidden, "Ink must stay hidden on Dark")
    }

    // MARK: - Tutorial
    @MainActor
    func testTutorialStartsEmptyAndAlwaysEndsWithARank() {
        let start = TutorialViewController.makeDemoTraining(unit: .lb)
        XCTAssertTrue(start.splits.isEmpty && start.sessions.isEmpty && start.active == nil, "The tutorial starts like a new user's app")
        XCTAssertEqual(start.settings.unit, .lb)

        func finished(_ kg: Double, _ reps: Int) -> Training {
            var state = start
            state.sessions = [Session(
                id: "s_tut",
                splitId: "sp_tut",
                name: "Push",
                exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: kg, reps: reps, rir: 2, done: true)])],
                startedAt: nowMs() - 60_000,
                finishedAt: nowMs()
            )]
            return state
        }
        func hasRank(_ state: Training) -> Bool {
            MuscleRanks.compute(state.sessions, bodyweightKg: 78).contains { $0.best != nil }
        }

        let ranked = finished(80, 8)
        XCTAssertEqual(TutorialViewController.withRankedChest(ranked), ranked, "A set that ranks stays as typed")

        let noWeight = finished(0, 10)
        XCTAssertFalse(hasRank(noWeight), "A bench press without weight doesn't rank")
        XCTAssertTrue(hasRank(TutorialViewController.withRankedChest(noWeight)), "The last page must still show a rank")
    }

    // MARK: - Heights glide, never jump
    @MainActor
    func testAddSplitPillsGlideTheHeight() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let root = UIViewController()
        let win = realWindow(root, width: 393)
        defer { win.isHidden = true }
        let sheet = AddSplitSheetController { _ in }
        root.present(sheet, animated: false)
        runLoop { sheet.view.window != nil && !sheet.isBeingPresented }
        runLoop(seconds: 0.2)
        let seg = try XCTUnwrap(subviews(SegControl.self, in: sheet.pinnedContainer).first)
        func pick(_ i: Int) {
            seg.setSelected(i, animated: false)
            seg.onChange?(i)
        }
        let newHeight = sheet.surface.bounds.height
        let parts = sheet.surface.subviews.count

        pick(1)
        XCTAssertGreaterThan(abs(sheet.surface.bounds.height - newHeight), 1, "New and Paste differ in height")
        XCTAssertFalse((sheet.surface.layer.animationKeys() ?? []).isEmpty, "The card must glide to the new height")

        // Back again before the first glide ends
        runLoop(seconds: 0.06)
        pick(0)
        XCTAssertFalse((sheet.surface.layer.animationKeys() ?? []).isEmpty, "A quick second tap must glide too")
        runLoop { sheet.surface.subviews.count == parts && sheet.scrollView.alpha == 1 }
        XCTAssertEqual(sheet.surface.subviews.count, parts, "All leaving snapshots must be gone")
        XCTAssertEqual(sheet.surface.bounds.height, newHeight, accuracy: 0.5)
        XCTAssertEqual(sheet.scrollView.alpha, 1)
        XCTAssertEqual(sheet.footContainer.alpha, 1)
    }

    @MainActor
    func testAddSplitWordsNeverOverlap() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let root = UIViewController()
        let win = realWindow(root, width: 393)
        defer { win.isHidden = true }
        let sheet = AddSplitSheetController { _ in }
        root.present(sheet, animated: false)
        runLoop { sheet.view.window != nil && !sheet.isBeingPresented }
        runLoop(seconds: 0.2)
        let seg = try XCTUnwrap(subviews(SegControl.self, in: sheet.pinnedContainer).first)
        let base = Set(sheet.surface.subviews.map(ObjectIdentifier.init))

        for (target, label) in [(1, "New -> Paste"), (0, "Paste -> New")] {
            seg.setSelected(target, animated: false)
            seg.onChange?(target)
            let leaving = sheet.surface.subviews.filter { !base.contains(ObjectIdentifier($0)) }
            XCTAssertFalse(leaving.isEmpty, "\(label): expected outgoing snapshots while switching")

            var peakOverlap: Float = 0
            var sawOld = false
            var sawNew = false
            for _ in 0..<60 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                let oldAlpha = leaving
                    .filter { $0.superview != nil }
                    .map { ($0.layer.presentation() ?? $0.layer).opacity }
                    .max() ?? 0
                let newAlpha = max(
                    (sheet.scrollView.layer.presentation() ?? sheet.scrollView.layer).opacity,
                    (sheet.footContainer.layer.presentation() ?? sheet.footContainer.layer).opacity
                )
                if oldAlpha > 0.2 { sawOld = true }
                if newAlpha > 0.2 { sawNew = true }
                peakOverlap = max(peakOverlap, min(oldAlpha, newAlpha))
            }
            XCTAssertTrue(sawOld && sawNew, "\(label): must observe both old and new words during the switch")
            XCTAssertLessThan(peakOverlap, 0.15, "\(label): old and new words overlapped (min visible opacity \(peakOverlap))")
        }
    }

    @MainActor
    func testSplitRowGlidesOpenAndShut() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let split = Split(id: "sp_glide", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(), TrainingSet()]),
            Exercise(name: "Overhead press", sets: [TrainingSet()]),
        ])
        var st = Training.initial
        st.splits = [split]
        TrackStore.shared.commit { _ in st }
        let page = SplitViewController(splitId: split.id)
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        runLoop(seconds: 0.2)
        func card() throws -> UIView {
            try XCTUnwrap(subviews(GradientSurfaceView.self, in: page.view).first { $0.accessibilityIdentifier == "splitEx.\(split.exercises[0].id)" })
        }
        func addBtn() throws -> PillButton {
            try XCTUnwrap(subviews(PillButton.self, in: page.view).first { $0.title == "Add exercise" })
        }
        let shut = try card().bounds.height
        for (opens, word) in [(true, "open"), (false, "shut")] {
            let row = try card()
            try XCTUnwrap(subviews(UIControl.self, in: row).first).sendActions(for: .touchUpInside)
            let now = try card()
            XCTAssertEqual(now.bounds.height > shut + 1, opens, "The row must be \(word)")
            XCTAssertFalse((now.layer.animationKeys() ?? []).isEmpty, "The card must glide \(word)")
            XCTAssertFalse((try addBtn().layer.animationKeys() ?? []).isEmpty, "Add exercise must glide \(word) with the card")
            runLoop(seconds: 0.8)
        }
        let settled = try card()
        XCTAssertEqual(settled.bounds.height, shut, accuracy: 0.5)
        XCTAssertFalse(settled.subviews.contains { $0.accessibilityElementsHidden }, "The closing strip must be gone")

        // Quick second tap while still gliding open
        try XCTUnwrap(subviews(UIControl.self, in: settled).first).sendActions(for: .touchUpInside)
        runLoop(seconds: 0.06)
        let mid = try card()
        try XCTUnwrap(subviews(UIControl.self, in: mid).first).sendActions(for: .touchUpInside)
        let back = try card()
        XCTAssertEqual(back.bounds.height, shut, accuracy: 0.5, "A quick second tap must shut the row")
        XCTAssertFalse((back.layer.animationKeys() ?? []).isEmpty, "A quick second tap must glide shut too")
        runLoop(seconds: 0.8)
        let afterQuick = try card()
        XCTAssertEqual(afterQuick.bounds.height, shut, accuracy: 0.5)
        XCTAssertFalse(afterQuick.subviews.contains { $0.accessibilityElementsHidden }, "The closing strip must be gone after a quick second tap")
    }

    @MainActor
    func testCalendarGlidesToAMonthWithOtherWeeks() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let page = HistoryViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        runLoop(seconds: 0.2)

        func back() throws -> (button: ControlButton, card: UIView, host: UIView) {
            let button = try XCTUnwrap(subviews(ControlButton.self, in: page.view).first { $0.accessibilityLabel == "Previous month" })
            var card: UIView = button
            while !(card is GradientSurfaceView) || card is ControlButton { card = try XCTUnwrap(card.superview) }
            let host = try XCTUnwrap(card.superview)
            return (button, card, host)
        }
        // Any twelve months in a row hold months with different numbers of weeks.
        for _ in 0..<12 {
            runLoop(seconds: 0.6)
            let old = try back()
            let height = old.card.bounds.height
            old.button.sendActions(for: .touchUpInside)
            let new = try back()
            guard abs(new.card.bounds.height - height) > 1 else { continue }
            XCTAssertFalse((new.card.layer.animationKeys() ?? []).isEmpty, "The calendar must glide to its new height")
            XCTAssertTrue((new.host.layer.animationKeys() ?? []).isEmpty, "Days must change at once with no cross-fade on calendarHost")
            return
        }
        XCTFail("No month with another number of weeks")
    }

    @MainActor
    func testCalendarRecapGlidesListAndLeavesAtOnce() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let cal = Calendar.current
        let curStart = cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
        let prevDay = cal.date(byAdding: .day, value: -15, to: curStart)!
        let prevMs = Int64(prevDay.timeIntervalSince1970 * 1000)
        var st = Training.initial
        st.sessions = [Session(
            id: "s_cal_recap",
            splitId: "sp_cal",
            name: "Push",
            exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)])],
            startedAt: prevMs - 1_800_000,
            finishedAt: prevMs
        )]
        TrackStore.shared.commit { _ in st }

        let page = HistoryViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        runLoop(seconds: 0.2)

        func monthControls() throws -> (prev: ControlButton, next: ControlButton, calendarHost: UIView, recapHost: UIView, listHost: UIView) {
            let prev = try XCTUnwrap(subviews(ControlButton.self, in: page.view).first { $0.accessibilityLabel == "Previous month" })
            let next = try XCTUnwrap(subviews(ControlButton.self, in: page.view).first { $0.accessibilityLabel == "Next month" })
            var card: UIView = prev
            while !(card is GradientSurfaceView) || card is ControlButton { card = try XCTUnwrap(card.superview) }
            let calendarHost = try XCTUnwrap(card.superview)
            let contentStack = try XCTUnwrap(calendarHost.superview as? UIStackView)
            return (prev, next, calendarHost, contentStack.arrangedSubviews[2], contentStack.arrangedSubviews[3])
        }

        let initial = try monthControls()
        initial.prev.sendActions(for: .touchUpInside)
        XCTAssertFalse(initial.recapHost.isHidden, "Previous month has a recap")
        let downKeys = initial.listHost.layer.animationKeys() ?? []
        XCTAssertFalse(downKeys.isEmpty, "The list must glide for the recap")
        XCTAssertFalse(downKeys.contains("transition"), "The list must glide, not cross-fade")
        XCTAssertTrue((initial.calendarHost.layer.animationKeys() ?? []).isEmpty, "Days must change at once with no cross-fade on calendarHost")
        runLoop(seconds: 0.6)

        try monthControls().next.sendActions(for: .touchUpInside)
        XCTAssertTrue(initial.recapHost.isHidden, "Recap must leave at once when the month has none")
        let upKeys = initial.listHost.layer.animationKeys() ?? []
        XCTAssertFalse(upKeys.isEmpty, "The list must glide back up")
        XCTAssertFalse(upKeys.contains("transition"), "The list must glide back up, not cross-fade")
    }

    @MainActor
    func testImportOfferDismissGlidesHomeSplitsHead() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let defaults = UserDefaults.standard
        let oldFlag = defaults.object(forKey: "track.neon.hideImportOffer")
        defaults.set(false, forKey: "track.neon.hideImportOffer")
        defer {
            if let oldFlag { defaults.set(oldFlag, forKey: "track.neon.hideImportOffer") }
            else { defaults.removeObject(forKey: "track.neon.hideImportOffer") }
        }
        var st = Training.initial
        st.splits = [Split(id: "sp_home", name: "Push", exercises: [Exercise(name: "Bench press", sets: [TrainingSet()])])]
        TrackStore.shared.commit { _ in st }

        let page = TodayViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        runLoop(seconds: 0.2)
        let hideBtn = try XCTUnwrap(subviews(UIControl.self, in: page.view).first { $0.accessibilityLabel == "Hide this" })
        hideBtn.sendActions(for: .touchUpInside)
        let splitsTitle = try XCTUnwrap(subviews(UILabel.self, in: page.view).first { $0.text == "Your splits" })
        XCTAssertFalse((splitsTitle.layer.animationKeys() ?? []).isEmpty, "Your splits title must glide up when import offer closes")
    }

    @MainActor
    func testHomeArrangeGlidesButtons() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        var st = Training.initial
        st.splits = [
            Split(id: "sp_arr1", name: "Push", exercises: [Exercise(name: "Bench press", sets: [TrainingSet()])]),
            Split(id: "sp_arr2", name: "Pull", exercises: [Exercise(name: "Overhead press", sets: [TrainingSet()])]),
        ]
        TrackStore.shared.commit { _ in st }

        let page = TodayViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        runLoop(seconds: 0.2)

        let arrangeBtn = try XCTUnwrap(subviews(ControlButton.self, in: page.view).first { $0.accessibilityLabel == "Arrange splits" })
        arrangeBtn.sendActions(for: .touchUpInside)
        XCTAssertFalse((arrangeBtn.layer.animationKeys() ?? []).isEmpty, "Arrange button must glide sideways into place")
        runLoop(seconds: 0.6)

        let doneBtn = try XCTUnwrap(subviews(ControlButton.self, in: page.view).first { $0.accessibilityLabel == "Done arranging splits" })
        doneBtn.sendActions(for: .touchUpInside)
        XCTAssertFalse((doneBtn.layer.animationKeys() ?? []).isEmpty, "Arrange button must glide back when done")
        let plusBtn = try XCTUnwrap(subviews(ControlButton.self, in: page.view).first { $0.accessibilityLabel == "New split" })
        XCTAssertFalse((plusBtn.layer.animationKeys() ?? []).isEmpty, "New split button must fade back in after arranging")
    }

    @MainActor
    func testEditSessionAddSetGlidesHeight() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let ex = Exercise(id: "ex_edit_glide", name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)])
        let now = nowMs()
        let session = Session(id: "s_edit_glide", splitId: "sp_e", name: "Push", exercises: [ex], startedAt: now - 1_800_000, finishedAt: now)
        var st = Training.initial
        st.sessions = [session]
        TrackStore.shared.commit { _ in st }

        let page = EditSessionSheetController(session: session)
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        runLoop(seconds: 0.2)
        func card() throws -> UIView {
            try XCTUnwrap(subviews(GradientSurfaceView.self, in: page.view).first { $0.accessibilityIdentifier == "editEx.\(ex.id)" })
        }
        let oldH = try card().bounds.height
        let addSetBtn = try XCTUnwrap(subviews(UIButton.self, in: page.view).first { $0.title(for: .normal) == " Add set" })
        addSetBtn.sendActions(for: .touchUpInside)

        let nowCard = try card()
        XCTAssertGreaterThan(nowCard.bounds.height, oldH + 1, "Adding a set must grow the card")
        XCTAssertFalse((nowCard.layer.animationKeys() ?? []).isEmpty, "The card must glide when adding a set")
        let addExBtn = try XCTUnwrap(subviews(PillButton.self, in: page.view).first { $0.title == "Add exercise" })
        XCTAssertFalse((addExBtn.layer.animationKeys() ?? []).isEmpty, "Add exercise must glide down with the card")
    }

    @MainActor
    func testImportResultGlidesHeight() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let csv = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,RPE\n2024-03-01 18:00:00,Push,45m,Bench Press (Barbell),1,100,8,9"
        let found = try CsvImport.importCsv(text: csv, existing: .initial, unit: .kg, library: [])

        let root = UIViewController()
        let win = realWindow(root, width: 393)
        defer { win.isHidden = true }
        let sheet = CsvImportSheetController()
        root.present(sheet, animated: false)
        runLoop { sheet.view.window != nil && !sheet.isBeingPresented }
        runLoop(seconds: 0.2)
        let fileHeight = sheet.surface.bounds.height
        let parts = sheet.surface.subviews.count

        sheet.showPreview(fileName: "strong.csv", rawText: csv, found: found)
        XCTAssertGreaterThan(abs(sheet.surface.bounds.height - fileHeight), 1, "File and preview steps differ in height")
        XCTAssertFalse((sheet.surface.layer.animationKeys() ?? []).isEmpty, "Preview must glide to its new height")
        runLoop { sheet.surface.subviews.count == parts && sheet.scrollView.alpha == 1 }
        let previewHeight = sheet.surface.bounds.height

        let importBtn = try XCTUnwrap(sheet.previewImportBtn)
        importBtn.sendActions(for: .touchUpInside)
        XCTAssertGreaterThan(abs(sheet.surface.bounds.height - previewHeight), 1, "Preview and result steps differ in height")
        XCTAssertFalse((sheet.surface.layer.animationKeys() ?? []).isEmpty, "Import result must glide from preview to done")
        runLoop { sheet.surface.subviews.count == parts && sheet.scrollView.alpha == 1 }
        XCTAssertEqual(sheet.surface.subviews.count, parts, "All leaving snapshots must be gone")
        XCTAssertEqual(sheet.scrollView.alpha, 1)
    }

    /// The panel is lighter than the page, so a card in it must be lighter still, down to its lower edge.
    @MainActor
    func testExerciseCardsStandOutFromTheirPanel() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let root = UIViewController()
        let win = realWindow(root, width: 393)
        defer { win.isHidden = true }
        let sheet = PickerSheetController(onAdd: { _ in {} })
        root.present(sheet, animated: false)
        runLoop { sheet.view.window != nil && !sheet.isBeingPresented }

        let rows = subviews(UIControl.self, in: sheet.view).filter { $0.accessibilityLabel?.hasPrefix("Add ") == true }
        XCTAssertFalse(rows.isEmpty, "The list has exercises")
        func light(_ color: CGColor) -> CGFloat { (color.components ?? []).prefix(3).reduce(0, +) }
        let panel = try XCTUnwrap(sheet.surface.surfaceKind.colors.map(light).max())
        for row in rows {
            let card = try XCTUnwrap(row.superview as? GradientSurfaceView)
            XCTAssertGreaterThan(try XCTUnwrap(card.surfaceKind.colors.map(light).min()), panel, row.accessibilityLabel ?? "")
        }
    }

    @MainActor
    func testArrowToTheCurrentSetKeepsItsFade() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let exercises = ["Bench Press", "Overhead Press", "Barbell row", "Back squat", "Romanian deadlift", "Leg press", "Lat pulldown", "Dip", "Pull-up", "Cable fly", "Leg curl", "Leg extension", "Face pull", "Hip thrust"].enumerated().map { i, name in
            Exercise(id: "arrow_\(i)", name: name, sets: [TrainingSet(id: "arrow_\(i)_1", kg: 50, reps: 8, rir: 1, done: false)])
        }
        let (win, wvc) = mountWorkoutInRealWindow(Session(id: "s_arrow", splitId: "sp_arrow", name: "Push", exercises: exercises, startedAt: nowMs()))
        defer { win.isHidden = true }
        settle(win)
        let page = try XCTUnwrap(wvc.view)
        let scroll = try XCTUnwrap(subviews(UIScrollView.self, in: page).first)
        let arrow = try XCTUnwrap(subviews(ControlButton.self, in: page).first { $0.accessibilityLabel == "Go to the current set" }?.superview)
        let fade = try XCTUnwrap(subviews(BarFadeView.self, in: page).first { $0.frame == arrow.frame }, "The arrow has a fade of its own")
        XCTAssertTrue(arrow.isHidden && fade.isHidden, "Not needed while the current set is in sight")

        let top = scroll.contentOffset
        let end = CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height)
        scroll.setContentOffset(end, animated: false)
        XCTAssertFalse(arrow.isHidden || fade.isHidden, "Scrolled away from the current set")
        // Back and away again before it has faded out.
        scroll.setContentOffset(top, animated: false)
        scroll.setContentOffset(end, animated: false)
        runLoop(seconds: 1)
        XCTAssertFalse(arrow.isHidden || fade.isHidden, "The first fade-out must not hide it for good")

        func assertReachesTheEdge(_ when: String) throws {
            XCTAssertEqual(fade.frame, arrow.frame, when)
            let parts = fade.subviews.map { fade.convert($0.frame, to: page) }.sorted { $0.minY < $1.minY }
            XCTAssertEqual(parts.count, 2, when)
            XCTAssertEqual(parts[0].maxY, parts[1].minY, accuracy: 0.5, "\(when): no gap in the fade")
            XCTAssertGreaterThanOrEqual(parts[1].maxY, page.bounds.maxY, "\(when): nothing shows below the fade")
            XCTAssertTrue(parts.allSatisfy { $0.width == page.bounds.width }, when)
        }
        try assertReachesTheEdge("no timer")
        let low = arrow.frame.minY

        TrackStore.shared.commit { s in var n = s; n.restUntil = nowMs() + 90_000; return n }
        XCTAssertFalse((arrow.layer.animationKeys() ?? []).isEmpty, "The arrow glides up with the timer")
        XCTAssertFalse((fade.layer.animationKeys() ?? []).isEmpty, "Its fade goes with it")
        runLoop(seconds: 1)
        XCTAssertLessThanOrEqual(arrow.frame.maxY, wvc.restPill.frame.minY, "The arrow is above the timer")
        try assertReachesTheEdge("timer")
        let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
        let shot = UIGraphicsImageRenderer(bounds: win.bounds).pngData { _ in _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
        try? shot.write(to: shotDir.appendingPathComponent("unit-workout-arrow-timer.png"))

        TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
        runLoop(seconds: 1)
        XCTAssertEqual(arrow.frame.minY, low, accuracy: 0.5, "Back down when the timer goes")
    }

    // MARK: - Add and take out again, the hour clock, the calendar that flies
    @MainActor
    func testTappingAnAddedExerciseAgainTakesItOut() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let root = UIViewController()
        let win = realWindow(root, width: 393)
        defer { win.isHidden = true }
        var list: [String] = []
        let sheet = PickerSheetController(onAdd: { name in
            list.append(name)
            return { list.removeAll { $0 == name } }
        })
        root.present(sheet, animated: false)
        runLoop { sheet.view.window != nil && !sheet.isBeingPresented }

        let row = try XCTUnwrap(subviews(UIControl.self, in: sheet.view).first { $0.accessibilityLabel?.hasPrefix("Add ") == true })
        let name = String(try XCTUnwrap(row.accessibilityLabel).dropFirst(4))
        let btn = try XCTUnwrap(subviews(ControlButton.self, in: try XCTUnwrap(row.superview)).first)
        func words() -> [String] { subviews(UILabel.self, in: row.superview!).compactMap(\.text) }
        let before = words()

        row.sendActions(for: .touchUpInside)
        XCTAssertEqual(list, [name])
        XCTAssertEqual(row.accessibilityLabel, "Remove \(name)")
        runLoop(seconds: 1)
        XCTAssertTrue(words().contains("Added"))

        row.sendActions(for: .touchUpInside)
        XCTAssertEqual(list, [], "A second tap takes it out")
        XCTAssertEqual(row.accessibilityLabel, "Add \(name)")
        runLoop(seconds: 1)
        XCTAssertEqual(words(), before)
        XCTAssertEqual(btn.surfaceKind.colors, SurfaceKind.card.colors)

        // Three taps faster than the animation end as added.
        for _ in 0..<3 { row.sendActions(for: .touchUpInside) }
        runLoop(seconds: 1)
        XCTAssertEqual(list, [name])
        XCTAssertTrue(words().contains("Added"))
        XCTAssertEqual(btn.surfaceKind.colors, SurfaceKind.green.colors)
    }

    @MainActor
    func testUndoingAnAddTakesOutOnlyThatOne() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let old = Exercise(id: "old_bench", name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: false)])
        let (win, wvc) = mountWorkoutInRealWindow(Session(id: "s_undo", splitId: "sp_undo", name: "Push", exercises: [old], startedAt: nowMs()))
        defer { win.isHidden = true }
        func ids() -> [String] { TrackStore.shared.state.active?.exercises.map(\.id) ?? [] }

        let undoFirst = wvc.addExercise(named: "Bench press")
        let undoSecond = wvc.addExercise(named: "Dip")
        XCTAssertEqual(ids().count, 3)
        undoFirst()
        XCTAssertEqual(TrackStore.shared.state.active?.exercises.map(\.name), ["Bench press", "Dip"])
        XCTAssertEqual(ids().first, "old_bench", "The one that was there before stays")
        undoSecond()
        XCTAssertEqual(ids(), ["old_bench"])
        XCTAssertNil(wvc.openedId, "No card that is gone may stay the open one")
        undoSecond()
        XCTAssertEqual(ids(), ["old_bench"], "Undoing twice does nothing more")
    }

    @MainActor
    func testEditWorkoutAddThenUndoLeavesNoTrace() {
        let now = nowMs()
        let session = Session(id: "s_edit_undo", splitId: "sp", name: "Push", exercises: [
            Exercise(name: "Bench press", sets: [TrainingSet(kg: 80, reps: 8, rir: 1, done: true)]),
        ], startedAt: now - 3_600_000, finishedAt: now)
        let vc = EditSessionSheetController(session: session)
        vc.loadViewIfNeeded()
        XCTAssertFalse(vc.hasUnsavedChanges)
        let undo = vc.addExercise("Dip")
        XCTAssertTrue(vc.hasUnsavedChanges)
        undo()
        XCTAssertFalse(vc.hasUnsavedChanges, "Nothing left to ask about on Back")
    }

    @MainActor
    func testWorkoutClockPastAnHourStaysOnOneLine() throws {
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let sets = (0..<24).map { TrainingSet(kg: 50, reps: 8, rir: 1, done: $0 < 20) }
        var st = Training.initial
        st.active = Session(id: "s_hour", splitId: "sp_hour", name: "Push", exercises: [Exercise(name: "Bench press", sets: sets)], startedAt: nowMs() - 4_505_000)
        TrackStore.shared.commit { _ in st }
        let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
        for width: CGFloat in [393, 375, 320] {
            let win = realWindow(WorkoutViewController(), width: width)
            defer { win.isHidden = true }
            runLoop(seconds: 0.2)
            let clock = try XCTUnwrap(subviews(UILabel.self, in: win).first { $0.text?.contains("1:15:") == true }, "The clock shows its hour at \(width)")
            XCTAssertLessThan(clock.bounds.height, clock.font.lineHeight * 1.5, "One line at \(width)")
            let shot = UIGraphicsImageRenderer(bounds: win.bounds).pngData { _ in _ = win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
            try? shot.write(to: shotDir.appendingPathComponent("unit-workout-hour-\(Int(width)).png"))
            let count = try XCTUnwrap(subviews(RollNumberView.self, in: win).first { $0.accessibilityLabel == "20" }, "The count is there at \(width)")
            let clockFrame = clock.convert(clock.bounds, to: win)
            let clockScale = clockFrame.width / clock.intrinsicContentSize.width
            let countScale = count.convert(count.bounds, to: win).width / count.bounds.width
            XCTAssertEqual(clockScale, countScale, accuracy: 0.02, "Count and clock are one size at \(width)")
            XCTAssertGreaterThan(clockScale, width >= 393 ? 0.99 : width >= 375 ? 0.75 : 0.6, "Big enough to read at \(width)") // only a zoomed screen is 320
            let finish = try XCTUnwrap(subviews(PillButton.self, in: win).first { pill in subviews(UILabel.self, in: pill).contains { $0.text == "Finish" } })
            XCTAssertLessThan(clockFrame.maxX, finish.convert(finish.bounds, to: win).minX, "Clear of Finish at \(width)")
        }
    }

    @MainActor
    func testCalendarPictureHasItsDotsWhereTheFlightLands() throws {
        // February 2027 has 4 weeks, December 2026 has 5, August 2026 has 6.
        for (year, month, weeks) in [(2027, 2, 4), (2026, 12, 5), (2026, 8, 6)] {
            let days = [1, 14, 28].map { day -> Session in
                let ms = Int64(Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!.timeIntervalSince1970 * 1000)
                return Session(id: "d\(day)", splitId: "sp", name: "Push", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 50, reps: 5, rir: 1, done: true)])], startedAt: ms - 3_600_000, finishedAt: ms)
            }
            let start = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))!
            let data = CalendarShareData.build(sessions: days, month: start, unit: .kg)
            XCTAssertEqual(data.weekCount, weeks)
            for shape in [ShareShape.story, .square] {
                let image = try XCTUnwrap(CalendarShareRenderer.render(data, shape: shape).cgImage)
                let marks = CalendarShareRenderer.marks(data, in: CalendarShareRenderer.grid(data, shape: shape))
                XCTAssertEqual(marks.count, 7 + data.daysInMonth)
                let dots = marks.compactMap(\.dot)
                XCTAssertEqual(dots.count, 3)
                for dot in dots {
                    var px: [UInt8] = [0, 0, 0, 0]
                    px.withUnsafeMutableBytes { buf in
                        let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                        ctx?.draw(image, in: CGRect(x: -dot.midX.rounded(), y: -(CGFloat(image.height) - 1 - dot.midY.rounded()), width: CGFloat(image.width), height: CGFloat(image.height)))
                    }
                    XCTAssertGreaterThan(Int(px[1]), Int(px[0]) + 40, "\(weeks) weeks, \(shape.suffix): green at \(dot)")
                }
            }
        }
    }

    @MainActor
    func testCalendarFliesIntoItsPictureAndComesBack() throws {
        try XCTSkipIf(Motion.isReduced, "Nothing flies with Reduce Motion")
        let restoreStore = beginIsolatedStore()
        defer { restoreStore() }
        let now = nowMs()
        var st = Training.initial
        st.sessions = [Session(id: "s_cal", splitId: "sp", name: "Push", exercises: [Exercise(name: "Bench press", sets: [TrainingSet(kg: 50, reps: 5, rir: 1, done: true)])], startedAt: now - 3_600_000, finishedAt: now)]
        TrackStore.shared.commit { _ in st }
        let page = HistoryViewController()
        let win = realWindow(page, width: 393)
        defer { win.isHidden = true }
        settle(win)
        let card = try XCTUnwrap(subviews(CalendarCardView.self, in: page.view).first)
        XCTAssertEqual(card.dots.count, 1)

        func open() throws -> CalendarShareSheetController {
            let share = try XCTUnwrap(subviews(ControlButton.self, in: card).first { $0.accessibilityLabel == "Share calendar" })
            share.sendActions(for: .touchUpInside)
            runLoop { page.presentedViewController != nil }
            settle(win)
            return try XCTUnwrap(page.presentedViewController as? CalendarShareSheetController)
        }
        func close(_ sheet: UIViewController) {
            sheet.dismiss(animated: true)
            runLoop { page.presentedViewController == nil }
            settle(win)
        }

        let sheet = try open()
        let hero = try XCTUnwrap(sheet.hero)
        XCTAssertEqual(card.alpha, 0, "Only one calendar on screen")
        XCTAssertEqual(hero.alpha, 1)
        let space = try XCTUnwrap(sheet.view.superview)
        let flight = try XCTUnwrap(sheet.makeHeroFlight(in: space, opening: false))
        func assertSame(_ a: CGRect, _ b: CGRect, _ why: String) {
            XCTAssertEqual(a.minX, b.minX, accuracy: 0.5, why)
            XCTAssertEqual(a.minY, b.minY, accuracy: 0.5, why)
            XCTAssertEqual(a.width, b.width, accuracy: 0.5, why)
            XCTAssertEqual(a.height, b.height, accuracy: 0.5, why)
        }
        assertSame(flight.flyer.frame, hero.convert(hero.bounds, to: space), "It sets off from the picture")
        flight.goHome()
        assertSame(flight.flyer.frame, card.convert(card.bounds, to: space), "And lands on the page's card")
        flight.land()
        XCTAssertNil(flight.flyer.superview)
        close(sheet)
        XCTAssertEqual(card.alpha, 1, "Back on the page")

        // A clear picture has no dark card to turn into: it slides, and the page's calendar is there at once.
        let second = try open()
        second.bgSeg.selectedIndex = 1
        XCTAssertNil(second.makeHeroFlight(in: try XCTUnwrap(second.view.superview), opening: false))
        close(second)
        XCTAssertEqual(card.alpha, 1)
    }
}
