import XCTest

final class TourAndMotionTests: XCTestCase {
    private let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")

    override func setUpWithError() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? shot.pngRepresentation.write(to: shotDir.appendingPathComponent("\(name).png"))
    }

    private func tap(_ el: XCUIElement, wait: TimeInterval = 2.5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el.waitForExistence(timeout: wait), "Expected element to exist: \(el)", file: file, line: line)
        if el.exists {
            el.tap()
            usleep(700_000)
        }
    }

    /// Closes the top sheet when one sheet sits on another: the covered Close can't be tapped.
    private func closeTopSheet(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        guard let close = app.buttons.matching(identifier: "Close").allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            return XCTFail("No sheet to close", file: file, line: line)
        }
        close.tap()
        usleep(700_000)
    }

    private func launchDemo(extraArgs: [String] = []) -> XCUIApplication {
        let bundle = Bundle(for: TourAndMotionTests.self)
        let repoFixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/demo.json").path
        let demoPath = bundle.path(forResource: "demo", ofType: "json")
            ?? bundle.path(forResource: "demo", ofType: "json", inDirectory: "Fixtures")
            ?? (FileManager.default.fileExists(atPath: repoFixture) ? repoFixture : "")
        XCTAssertFalse(demoPath.isEmpty, "demo.json fixture must exist for UI tests")
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-demoData", demoPath] + extraArgs
        app.launch()
        sleep(1)
        return app
    }

    func testDemoTourScreenshots() throws {
        let app = launchDemo()

        // 01 Home
        snap("01-home")

        // 02 New split sheet
        tap(app.buttons["New split"])
        snap("02-new-split")
        tap(app.buttons["Close"].firstMatch)

        // 07 Split page (Push) + edit + swipe-back gesture test
        tap(app.buttons["Push"].firstMatch)
        snap("07-split")
        tap(app.buttons["Split options"])
        tap(app.buttons["Edit split"])
        snap("08-split-edit")
        tap(app.buttons["Done"])
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        sleep(1)

        // 09 Workout
        tap(app.buttons["Start workout"].firstMatch)
        snap("09-workout")

        // 17 Picker
        tap(app.buttons["Add exercise"].firstMatch)
        snap("17-picker")
        app.swipeUp()
        snap("17-picker-scrolled")
        tap(app.textFields["Search exercises"])
        snap("17-picker-keyboard")
        tap(app.buttons["Close"].firstMatch)

        // 19 Finish guard problem toast
        tap(app.buttons["Finish"].firstMatch)
        snap("19-problem-toast")

        // Back to Home
        tap(app.buttons["Keep for later"].firstMatch)

        // 23 History
        tap(app.buttons["History"])
        snap("23-history")
        tap(app.buttons["Filter by date"])
        snap("24-history-filter")
        tap(app.buttons["Hide date range"])

        // 32 Progress + XP + Achievements
        tap(app.buttons["Progress"])
        snap("32-progress")
        tap(app.buttons["Level"])
        snap("34-xp-sheet")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Badges"])
        XCTAssertTrue(app.staticTexts["23 of 24 completed"].exists)
        snap("35-achievements")
        tap(app.buttons["Twelve Weeks Strong"])
        XCTAssertTrue(app.staticTexts["Earned"].exists, "An earned badge opens with its day")
        snap("35b-badge-earned")
        closeTopSheet(app)
        app.swipeUp()
        snap("35-achievements-scrolled")
        tap(app.buttons["Century of Work"])
        XCTAssertTrue(app.staticTexts["Finish 100 workouts"].exists, "An open badge opens with its rule")
        snap("35c-badge-open")
        closeTopSheet(app)
        app.swipeUp()
        snap("35-achievements-end")
        tap(app.buttons["Close"].firstMatch)

        // 37 Rank + expanded + Share
        tap(app.buttons["Rank"])
        snap("37-rank")
        tap(app.buttons["Back view"])
        snap("37b-rank-back")
        tap(app.buttons["Front view"])
        tap(app.buttons["Chest"])
        snap("38-rank-open")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Share your rank"])
        snap("41-share")
        tap(app.buttons["Close"].firstMatch)

        // 42 Settings (Training / Data / About / Rest / Motion / Privacy)
        tap(app.buttons["Home"])
        tap(app.buttons["Settings"])
        snap("42-settings")
        tap(app.buttons["Rest timer"])
        snap("43-rest-timer")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Data"])
        snap("45-settings-data")
        tap(app.buttons["About"])
        snap("50-settings-about")
        tap(app.buttons["Motion"])
        snap("52-motion")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Privacy"])
        snap("51-privacy")
    }

    func testEditWorkoutErrorShot() throws {
        continueAfterFailure = false
        let app = launchDemo()

        tap(app.buttons["History"])
        let firstSession = app.staticTexts["Legs"].firstMatch
        if !firstSession.waitForExistence(timeout: 2.0) || !firstSession.isHittable {
            app.swipeUp()
            usleep(500_000)
        }
        tap(firstSession)
        tap(app.buttons["Workout options"])
        tap(app.buttons["Edit workout"])

        let repsField = app.textFields["Reps, set 1"]
        tap(repsField)
        repsField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        tap(app.buttons["Done"].firstMatch)

        // Open another exercise: Save must come back to the empty box, ready to type
        let other = app.staticTexts.matching(identifier: "Romanian deadlift").allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(other, "Second exercise must be visible").tap()
        usleep(700_000)
        tap(app.buttons["Save"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2.0), "Save must put the cursor in the empty box")
        usleep(900_000)
        XCTAssertTrue(repsField.isHittable, "The empty box must be on screen")
        XCTAssertLessThan(repsField.frame.maxY, app.keyboards.firstMatch.frame.minY, "The empty box must sit above the keyboard")
        snap("edit-workout-error")
        app.typeText("6")
        XCTAssertEqual(repsField.value as? String, "6", "Typing must go into the empty box")
    }

    func testImportRankRevealShot() throws {
        continueAfterFailure = false
        let app = launchDemo(extraArgs: ["-shotImportDone"])

        XCTAssertTrue(app.staticTexts["Unlock your ranks"].waitForExistence(timeout: 3.0), "Imported sheet without bodyweight must show Unlock your ranks")
        snap("import-done-no-bw")

        let bwField = app.textFields["Bodyweight in kg"]
        tap(bwField)
        bwField.typeText("7")
        usleep(400_000)
        let saveBtn = app.buttons["Save"]
        XCTAssertFalse(app.staticTexts["Enter 20 to 400 kg."].exists, "Typing '7' must not flash low-weight error")
        XCTAssertTrue(bwField.isHittable, "Bodyweight field must remain visible after typing '7'")
        XCTAssertTrue(saveBtn.waitForExistence(timeout: 2.0) && saveBtn.isHittable, "Save button must remain visible after typing '7'")
        XCTAssertLessThanOrEqual(saveBtn.frame.maxY, app.keyboards.firstMatch.frame.minY, "Save button must sit completely above the keyboard")
        snap("import-done-after-7")

        bwField.typeText("6")
        usleep(400_000)
        XCTAssertTrue(bwField.isHittable, "Bodyweight field must remain visible with keyboard open")
        XCTAssertTrue(saveBtn.waitForExistence(timeout: 2.0) && saveBtn.isHittable, "Save button must remain visible with keyboard open")
        XCTAssertLessThanOrEqual(saveBtn.frame.maxY, app.keyboards.firstMatch.frame.minY, "Save button must sit completely above the keyboard")
        snap("import-done-typing-bw")

        tap(saveBtn)

        XCTAssertTrue(app.staticTexts["Your rank"].waitForExistence(timeout: 3.0), "Imported sheet must reveal Your rank after saving bodyweight")
        XCTAssertTrue(app.buttons["See your Rank"].waitForExistence(timeout: 2.0), "See your Rank button must appear after saving bodyweight")
        XCTAssertEqual(app.keyboards.count, 0, "Keyboard must be dismissed after saving bodyweight")
        snap("import-done-with-rank")
    }

    func testKeyboardSheetsShots() throws {
        continueAfterFailure = false
        let app = launchDemo()

        // 1. Settings > Bodyweight with keyboard open
        tap(app.buttons["Settings"])
        tap(app.buttons["Bodyweight"])
        let bwField = app.textFields["Bodyweight in kg"]
        tap(bwField)
        usleep(400_000)
        XCTAssertTrue(bwField.isHittable, "Settings Bodyweight field must be visible above keyboard")
        XCTAssertTrue(app.buttons["Save"].isHittable, "Settings Bodyweight Save must be visible above keyboard")
        snap("kb-settings-bodyweight")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Back"].firstMatch)

        // 2. Rename workout with keyboard open
        tap(app.buttons["Start workout"].firstMatch)
        tap(app.staticTexts["Push"].firstMatch)
        tap(app.buttons["Rename workout"])
        let renField = app.textFields["Workout name"]
        tap(renField)
        usleep(400_000)
        XCTAssertTrue(renField.isHittable, "Rename workout field must be visible above keyboard")
        XCTAssertTrue(app.buttons["Save"].isHittable, "Rename workout Save must be visible above keyboard")
        snap("kb-rename-workout")
        tap(app.buttons["Close"].firstMatch)

        // 3. Setup note with keyboard open
        tap(app.buttons["Bench Press options"])
        tap(app.buttons["Setup note"])
        let noteField = app.textFields["Seat 4 · Wrist cuff · 1s pause"]
        XCTAssertTrue(noteField.waitForExistence(timeout: 2.0))
        if app.keyboards.count == 0 { tap(noteField) }
        usleep(400_000)
        XCTAssertTrue(noteField.isHittable, "Setup note field must be visible above keyboard")
        XCTAssertTrue(app.buttons["Save"].isHittable, "Setup note Save must be visible above keyboard")
        snap("kb-setup-note")
    }

    func testGymUxBatchShots() throws {
        continueAfterFailure = false
        let app = launchDemo()

        // 1. A plain rep record (demo suggests 75 kg × 10 > prior 75 × 9) shows no callout
        tap(app.buttons["Start workout"].firstMatch)
        XCTAssertTrue(app.buttons["Mark set 1 done"].firstMatch.waitForExistence(timeout: 3.0))
        XCTAssertFalse(app.staticTexts["midSetCallout"].exists, "Only a new rank may show a callout")
        snap("batch-midset-callout")

        // 2. Finish early confirmation sheet after ticking 1 set
        tap(app.buttons["Mark set 1 done"].firstMatch)
        tap(app.buttons["Finish"].firstMatch)
        XCTAssertTrue(app.staticTexts["Finish with 1 of 15 sets?"].waitForExistence(timeout: 2.0), "Finish early prompt must show logged/planned set count")
        XCTAssertTrue(app.buttons["Keep going"].exists, "Finish early prompt must include Keep going button")
        snap("batch-finish-early")
        tap(app.buttons["Keep going"])
        tap(app.buttons["Keep for later"].firstMatch)

        // 3. Edit Workout floating Next / Done keyboard bar
        tap(app.buttons["History"])
        let firstSession = app.staticTexts["Legs"].firstMatch
        if !firstSession.waitForExistence(timeout: 2.0) || !firstSession.isHittable {
            app.swipeUp()
            usleep(500_000)
        }
        tap(firstSession)
        tap(app.buttons["Workout options"])
        tap(app.buttons["Edit workout"])
        tap(app.textFields["Reps, set 1"])
        usleep(400_000)
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 2.0), "Next button must appear above keypad in Edit Workout")
        XCTAssertTrue(app.buttons["Done"].exists, "Done button must appear above keypad in Edit Workout")
        snap("batch-edit-kb-bar")
    }

    func testAddExercise20Shot() throws {
        continueAfterFailure = false
        let app = launchDemo(extraArgs: ["-shotAddExercise20"])
        let addedTitle = app.staticTexts["Cable fly"]
        XCTAssertTrue(addedTitle.waitForExistence(timeout: 3.0), "Added 21st exercise must exist")
        XCTAssertTrue(addedTitle.isHittable, "Added 21st exercise must be scrolled into view")
        let setDoneBtn = app.buttons["Mark set 1 done"].firstMatch
        XCTAssertTrue(setDoneBtn.waitForExistence(timeout: 2.0) && setDoneBtn.isHittable, "Added 21st exercise must be open with set 1 visible")
        snap("batch-add-exercise-20")
    }

    func testSlopGuideShots() throws {
        continueAfterFailure = false

        // 1. Share picture with 3 new bests ("8 exercises · 24 sets · 3 new bests")
        let appShare = launchDemo(extraArgs: ["-shotShare3Bests"])
        XCTAssertTrue(appShare.buttons["Share"].waitForExistence(timeout: 3.0))
        usleep(400_000)
        snap("slop-share-3-bests")
        appShare.terminate()

        // 2. Scrolled status bar + title-bar fade on Settings, Privacy, Exercise (Lift)
        let app = launchDemo()
        let dragSmall = { (a: XCUIApplication) in
            let start = a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            let end = a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: end)
            usleep(350_000)
        }

        // Settings scrolled up (header hidden) & slightly scrolled (title bar fade)
        tap(app.buttons["Settings"])
        app.swipeUp()
        usleep(400_000)
        snap("slop-scroll-settings")
        app.swipeDown()
        usleep(300_000)
        dragSmall(app)
        snap("slop-fade-settings")

        // Privacy slightly scrolled (title bar fade)
        tap(app.buttons["About"])
        tap(app.buttons["Privacy"])
        dragSmall(app)
        snap("slop-fade-privacy")
        tap(app.buttons["Back"].firstMatch)
        tap(app.buttons["Back"].firstMatch)

        // Exercise (LiftViewController) scrolled up & slightly scrolled
        tap(app.buttons["Progress"])
        let liftRow = app.buttons["Back squat"].firstMatch
        if !liftRow.waitForExistence(timeout: 2.0) || !liftRow.isHittable {
            app.swipeUp()
            usleep(400_000)
        }
        tap(liftRow)
        app.swipeUp()
        usleep(400_000)
        snap("slop-scroll-lift")
        app.swipeDown()
        usleep(300_000)
        dragSmall(app)
        snap("slop-fade-lift")
        app.terminate()

        // 3. Workout scrolled up & slightly scrolled (20+ exercises so scroll range is deep)
        let appW = launchDemo(extraArgs: ["-shotAddExercise20"])
        XCTAssertTrue(appW.staticTexts["Cable fly"].waitForExistence(timeout: 3.0))
        appW.swipeUp()
        usleep(400_000)
        snap("slop-scroll-workout")
        appW.swipeDown()
        usleep(300_000)
        dragSmall(appW)
        snap("slop-fade-workout")
        appW.terminate()

        // 4. Workout complete scrolled up (status bar cover)
        let appC = launchDemo(extraArgs: ["-shotCompleteScroll"])
        usleep(500_000)
        appC.swipeUp()
        usleep(400_000)
        snap("slop-scroll-complete")
    }

    func testCompleteShareDarkAndPhotoShots() throws {
        continueAfterFailure = false
        let appDark = launchDemo(extraArgs: ["-shotCompleteShare"])
        XCTAssertTrue(appDark.buttons["Photos"].waitForExistence(timeout: 3.0), "Photo row must be visible on Dark when opened from Complete")
        XCTAssertFalse(appDark.staticTexts["Ink"].exists, "Ink row must stay hidden on Dark")
        snap("complete-share-dark")
        appDark.terminate()

        let appPhoto = launchDemo(extraArgs: ["-shotCompleteSharePhoto"])
        XCTAssertTrue(appPhoto.buttons["Remove photo"].waitForExistence(timeout: 3.0), "Remove photo button must appear once a photo is picked")
        XCTAssertFalse(appPhoto.staticTexts["Ink"].exists, "Ink row must stay hidden when a photo is picked")
        snap("complete-share-photo")
    }

    func testNewBadgesOnWorkoutComplete() throws {
        continueAfterFailure = false
        let one = launchDemo(extraArgs: ["-shotNewBadges", "efa63def"])
        let row = one.buttons["New badge, Quality Volume"]
        XCTAssertTrue(row.waitForExistence(timeout: 3.0))
        sleep(1)
        snap("badge-new-1")
        tap(row)
        XCTAssertTrue(one.staticTexts["Complete 50 sets"].exists, "The new badge opens")
        one.terminate()

        let two = launchDemo(extraArgs: ["-shotNewBadges", "5d170c83"])
        XCTAssertTrue(two.buttons["Building a Habit"].waitForExistence(timeout: 3.0))
        sleep(1)
        snap("badge-new-2")
        tap(two.buttons["Continue"])
        tap(two.buttons["Progress"])
        tap(two.buttons["Badges"])
        XCTAssertTrue(two.staticTexts["8 of 24 completed"].exists)
        snap("badges-some")
        two.swipeUp()
        two.swipeUp()
        snap("badges-some-end")
        two.terminate()

        let three = launchDemo(extraArgs: ["-shotNewBadges", "1849fff5"])
        XCTAssertTrue(three.buttons["High-Frequency Week"].waitForExistence(timeout: 3.0))
        sleep(1)
        snap("badge-new-3")
        three.terminate()

        let many = launchDemo(extraArgs: ["-shotNewBadges", "all"])
        let showAll = many.buttons.matching(NSPredicate(format: "label ENDSWITH 'new badges'")).firstMatch
        XCTAssertTrue(showAll.waitForExistence(timeout: 3.0))
        sleep(1)
        snap("badge-new-many")
        tap(showAll)
        XCTAssertTrue(many.staticTexts["Badges"].exists, "Show all opens the Badges page")
    }

    func testEmptyStatesTour() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-emptyData"]
        app.launch()
        sleep(1)
        XCTAssertTrue(app.staticTexts["Ready-made splits"].exists, "A new user's Home offers the ready-made splits")
        snap("62-empty-home")
        tap(app.buttons["History"])
        snap("63-empty-history")
        tap(app.buttons["Progress"])
        XCTAssertTrue(app.staticTexts["Your progress starts here"].exists, "A new user's Progress shows the first chart")
        XCTAssertTrue(app.staticTexts["First badges"].exists, "A new user's Progress shows the first badges")
        XCTAssertTrue(app.buttons["Next badge, First Step"].exists, "The first badge to earn is marked Next")
        snap("64-empty-progress")
        app.swipeUp()
        snap("64b-empty-progress-end")
        tap(app.buttons["Badges"])
        snap("64c-empty-badges")
        closeTopSheet(app)
        tap(app.buttons["Rank"])
        XCTAssertTrue(app.staticTexts["Every muscle gets a rank"].exists, "A new user's Rank shows the body")
        snap("65-empty-rank")
        app.swipeUp()
        snap("65b-empty-rank-end")
        tap(app.buttons["Home"])
        app.swipeUp()
        snap("62b-empty-home-end")
        tap(app.buttons["Push"])
        XCTAssertTrue(app.buttons["Split options"].waitForExistence(timeout: 2.0), "Picking a ready-made split opens it")
        snap("66-first-split")
    }

    /// The tutorial with a new user's own taps, from the first ring to Let’s go.
    func testTutorialTour() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-emptyData"]
        app.launch()
        tap(app.buttons["Settings"])
        tap(app.buttons["About"])
        tap(app.buttons["Tutorial"])

        /// Acts on a guided control until the app answers: taps are ignored while the ring is still moving.
        func guide(_ el: XCUIElement, _ step: String, swipe: Bool = false, until done: () -> Bool) {
            XCTAssertTrue(el.waitForExistence(timeout: 5.0), "Tutorial must offer: \(step)")
            for _ in 0..<4 where !done() {
                usleep(1_200_000)
                guard el.exists else { break }
                let middle = el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                if swipe {
                    middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -160, dy: 0)))
                } else {
                    middle.tap()
                }
                for _ in 0..<8 where !done() { usleep(250_000) }
            }
            XCTAssertTrue(done(), "Tutorial must move on after: \(step)")
        }

        let newSplit = app.buttons["New split"].firstMatch
        XCTAssertTrue(newSplit.waitForExistence(timeout: 5.0), "The tutorial must open")
        sleep(1)
        snap("tut-1-start")
        let template = app.buttons["Push A"]
        guide(newSplit, "New split") { template.exists }
        sleep(1)
        snap("tut-2-template")
        guide(template, "Push A") { app.buttons["Split options"].exists }
        let firstTick = app.buttons["Mark set 1 done"]
        guide(app.buttons["Start workout"].firstMatch, "Start workout") { firstTick.exists }
        sleep(1)
        snap("tut-3-tick")
        guide(firstTick, "Tick set 1") { app.buttons["Set 1 done"].exists }
        let addSet = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add set'")).firstMatch
        guide(addSet, "Add set") { app.buttons["Mark set 4 done"].exists }
        let delete = app.buttons["Delete set 2"]
        guide(app.buttons["Mark set 2 done"], "Swipe set 2", swipe: true) { delete.exists }
        sleep(1)
        snap("tut-4-delete")
        guide(delete, "Delete set 2") { !app.buttons["Mark set 4 done"].exists && !delete.exists }
        let note = app.buttons["Setup note"]
        guide(app.buttons["Bench press options"], "Options") { note.exists }
        let save = app.buttons["Save"]
        guide(note, "Setup note") { save.exists && app.keyboards.firstMatch.exists }
        app.typeText("Seat 4")
        sleep(1)
        snap("tut-5-note")
        guide(save, "Save the note") { !save.exists }
        guide(app.buttons["Mark set 2 done"], "Tick set 2") { app.buttons["Set 2 done"].exists }
        // The last tick closes the finished card, so its rows are gone
        guide(app.buttons["Mark set 3 done"], "Tick set 3") { !app.buttons["Mark set 3 done"].exists }
        sleep(2)
        snap("tut-6-finish")
        let next = app.buttons["Continue"]
        guide(app.buttons["Finish"].firstMatch, "Finish") { next.exists }
        sleep(2)
        snap("tut-7-complete")
        guide(next, "Continue") { !next.exists }
        sleep(2)
        snap("tut-8-home")
        guide(app.buttons["History"], "History") { app.staticTexts["Recent"].exists }
        sleep(2)
        snap("tut-9-history")
        guide(app.buttons["Progress"], "Progress") { app.staticTexts["Exercises"].exists }
        sleep(2)
        snap("tut-10-progress")
        let letsGo = app.buttons["Let’s go"]
        guide(app.buttons["Rank"], "Rank") { letsGo.exists }
        sleep(2)
        snap("tut-11-rank")
        guide(letsGo, "Let’s go") { !letsGo.exists }

        // The practice data must be gone: this user still has no splits
        tap(app.buttons["Back"].firstMatch)
        XCTAssertTrue(app.staticTexts["Ready-made splits"].waitForExistence(timeout: 3.0), "The tutorial must not leave its practice data behind")
    }
}
