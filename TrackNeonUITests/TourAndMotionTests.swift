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
        if app.buttons["New split"].exists {
            app.buttons["New split"].tap()
            sleep(1)
            snap("02-new-split")
            app.buttons["Close"].firstMatch.tap()
            sleep(1)
        }

        // 07 Split page
        if app.staticTexts["Full body"].firstMatch.exists {
            // Tap the split card in "Your splits"
            let splitMatches = app.staticTexts.matching(identifier: "Full body")
            if splitMatches.count > 1 {
                splitMatches.element(boundBy: 1).tap()
                sleep(1)
                snap("07-split")
                // Test swipe-back gesture
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: end)
                sleep(1)
            }
        }

        // 09 Workout
        if app.buttons["Start workout"].firstMatch.exists {
            app.buttons["Start workout"].firstMatch.tap()
            sleep(1)
            snap("09-workout")

            // 17 Picker
            if app.buttons["Add exercise"].exists {
                app.buttons["Add exercise"].tap()
                sleep(1)
                snap("17-picker")
                app.buttons["Close"].firstMatch.tap()
                sleep(1)
            }

            // 19 Finish guard problem toast
            if app.buttons["Finish"].exists {
                app.buttons["Finish"].tap()
                sleep(1)
                snap("19-problem-toast")
            }

            // Back to Home
            if app.buttons["Keep for later"].exists {
                app.buttons["Keep for later"].tap()
                sleep(1)
            }
        }

        // 23 History
        if app.buttons["History"].exists {
            app.buttons["History"].tap()
            sleep(1)
            snap("23-history")
        }

        // 32 Progress
        if app.buttons["Progress"].exists {
            app.buttons["Progress"].tap()
            sleep(1)
            snap("32-progress")
        }

        // 37 Rank
        if app.buttons["Rank"].exists {
            app.buttons["Rank"].tap()
            sleep(1)
            snap("37-rank")
        }

        // 42 Settings
        if app.buttons["Home"].exists {
            app.buttons["Home"].tap()
            sleep(1)
        }
        if app.buttons["Settings"].exists {
            app.buttons["Settings"].tap()
            sleep(1)
            snap("42-settings")
            if app.buttons["Data"].exists {
                app.buttons["Data"].tap()
                sleep(1)
                snap("45-settings-data")
            }
            if app.buttons["About"].exists {
                app.buttons["About"].tap()
                sleep(1)
                snap("50-settings-about")
            }
        }
    }

    func testEmptyStatesTour() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-emptyData"]
        app.launch()
        sleep(1)
        snap("62-empty-home")
        if app.buttons["History"].exists { app.buttons["History"].tap(); sleep(1); snap("63-empty-history") }
        if app.buttons["Progress"].exists { app.buttons["Progress"].tap(); sleep(1); snap("64-empty-progress") }
        if app.buttons["Rank"].exists { app.buttons["Rank"].tap(); sleep(1); snap("65-empty-rank") }
    }
}
