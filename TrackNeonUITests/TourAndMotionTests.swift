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

    private func tapIfExists(_ el: XCUIElement, wait: TimeInterval = 1.5) -> Bool {
        guard el.waitForExistence(timeout: wait) else { return false }
        el.tap()
        usleep(700_000)
        return true
    }

    func testDemoTourScreenshots() throws {
        let bundle = Bundle(for: TourAndMotionTests.self)
        let demoPath = bundle.path(forResource: "demo", ofType: "json") ?? ""

        let app = XCUIApplication()
        app.launchArguments = demoPath.isEmpty ? [] : ["-demoData", demoPath]
        app.launch()
        sleep(1)

        // 01 Home
        snap("01-home")

        // 02 New split sheet
        if tapIfExists(app.buttons["New split"]) {
            snap("02-new-split")
            _ = tapIfExists(app.buttons["Close"].firstMatch)
        }

        // 07 Split page (Push) + swipe-back gesture test
        if tapIfExists(app.buttons["Push"].firstMatch) {
            snap("07-split")
            if tapIfExists(app.buttons["Edit"]) {
                snap("08-split-edit")
                _ = tapIfExists(app.buttons["Done"])
            }
            // Full-screen swipe-back gesture
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
            sleep(1)
        }

        // 09 Workout
        if tapIfExists(app.buttons["Start workout"].firstMatch) {
            snap("09-workout")

            // 17 Picker
            if tapIfExists(app.buttons["Add exercise"].firstMatch) {
                snap("17-picker")
                _ = tapIfExists(app.buttons["Close"].firstMatch)
            }

            // 19 Finish guard problem toast
            if tapIfExists(app.buttons["Finish"].firstMatch) {
                snap("19-problem-toast")
            }

            // Back to Home
            _ = tapIfExists(app.buttons["Keep for later"].firstMatch)
        }

        // 23 History
        XCTAssertTrue(tapIfExists(app.buttons["History"]), "History tab must exist")
        snap("23-history")
        if tapIfExists(app.buttons["Filter by date"]) {
            snap("24-history-filter")
            _ = tapIfExists(app.buttons["Hide date range"])
        }

        // 32 Progress + XP + Achievements
        XCTAssertTrue(tapIfExists(app.buttons["Progress"]), "Progress tab must exist")
        snap("32-progress")
        if tapIfExists(app.buttons["Level"]) {
            snap("34-xp-sheet")
            _ = tapIfExists(app.buttons["Close"].firstMatch)
        }
        if tapIfExists(app.buttons["Badges"]) {
            snap("35-achievements")
            _ = tapIfExists(app.buttons["Close"].firstMatch)
        }

        // 37 Rank + expanded + Share
        XCTAssertTrue(tapIfExists(app.buttons["Rank"]), "Rank tab must exist")
        snap("37-rank")
        if tapIfExists(app.buttons["Chest"]) {
            snap("38-rank-open")
        }
        if tapIfExists(app.buttons["Share your rank"]) {
            snap("41-share")
            _ = tapIfExists(app.buttons["Close"].firstMatch)
        }

        // 42 Settings (Training / Data / About / Rest / Motion / Privacy)
        XCTAssertTrue(tapIfExists(app.buttons["Home"]), "Home tab must exist")
        XCTAssertTrue(tapIfExists(app.buttons["Settings"]), "Settings button must exist")
        snap("42-settings")
        if tapIfExists(app.buttons["Rest timer"]) {
            snap("43-rest-timer")
            _ = tapIfExists(app.buttons["Close"].firstMatch)
        }
        if tapIfExists(app.buttons["Data"]) {
            snap("45-settings-data")
        }
        if tapIfExists(app.buttons["About"]) {
            snap("50-settings-about")
            if tapIfExists(app.buttons["Motion"]) {
                snap("52-motion")
                _ = tapIfExists(app.buttons["Close"].firstMatch)
            }
            if tapIfExists(app.buttons["Privacy"]) {
                snap("51-privacy")
            }
        }
    }

    func testEmptyStatesTour() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-emptyData"]
        app.launch()
        sleep(1)
        snap("62-empty-home")
        XCTAssertTrue(tapIfExists(app.buttons["History"]), "Empty History tab must exist")
        snap("63-empty-history")
        XCTAssertTrue(tapIfExists(app.buttons["Progress"]), "Empty Progress tab must exist")
        snap("64-empty-progress")
        XCTAssertTrue(tapIfExists(app.buttons["Rank"]), "Empty Rank tab must exist")
        snap("65-empty-rank")
    }
}
