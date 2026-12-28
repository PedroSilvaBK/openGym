import XCTest

/**
 * While a workout's motion is recorded, every set has a Start before its Done, on the set page and
 * on the rest before it. Run by .github/workflows/ios.yml (ios/ci/add-watch-ui-tests.rb).
 */
final class RecordMotionUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-OpenGymWatchDemo", "-OpenGymWatchScreen", "recording", "-recordMotion", "YES", "-OpenGymWatchFakeMotion"]
        app.launch()
    }

    /// The button once it is there, past the moment a tap is ignored after another (TouchLock).
    private func button(_ label: String) -> XCUIElement {
        let b = app.buttons[label].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 15), "no \(label) button")
        Thread.sleep(forTimeInterval: 1.5)
        return b
    }

    func testStartThenDoneAndStartFromTheRest() {
        button("Start").tap()
        button("Done").tap()
        // The reps are asked with no number filled in, so there is nothing to save yet.
        XCTAssertTrue(app.staticTexts["How many reps?"].waitForExistence(timeout: 5), "the reps were not asked")
        XCTAssertFalse(app.buttons["Save"].firstMatch.isEnabled, "a count nobody made could be saved")
        Thread.sleep(forTimeInterval: 1.5)
        app.descendants(matching: .any)["repCount"].firstMatch.tap()
        button("7").tap()
        app.buttons["Save"].firstMatch.tap()
        button("Save").tap()
        // The rest's Start takes Skip's place: it ends the rest and starts the next set.
        button("Start").tap()
        XCTAssertTrue(button("Done").exists)
        XCTAssertFalse(app.buttons["−15 s"].exists, "the rest went on")
    }

    func testDoneWithoutStart() {
        button("Start").press(forDuration: 1.2)
        button("Done without start").tap()
        button("Skip").tap()
        XCTAssertTrue(app.buttons["−15 s"].waitForExistence(timeout: 5), "the set was not logged")
    }
}
