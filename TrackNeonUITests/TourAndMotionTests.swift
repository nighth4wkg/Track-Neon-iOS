import XCTest

final class TourAndMotionTests: XCTestCase {
    private let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
    /// For what must appear. A slow Mac needs more than 2 s to show a typed word; waiting ends as soon as it is there.
    private let patience: TimeInterval = 10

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

    private func tap(_ el: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el.waitForExistence(timeout: patience), "Expected element to exist: \(el)", file: file, line: line)
        if el.exists {
            el.tap()
            usleep(700_000)
        }
    }

    /// Taps the button on the top sheet when what it covers has one of the same name.
    private func tapOnTop(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let button = app.buttons.matching(identifier: name).allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            return XCTFail("No \(name) to tap", file: file, line: line)
        }
        button.tap()
        usleep(700_000)
    }

    private func closeTopSheet(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tapOnTop(app, "Close", file: file, line: line)
    }

    /// Swipes a row left, takes its picture, swipes it back, and says where its bin was.
    private func swipedBin(_ app: XCUIApplication, row: String, bin: String, shot: String, file: StaticString = #filePath, line: UInt = #line) -> CGFloat {
        let text = app.descendants(matching: .any)[row].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: patience), "No row \(row)", file: file, line: line)
        let y = text.frame.midY / app.frame.height
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: y))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: y))
        right.press(forDuration: 0.05, thenDragTo: left)
        let button = app.buttons[bin].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: patience), "A swipe must show the bin", file: file, line: line)
        usleep(700_000)
        snap(shot)
        let x = button.frame.midX
        left.press(forDuration: 0.05, thenDragTo: right)
        usleep(700_000)
        return x
    }

    private func dragSmall(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: end)
        usleep(350_000)
    }

    private func launchDemo(_ file: String = "demo", extraArgs: [String] = []) -> XCUIApplication {
        let bundle = Bundle(for: TourAndMotionTests.self)
        let repoFixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(file).json").path
        let demoPath = bundle.path(forResource: file, ofType: "json")
            ?? bundle.path(forResource: file, ofType: "json", inDirectory: "Fixtures")
            ?? (FileManager.default.fileExists(atPath: repoFixture) ? repoFixture : "")
        XCTAssertFalse(demoPath.isEmpty, "\(file).json fixture must exist for UI tests")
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
        tap(app.buttons["Muscle: All"])
        snap("17-picker-muscles")
        tapOnTop(app, "Chest")
        XCTAssertTrue(app.buttons["Muscle: Chest"].waitForExistence(timeout: patience), "The button says which muscle is picked")
        XCTAssertFalse(app.staticTexts["All exercises"].exists, "A picked muscle needs no second title")
        snap("17-picker-chest")
        tap(app.buttons["Muscle: Chest"])
        tapOnTop(app, "All muscles")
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
        app.swipeUp()
        snap("37c-rank-end")
        XCTAssertTrue(app.buttons["Core"].isHittable, "The last muscle must scroll clear of the tab bar")
        app.swipeDown()
        tap(app.buttons["Chest"])
        snap("38-rank-open")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Share your rank"])
        snap("41-share")
        tap(app.buttons["Square"])
        snap("41b-share-square")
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
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: patience), "Next button must appear above keypad in Edit Workout")
        XCTAssertTrue(app.buttons["Done"].exists, "Done button must appear above keypad in Edit Workout")
        snap("batch-edit-kb-bar")

        repsField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        tap(app.buttons["Done"].firstMatch)

        // Open another exercise: Save must come back to the empty box, ready to type
        let other = app.staticTexts.matching(identifier: "Romanian deadlift").allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(other, "Second exercise must be visible").tap()
        usleep(700_000)
        tap(app.buttons["Save"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: patience), "Save must put the cursor in the empty box")
        usleep(900_000)
        XCTAssertTrue(repsField.isHittable, "The empty box must be on screen")
        XCTAssertLessThan(repsField.frame.maxY, app.keyboards.firstMatch.frame.minY, "The empty box must sit above the keyboard")
        snap("edit-workout-error")
        app.typeText("6")
        // A Mac that stood still showed the "6" twelve seconds later (run 52081605830).
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "6"), object: repsField)
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 3 * patience), .completed, "Typing must go into the empty box")
    }

    func testImportRankRevealShot() throws {
        continueAfterFailure = false
        let app = launchDemo(extraArgs: ["-shotImportDone"])

        XCTAssertTrue(app.staticTexts["Unlock your ranks"].waitForExistence(timeout: patience), "Imported sheet without bodyweight must show Unlock your ranks")
        snap("import-done-no-bw")

        let bwField = app.textFields["Bodyweight in kg"]
        tap(bwField)
        bwField.typeText("7")
        usleep(400_000)
        let saveBtn = app.buttons["Save"]
        XCTAssertFalse(app.staticTexts["Not valid. 20 to 400 kg"].exists, "Typing '7' must not flash low-weight error")
        XCTAssertTrue(bwField.isHittable, "Bodyweight field must remain visible after typing '7'")
        XCTAssertTrue(saveBtn.waitForExistence(timeout: patience) && saveBtn.isHittable, "Save button must remain visible after typing '7'")
        XCTAssertLessThanOrEqual(saveBtn.frame.maxY, app.keyboards.firstMatch.frame.minY, "Save button must sit completely above the keyboard")
        snap("import-done-after-7")

        bwField.typeText("6")
        usleep(400_000)
        XCTAssertTrue(bwField.isHittable, "Bodyweight field must remain visible with keyboard open")
        XCTAssertTrue(saveBtn.waitForExistence(timeout: patience) && saveBtn.isHittable, "Save button must remain visible with keyboard open")
        XCTAssertLessThanOrEqual(saveBtn.frame.maxY, app.keyboards.firstMatch.frame.minY, "Save button must sit completely above the keyboard")
        snap("import-done-typing-bw")

        tap(saveBtn)

        XCTAssertTrue(app.staticTexts["Your rank"].waitForExistence(timeout: patience), "Imported sheet must reveal Your rank after saving bodyweight")
        XCTAssertTrue(app.buttons["See your Rank"].waitForExistence(timeout: patience), "See your Rank button must appear after saving bodyweight")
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
        XCTAssertTrue(noteField.waitForExistence(timeout: patience))
        if app.keyboards.count == 0 { tap(noteField) }
        usleep(400_000)
        XCTAssertTrue(noteField.isHittable, "Setup note field must be visible above keyboard")
        XCTAssertTrue(app.buttons["Save"].isHittable, "Setup note Save must be visible above keyboard")
        snap("kb-setup-note")
    }

    /// Types a wrong value: the line over the box says so in red, and neither the box nor the button moves.
    private func checkWrongValue(_ app: XCUIApplication, in field: XCUIElement, type text: String, says problem: String, button: String, shot: String, file: StaticString = #filePath, line: UInt = #line) {
        let save = app.buttons[button].firstMatch
        let before = [field.frame, save.frame]
        field.typeText(text)
        XCTAssertTrue(app.staticTexts["Not valid. \(problem)"].waitForExistence(timeout: patience), "The line must say: \(problem)", file: file, line: line)
        usleep(400_000)
        XCTAssertEqual([field.frame, save.frame], before, "Nothing may move", file: file, line: line)
        XCTAssertGreaterThan(save.frame.minY - field.frame.maxY, 7, "The button keeps clear of the box", file: file, line: line)
        XCTAssertFalse(save.isEnabled, "A wrong value can't be saved", file: file, line: line)
        snap(shot)
    }

    private func clear(_ field: XCUIElement) {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count))
    }

    func testWrongValueShots() throws {
        // Six forms in one go: a fault in one must not hide the others.
        continueAfterFailure = true
        let app = launchDemo()

        // 1. Add split: a name in use; the Paste tab starts clean
        tap(app.buttons["New split"])
        tap(app.textFields["Name, like Push A"])
        checkWrongValue(app, in: app.textFields["Name, like Push A"], type: "Push", says: "Name already in use", button: "Create split", shot: "wrong-add-split")
        tap(app.buttons["Paste"])
        XCTAssertFalse(app.staticTexts["Not valid. Name already in use"].exists, "Paste has its own line")
        tap(app.buttons["Close"].firstMatch)

        // 2. Split name
        tap(app.buttons["Push"].firstMatch)
        tap(app.buttons["Split options"])
        tap(app.buttons["Edit split"])
        let splitName = app.textFields["Split name"]
        tap(splitName)
        clear(splitName)
        let place = splitName.frame
        splitName.typeText("Pull")
        XCTAssertTrue(app.staticTexts["Not valid. Name already in use"].waitForExistence(timeout: patience))
        XCTAssertEqual(splitName.frame, place, "Nothing may move")
        snap("wrong-split-name")
        clear(splitName)
        splitName.typeText("Push")
        XCTAssertFalse(app.staticTexts["Not valid. Name already in use"].exists, "Its own name is fine")
        tap(app.buttons["Done"].firstMatch)

        // 3. The Last time card opens that workout
        if app.buttons["Done"].firstMatch.exists { tap(app.buttons["Done"].firstMatch) }
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Last time'")).firstMatch)
        XCTAssertTrue(app.buttons["Workout options"].waitForExistence(timeout: patience), "The card opens the saved workout")
        snap("split-last-time")
        tap(app.buttons["Back to split"])

        // 4. Rename workout
        tap(app.buttons["Start workout"].firstMatch)
        tap(app.staticTexts["Push"].firstMatch)
        tap(app.buttons["Rename workout"])
        let name = app.textFields["Workout name"]
        tap(name)
        clear(name)
        checkWrongValue(app, in: name, type: "Pull", says: "Name already in use", button: "Save", shot: "wrong-rename")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Keep for later"].firstMatch)

        // 5. Bodyweight and a rest time of your own
        tap(app.buttons["Settings"])
        tap(app.buttons["Bodyweight"])
        let weight = app.textFields["Bodyweight in kg"]
        tap(weight)
        clear(weight)
        checkWrongValue(app, in: weight, type: "700", says: "20 to 400 kg", button: "Save", shot: "wrong-bodyweight")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Rest timer"])
        tap(app.buttons["Custom"])
        let minutes = app.textFields["Minutes"]
        tap(minutes)
        clear(minutes)
        checkWrongValue(app, in: minutes, type: "20", says: "0:15 to 10:00 min", button: "Save", shot: "wrong-rest")
    }

    /// Phones set to the Buddhist calendar (Thailand) read 2569 for 2026; the recap keeps the year the app shows everywhere.
    func testRecapYearOnAThaiPhoneShot() throws {
        let app = launchDemo(extraArgs: ["-AppleLocale", "th_TH@calendar=buddhist"])
        tap(app.buttons["History"])
        tap(app.buttons["Previous month"])
        tap(app.buttons["Next month"]) // film shows Dec -> Nov -> Dec back-to-back
        tap(app.buttons["Previous month"])
        tap(app.buttons.matching(NSPredicate(format: "label ENDSWITH ' recap'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Time"].waitForExistence(timeout: patience))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS ', 25'")).firstMatch.exists)
        snap("recap-thai-phone")
    }

    func testGymUxBatchShots() throws {
        continueAfterFailure = false
        let app = launchDemo()

        // 1. A plain rep record (demo suggests 75 kg × 10 > prior 75 × 9) shows no callout
        tap(app.buttons["Start workout"].firstMatch)
        XCTAssertTrue(app.buttons["Mark set 1 done"].firstMatch.waitForExistence(timeout: patience))
        XCTAssertFalse(app.staticTexts["midSetCallout"].exists, "Only a new rank may show a callout")
        snap("batch-midset-callout")

        // 2. Finish early confirmation sheet after ticking 1 set
        tap(app.buttons["Mark set 1 done"].firstMatch)
        tap(app.buttons["Finish"].firstMatch)
        XCTAssertTrue(app.staticTexts["Finish with 1 of 15 sets?"].waitForExistence(timeout: patience), "Finish early prompt must show logged/planned set count")
        XCTAssertTrue(app.buttons["Keep going"].exists, "Finish early prompt must include Keep going button")
        snap("batch-finish-early")
        tap(app.buttons["Keep going"])
        tap(app.buttons["Keep for later"].firstMatch)
    }

    /// An exercise added while training: Finish asks whether the split gets it too, and does what you answer.
    func testFinishAsksAboutTheSplitShots() throws {
        continueAfterFailure = false
        let app = launchDemo()
        let lift = "Back squat"

        /// Does one set, adds the lift, finishes with `answer`, then opens Push on Home.
        func finishPush(answer: String, shot: String) {
            tap(app.buttons["Start workout"].firstMatch)
            tap(app.buttons["Mark set 1 done"].firstMatch)
            tap(app.buttons["Skip"]) // the rest bar would cover Add exercise
            tap(app.buttons["Add exercise"].firstMatch)
            tap(app.buttons["Add \(lift)"].firstMatch)
            tap(app.buttons["Remove \(lift)"].firstMatch) // a second tap takes it out again
            tap(app.buttons["Add \(lift)"].firstMatch)
            closeTopSheet(app)
            tap(app.buttons["Finish"].firstMatch)
            XCTAssertTrue(app.buttons["Keep going"].waitForExistence(timeout: patience), "Finishing early asks first")
            tapOnTop(app, "Finish")
            XCTAssertTrue(app.staticTexts["Update Push too?"].waitForExistence(timeout: patience), "Finish must ask about the split")
            usleep(700_000)
            snap(shot)
            tap(app.buttons[answer])
            tap(app.buttons["finishDone"])
            tap(app.buttons["Push"].firstMatch)
            XCTAssertTrue(app.descendants(matching: .any)["Triceps pushdown"].firstMatch.waitForExistence(timeout: patience), "Push opens with its exercises")
        }
        let added = app.descendants(matching: .any)[lift].firstMatch

        finishPush(answer: "Only this workout", shot: "finish-split-question")
        XCTAssertFalse(added.exists, "Only this workout leaves the split alone")
        finishPush(answer: "Update split", shot: "finish-split-question-again")
        XCTAssertTrue(added.waitForExistence(timeout: patience), "Update split adds the exercise")
        snap("finish-split-updated")
    }

    /// The message can't be seen here: without the intro its 6 s run out before Home is drawn. A unit test pictures it and taps its Undo.
    func testAWorkoutLeftOpenIsInHistoryShot() throws {
        continueAfterFailure = false
        let app = launchDemo("left-open")
        XCTAssertTrue(app.buttons["Start workout"].firstMatch.waitForExistence(timeout: patience), "No workout is running any more")
        tap(app.buttons["History"])
        XCTAssertTrue(app.descendants(matching: .any)["Evening push"].firstMatch.waitForExistence(timeout: patience), "It is saved")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1h'")).firstMatch.exists, "It ends at its last set, not when the app opens")
        snap("left-open-history")
    }

    func testAddExercise20Shot() throws {
        continueAfterFailure = false
        let app = launchDemo(extraArgs: ["-shotAddExercise20"])
        let addedTitle = app.staticTexts["Cable fly"]
        XCTAssertTrue(addedTitle.waitForExistence(timeout: patience), "Added 21st exercise must exist")
        XCTAssertTrue(addedTitle.isHittable, "Added 21st exercise must be scrolled into view")
        let setDoneBtn = app.buttons["Mark set 1 done"].firstMatch
        XCTAssertTrue(setDoneBtn.waitForExistence(timeout: patience) && setDoneBtn.isHittable, "Added 21st exercise must be open with set 1 visible")
        snap("batch-add-exercise-20")

        // Scrolled up, then slightly scrolled: status bar cover and title-bar fade
        app.swipeUp()
        usleep(400_000)
        snap("slop-scroll-workout")
        app.swipeDown()
        usleep(300_000)
        dragSmall(app)
        snap("slop-fade-workout")

        // The arrow and its fade leave as soon as the page arrives, not at the next clock tick
        let arrow = app.buttons["Go to the current set"]
        tap(arrow)
        XCTAssertTrue(arrow.waitForNonExistence(timeout: patience), "The arrow goes once the current set is in sight")
        snap("workout-arrow-gone")
    }

    func testSlopGuideShots() throws {
        continueAfterFailure = false

        // 1. Share picture with 3 new bests ("8 exercises · 24 sets · 3 new bests")
        let appShare = launchDemo(extraArgs: ["-shotShare3Bests"])
        XCTAssertTrue(appShare.buttons["Share"].waitForExistence(timeout: patience))
        usleep(400_000)
        snap("slop-share-3-bests")
        appShare.terminate()

        // 2. Scrolled status bar + title-bar fade on Settings, Privacy, Exercise (Lift)
        let app = launchDemo()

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
    }

    func testCompleteShareDarkAndPhotoShots() throws {
        continueAfterFailure = false
        let appDark = launchDemo(extraArgs: ["-shotCompleteShare"])
        XCTAssertTrue(appDark.buttons["Photos"].waitForExistence(timeout: patience), "Photo row must be visible on Dark when opened from Complete")
        XCTAssertFalse(appDark.staticTexts["Ink"].exists, "Ink row must stay hidden on Dark")
        snap("complete-share-dark")
        appDark.terminate()

        let appPhoto = launchDemo(extraArgs: ["-shotCompleteSharePhoto"])
        XCTAssertTrue(appPhoto.buttons["Remove photo"].waitForExistence(timeout: patience), "Remove photo button must appear once a photo is picked")
        XCTAssertFalse(appPhoto.staticTexts["Ink"].exists, "Ink row must stay hidden when a photo is picked")
        snap("complete-share-photo")
    }

    /// Buttons drawn smaller than 44 points take a tap just outside what you see.
    func testSmallButtonsTakeATapBesideThem() throws {
        continueAfterFailure = false
        func tapAbove(_ button: XCUIElement, by points: CGFloat) {
            XCTAssertTrue(button.waitForExistence(timeout: patience))
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -points)).tap()
            usleep(700_000)
        }
        let photo = launchDemo(extraArgs: ["-shotCompleteSharePhoto"])
        tapAbove(photo.buttons["Remove photo"], by: 4)
        XCTAssertFalse(photo.buttons["Remove photo"].exists, "A tap 4 points above the x must remove the photo")
        XCTAssertFalse(photo.staticTexts["Ink"].exists)
        tapAbove(photo.buttons["Clear"], by: 5)
        XCTAssertTrue(photo.staticTexts["Ink"].exists, "A tap 5 points above Clear, just outside its switch, must pick it")
        photo.terminate()

        let app = launchDemo()
        tap(app.buttons["Progress"])
        XCTAssertTrue(app.buttons["W"].isSelected)
        tapAbove(app.buttons["M"], by: 4)
        XCTAssertTrue(app.buttons["M"].isSelected, "A tap 4 points above M must show the months")
        snap("progress-months")
    }

    /// Days without a badge: the page fits, and a new rank swaps in on the body.
    func testFinishPageRanks() throws {
        continueAfterFailure = false
        func card(_ app: XCUIApplication, _ start: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        }
        let normal = launchDemo(extraArgs: ["-shotNewBadges", "b89dc62f"])
        XCTAssertTrue(card(normal, "Chest, shoulders").waitForExistence(timeout: patience))
        sleep(2)
        snap("finish-normal")
        XCTAssertTrue(card(normal, "Best set").isHittable)
        normal.terminate()

        let up = launchDemo(extraArgs: ["-shotNewBadges", "13c322a0"])
        XCTAssertTrue(card(up, "Chest is").waitForExistence(timeout: patience))
        sleep(2)
        snap("finish-rank-up")
        XCTAssertTrue(card(up, "5 new bests").isHittable)
        up.terminate()
    }

    func testAutomaticBackupShots() throws {
        continueAfterFailure = false
        func data(_ app: XCUIApplication) {
            tap(app.buttons["Settings"])
            tap(app.buttons["Data"])
            usleep(500_000)
        }
        let on = launchDemo(extraArgs: ["-shotBackup", "iCloud Drive"])
        data(on)
        let folder = on.buttons["Folder"]
        XCTAssertTrue(folder.waitForExistence(timeout: patience))
        XCTAssertTrue(on.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved today, '")).firstMatch.exists)
        snap("backup-on")
        tap(on.buttons["Automatic backup"])
        XCTAssertTrue(folder.waitForNonExistence(timeout: patience), "Off takes the folder row away")
        usleep(500_000)
        snap("backup-off")
        tap(on.buttons["Automatic backup"])
        XCTAssertTrue(folder.waitForExistence(timeout: patience), "On again without picking a folder")
        XCTAssertEqual(folder.value as? String, "Track")
        usleep(500_000)
        snap("backup-own-folder")
        tap(on.buttons["Automatic backup"]) // nothing leaks into the next launch
        XCTAssertTrue(folder.waitForNonExistence(timeout: patience))
        on.terminate()

        let failed = launchDemo(extraArgs: ["-shotBackup", "iCloud Drive", "-shotBackupFailed"])
        data(failed)
        XCTAssertTrue(failed.staticTexts["Last backup failed"].waitForExistence(timeout: patience))
        snap("backup-failed")
        failed.terminate()

        let long = launchDemo(extraArgs: ["-shotBackup", "My very long folder name for all the workouts I ever did"])
        data(long)
        XCTAssertTrue(long.buttons["Folder"].waitForExistence(timeout: patience))
        snap("backup-long-name")
        long.terminate()

        let ask = launchDemo(extraArgs: ["-shotNewBadges", "b89dc62f", "-track.neon.autoBackupAsked", "NO"])
        XCTAssertTrue(ask.buttons["finishDone"].waitForExistence(timeout: patience))
        sleep(2)
        tap(ask.buttons["finishDone"])
        XCTAssertTrue(ask.staticTexts["Back up your workouts?"].waitForExistence(timeout: patience))
        usleep(700_000)
        snap("backup-question")
        tap(ask.buttons["Not now"])
        XCTAssertTrue(ask.buttons["Not now"].waitForNonExistence(timeout: patience))
        ask.terminate()
    }

    func testNewBadgesOnWorkoutComplete() throws {
        continueAfterFailure = false
        let one = launchDemo(extraArgs: ["-shotNewBadges", "efa63def"])
        let row = one.buttons["New badge, Quality Volume"]
        XCTAssertTrue(row.waitForExistence(timeout: patience))
        sleep(1)
        snap("badge-new-1")
        tap(row)
        XCTAssertTrue(one.staticTexts["Complete 50 sets"].exists, "The new badge opens")
        closeTopSheet(one)
        one.terminate()

        let two = launchDemo(extraArgs: ["-shotNewBadges", "5d170c83"])
        XCTAssertTrue(two.buttons["Building a Habit"].waitForExistence(timeout: patience))
        sleep(1)
        snap("badge-new-2")
        tap(two.buttons["finishDone"])
        tap(two.buttons["Progress"])
        tap(two.buttons["Badges"])
        XCTAssertTrue(two.staticTexts["8 of 24 completed"].exists)
        snap("badges-some")
        two.swipeUp()
        two.swipeUp()
        snap("badges-some-end")
        two.terminate()

        let three = launchDemo(extraArgs: ["-shotNewBadges", "1849fff5"])
        XCTAssertTrue(three.buttons["High-Frequency Week"].waitForExistence(timeout: patience))
        sleep(1)
        snap("badge-new-3")
        three.swipeUp()   // the status bar cover
        usleep(400_000)
        snap("slop-scroll-complete")
        three.terminate()

        let many = launchDemo(extraArgs: ["-shotNewBadges", "all"])
        let showAll = many.buttons.matching(NSPredicate(format: "label ENDSWITH 'new badges'")).firstMatch
        XCTAssertTrue(showAll.waitForExistence(timeout: patience))
        sleep(1)
        snap("badge-new-many")
        tap(showAll)
        XCTAssertTrue(many.staticTexts["Badges"].exists, "Show all opens the Badges page")
    }

    /// Every place where one thing turns into another, opened and closed at normal speed for the film.
    func testMorphsOnFilm() throws {
        let app = launchDemo()

        // 1. The arrange arrows into the tick
        tap(app.buttons["Arrange splits"])
        tap(app.buttons["Done arranging splits"])

        // 2. Home's card into the workout page: back button, then a swipe back
        tap(app.buttons["Start workout"].firstMatch)
        XCTAssertTrue(app.buttons["Finish"].exists, "The card opens the workout")
        tap(app.buttons["Keep for later"].firstMatch)
        tap(app.buttons["Continue workout"])
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.12))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.12)))
        XCTAssertTrue(app.buttons["Continue workout"].waitForExistence(timeout: patience), "Swiping back returns Home")
        usleep(700_000)

        // 3. A short pop-up into a tall one, and a tall one into a short one
        tap(app.buttons["Continue workout"])
        tap(app.buttons["Bench Press options"])
        tap(app.buttons["Setup note"])
        closeTopSheet(app)
        tap(app.staticTexts["Push"].firstMatch)
        tap(app.buttons["Rename workout"])
        closeTopSheet(app)
        tap(app.buttons["Keep for later"].firstMatch)

        // 4. The bars into another measure
        tap(app.buttons["Progress"])
        for measure in ["Sets", "Time", "Workouts", "Volume"] {
            tap(app.buttons[measure].firstMatch)
        }

        // 5. A medal into its page
        tap(app.buttons["Badges"])
        tap(app.buttons["Twelve Weeks Strong"])
        closeTopSheet(app)
        closeTopSheet(app)
        XCTAssertTrue(app.buttons["Badges"].isHittable, "Everything has closed again")
    }

    /// The screens no other test opens, so the picture set shows the whole app.
    func testRemainingScreensShots() throws {
        continueAfterFailure = false
        let app = launchDemo()

        // Bins: a swiped row trades its arrow for a bin on the same spot, on every page
        let homeBin = swipedBin(app, row: "Legs", bin: "Delete Legs", shot: "bin-home")
        tap(app.buttons["Legs"].firstMatch)
        let splitBin = swipedBin(app, row: "Back squat", bin: "Remove Back squat", shot: "bin-split")
        XCTAssertEqual(homeBin, splitBin, accuracy: 1, "The bin sits on one spot on Home and on a split")
        tap(app.staticTexts["Back squat"].firstMatch)
        snap("split-row-open")
        tap(app.staticTexts["Back squat"].firstMatch) // film shows it glide shut
        app.staticTexts["Back squat"].firstMatch.doubleTap() // quick second tap mid-glide
        usleep(700_000)
        tap(app.buttons["Back"].firstMatch)

        // 1. Home: arranging splits, and the other two ways to add one
        tap(app.buttons["Arrange splits"])
        snap("home-arrange")
        tap(app.buttons["Done arranging splits"])
        tap(app.buttons["New split"])
        tap(app.buttons["Paste"])
        snap("new-split-paste")
        tap(app.buttons["New"])
        XCTAssertTrue(app.buttons["Create split"].isHittable, "New brings its own button back")
        let splitName = app.textFields["Name, like Push A"].firstMatch
        tap(splitName)
        splitName.typeText("A")
        tap(app.buttons["Paste"]) // switching from keyboard-open New to Paste
        tap(app.buttons["Close"].firstMatch)

        // 2. A workout under way: its two menus, arranging, and a rest after four sets
        tap(app.buttons["Start workout"].firstMatch)
        tap(app.staticTexts["Push"].firstMatch)
        snap("workout-menu")
        tap(app.buttons["Arrange exercises"])
        snap("workout-arrange")
        tap(app.buttons["Done"])
        tap(app.buttons["Bench Press options"])
        snap("workout-exercise-options")
        tap(app.buttons["Close"].firstMatch)
        for set in [1, 2, 3, 1] {
            tap(app.buttons["Mark set \(set) done"].firstMatch)
        }
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: patience), "A ticked set starts the rest")
        snap("workout-rest")
        tap(app.buttons["Keep for later"].firstMatch)
        snap("home-running")

        // 3. History: the calendar's picture, last month's recap, and one saved workout
        tap(app.buttons["History"])
        tap(app.buttons["Share calendar"])
        snap("share-calendar")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Previous month"])
        tap(app.buttons["Next month"]) // film shows Dec -> Nov -> Dec back-to-back
        tap(app.buttons["Previous month"])
        tap(app.buttons.matching(NSPredicate(format: "label ENDSWITH ' recap'")).firstMatch)
        snap("history-recap")
        app.swipeUp()
        snap("history-recap-end")
        app.swipeDown()
        usleep(700_000)
        tap(app.buttons["Share recap"])
        snap("share-recap")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Back to History"].firstMatch)
        tap(app.buttons["Next month"])
        tap(app.staticTexts["Legs"].firstMatch)
        snap("history-session")
        app.swipeUp()
        snap("history-session-end")
        app.swipeDown()
        usleep(700_000)
        tap(app.buttons["Workout options"])
        snap("history-session-options")
        tap(app.buttons["Share workout"])
        tap(app.buttons["Top lifts"])
        snap("share-top-lifts")
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["Back to History"].firstMatch)

        // 4. A rest time of your own
        tap(app.buttons["Home"])
        tap(app.buttons["Settings"])
        tap(app.buttons["Rest timer"])
        tap(app.buttons["Custom"])
        snap("rest-custom")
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
        XCTAssertTrue(app.staticTexts["Finish your first workout"].exists, "A new user's Progress shows the first chart")
        XCTAssertTrue(app.staticTexts["First badges"].exists, "A new user's Progress shows the first badges")
        XCTAssertTrue(app.buttons["Next badge, First Step"].exists, "The first badge to earn is marked Next")
        tap(app.buttons["Next badge, First Step"])
        closeTopSheet(app)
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
        XCTAssertTrue(app.buttons["Split options"].waitForExistence(timeout: patience), "Picking a ready-made split opens it")
        snap("66-first-split")
    }

    /// The tutorial with a new user's own taps and typing, from the first page to Let’s go, and one step back from every page.
    func testTutorialTour() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-emptyData"]
        app.launch()
        tap(app.buttons["Settings"])
        tap(app.buttons["About"])
        tap(app.buttons["Tutorial"])

        /// Waits for a step's words, takes its picture, then acts until the app answers.
        func step(_ words: String, _ shot: String, tap el: XCUIElement, until done: () -> Bool) {
            XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: patience), "Tutorial must say: \(words)")
            usleep(600_000)
            snap(shot)
            // `for … where` asks again after a yes; on a slow Mac that outlasted the 90 s rest, and Skip was gone.
            var moved = done()
            for _ in 0..<3 {
                if moved { break }
                if el.exists { el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
                for _ in 0..<12 {
                    moved = done()
                    if moved { break }
                    usleep(250_000)
                }
            }
            XCTAssertTrue(moved, "Tutorial must move on after: \(words)")
        }

        /// The tutorial's own back button must lead from one step's words to the step that says `words`.
        func back(from now: String, to words: String, _ shot: String) {
            XCTAssertTrue(app.staticTexts[now].waitForExistence(timeout: patience), "Tutorial must say: \(now)")
            tap(app.buttons["Previous step"])
            XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: patience), "Back must lead to: \(words)")
            usleep(600_000)
            snap(shot)
        }

        /// A tip that only explains must give way to one that says what to tap.
        func explains(_ words: String, _ shot: String, then action: String) {
            let next = app.staticTexts[action]
            XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 6.0) || next.exists, "Tutorial must say: \(words)")
            snap(shot)
            XCTAssertTrue(next.waitForExistence(timeout: patience), "Tutorial must then say: \(action)")
        }

        XCTAssertTrue(app.staticTexts["Welcome to Track"].waitForExistence(timeout: patience), "The tutorial must open")
        for i in 1...4 {
            snap("tut-0-welcome-\(i)")
            sleep(1)
        }
        XCTAssertFalse(app.buttons["Previous step"].exists && app.buttons["Previous step"].isHittable, "There is nothing before the first page")
        tap(app.buttons["Next"])
        back(from: "Tap Push to add it", to: "Welcome to Track", "tut-1-back")
        tap(app.buttons["Next"])

        step("Tap Push to add it", "tut-1-push", tap: app.buttons["Push"]) { app.buttons["Split options"].exists }
        back(from: "Start the workout", to: "Tap Push to add it", "tut-2-back")
        step("Tap Push to add it", "tut-2-push-again", tap: app.buttons["Push"]) { app.buttons["Split options"].exists }
        let weight = app.textFields["kg, set 1"]
        step("Start the workout", "tut-2-start", tap: app.buttons["Start workout"].firstMatch) { weight.exists }

        back(from: "Type your weight, then Next", to: "Start the workout", "tut-3-back")
        step("Start the workout", "tut-3-start-again", tap: app.buttons["Start workout"].firstMatch) { weight.exists }

        let next = app.buttons["Next"]
        XCTAssertTrue(app.staticTexts["Type your weight, then Next"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: patience), "The weight box must be ready to type in")
        app.typeText("60")
        step("Type your weight, then Next", "tut-3-weight", tap: next) { app.staticTexts["Your reps, then Next"].exists }
        back(from: "Your reps, then Next", to: "Type your weight, then Next", "tut-4-back")
        XCTAssertEqual(weight.value as? String, "60", "Back keeps what was typed")
        step("Type your weight, then Next", "tut-4-weight-again", tap: next) { app.staticTexts["Your reps, then Next"].exists }
        app.typeText("8")
        step("Your reps, then Next", "tut-4-reps", tap: next) { app.staticTexts["Reps you had left, then Done"].exists }
        back(from: "Reps you had left, then Done", to: "Your reps, then Next", "tut-5-back")
        step("Your reps, then Next", "tut-5-reps-again", tap: next) { app.staticTexts["Reps you had left, then Done"].exists }
        app.typeText("2")
        step("Reps you had left, then Done", "tut-5-rir", tap: app.buttons["Done"]) { !app.keyboards.firstMatch.exists }
        back(from: "Done resting? Tap Skip", to: "Reps you had left, then Done", "tut-6-back")
        app.typeText("2")
        step("Reps you had left, then Done", "tut-6-rir-again", tap: app.buttons["Done"]) { !app.keyboards.firstMatch.exists }
        step("Done resting? Tap Skip", "tut-6-rest", tap: app.buttons["Skip"]) { !app.buttons["Skip"].exists }
        back(from: "Tap Finish to stop any time", to: "Reps you had left, then Done", "tut-7-back")
        app.typeText("2")
        step("Reps you had left, then Done", "tut-7-rir-again", tap: app.buttons["Done"]) { !app.keyboards.firstMatch.exists }
        step("Done resting? Tap Skip", "tut-7-rest-again", tap: app.buttons["Skip"]) { !app.buttons["Skip"].exists }

        let keepGoing = app.buttons["Keep going"]
        func finish(_ shot: String) {
            step("Tap Finish to stop any time", shot, tap: app.buttons["Finish"].firstMatch) { keepGoing.exists }
            sleep(1)
            snap("\(shot)-sheet")
            tapOnTop(app, "Finish")
        }
        finish("tut-7-finish")
        explains("Your first real workout earns this", "tut-8-badge", then: "Tap Done")
        back(from: "Tap Done", to: "Tap Finish to stop any time", "tut-8-back")
        finish("tut-8-finish-again")

        let onward = app.buttons["finishDone"]
        explains("Your first real workout earns this", "tut-9-badge", then: "Tap Done")
        let close = app.buttons["Close"]
        step("Tap Done", "tut-9-badge-tap", tap: app.buttons["New badge, First Step"]) { close.exists }
        sleep(1)
        snap("tut-9-badge-open")
        closeTopSheet(app)
        step("Tap Done", "tut-9-done", tap: onward) { !onward.exists }
        XCTAssertTrue(app.staticTexts["Tap Rank to see your muscles"].waitForExistence(timeout: patience))
        back(from: "Tap Rank to see your muscles", to: "Tap Done", "tut-10-back")
        step("Tap Done", "tut-10-done-again", tap: onward) { !onward.exists }

        let letsGo = app.buttons["Let’s go"]
        step("Tap Rank to see your muscles", "tut-10-progress", tap: app.buttons["Rank"]) { letsGo.exists }
        back(from: "Tap Let’s go", to: "Tap Rank to see your muscles", "tut-11-back")
        step("Tap Rank to see your muscles", "tut-11-rank-again", tap: app.buttons["Rank"]) { letsGo.exists }
        explains("Every muscle earns a rank", "tut-11-rank", then: "Tap Let’s go")
        step("Tap Let’s go", "tut-12-lets-go", tap: letsGo) { !letsGo.exists }

        // The practice data must be gone: this user still has no splits
        tap(app.buttons["Back"].firstMatch)
        XCTAssertTrue(app.staticTexts["Ready-made splits"].waitForExistence(timeout: patience), "The tutorial must not leave its practice data behind")
    }
}
