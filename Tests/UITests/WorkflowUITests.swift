import XCTest

final class WorkflowUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false; executionTimeAllowance = 900; XCUIDevice.shared.orientation = .portrait }
    private func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    private func tap(_ id: String, _ timeout: Double = 10, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.descendants(matching: .any)[id].firstMatch
        // Long lists only create the rows on screen, so scroll to find the rest.
        var n = 0
        while !e.waitForExistence(timeout: n == 0 ? timeout : 1) && n < 8 { app.swipeUp(); n += 1 }
        if !e.exists { shot("missing-\(id)") }
        XCTAssertTrue(e.exists, "missing \(id)", file: file, line: line)
        // Something may still be animating away in front of it.
        n = 0
        while !e.isHittable && n < 10 { usleep(200_000); n += 1 }
        n = 0
        while !e.isHittable && n < 8 { app.swipeUp(); n += 1 }
        e.tap()
    }

    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    /// Waits for something, and stops early with the app's own message when it reports a problem.
    private func wait(_ e: XCUIElement, _ timeout: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout), alert = app.alerts["Something went wrong"].firstMatch, failed = find("exportFailed")
        while !e.waitForExistence(timeout: 2) {
            var problem: String?
            if alert.exists { problem = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ") }
            else if failed.exists { problem = failed.label }
            else if Date() > end { problem = "timed out; on screen: " + app.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label).joined(separator: " | ") }
            if let problem { shot("failed-\(what)"); XCTFail("\(what): \(problem)", file: file, line: line); return }
        }
    }

    /// The list fills while files are still being read, and the app takes no taps until that is done.
    private func waitForWork(_ timeout: Double = 120, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(find("activity").waitForNonExistence(timeout: timeout), "still busy", file: file, line: line)
    }

    func testCreateEditAndExport() {
        app.launch(); shot("home")
        tap("newProject"); tap("create")
        tap("tab-add"); tap("add-Star"); sleep(2); shot("editor-portrait")
        XCTAssertTrue(app.buttons["undo"].firstMatch.isEnabled)
        tap("tab-effects"); tap("addEffect"); shot("effects-list"); tap("effect-glow"); sleep(2); shot("effects")
        tap("tab-graph"); tap("addKey"); shot("graph")
        tap("tab-assistant"); shot("assistant")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); shot("editor-landscape")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap("export"); shot("export"); tap("startExport")
        wait(find("exportFinished"), 480, "export"); shot("render-queue")
    }

    func test3DWorkspaceAndPanels() {
        app.launch()
        tap("newProject"); tap("create")
        tap("tab-scene"); tap("add-Camera"); tap("add-Light"); shot("3d")
        app.descendants(matching: .any)["add-3D text"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.typeText("ZMF"); app.alerts.buttons["Add"].tap(); sleep(3); shot("3d-text")
        tap("tab-add"); tap("add-Sparks"); sleep(2); shot("particles")
        tap("tab-properties"); sleep(1); shot("particle-properties")
        tap("tab-effects"); tap("effectPresets"); sleep(6); shot("preset-browser"); app.buttons["Close"].firstMatch.tap()
        tap("tab-tools"); sleep(1); shot("tools")
        tap("tab-audio"); shot("audio")
        XCTAssertFalse(app.alerts["Something went wrong"].exists)
    }

    func testAutoEditorMakesAnEdit() {
        app.launchArguments = ["-seedAuto"]; app.launch()
        wait(find("media-Clip B.mov"), 180, "seeding"); waitForWork(); shot("auto-editor")
        tap("makeEdit", 60)
        wait(find("tab-properties"), 300, "auto-edit"); sleep(3); shot("auto-edit-timeline")
        app.descendants(matching: .any)["preview"].firstMatch.tap(); sleep(3); shot("auto-edit-playing")
    }

    func testFanEditStyleAndItsPattern() {
        app.launch()
        tap("workspace-styles"); tap("style-Fan Edit Drop")
        tap("patternAdd"); shot("beat-pattern")
        app.swipeUp(); shot("beat-pattern-steps")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.alerts["Something went wrong"].exists)
    }

    func testRecreateReferenceEdit() {
        app.launchArguments = ["-seedReference"]; app.launch()
        wait(find("media-Clip B.mov"), 180, "seeding"); waitForWork()
        tap("analyze"); shot("analyzing")
        wait(find("Clip details"), 300, "analysis"); shot("blueprint")
        tap("match", 30); sleep(1)
        wait(app.buttons["Match again"].firstMatch, 120, "matching"); shot("matched")
        tap("build"); sleep(3); shot("built")
        tap("measure", 60)
        wait(app.staticTexts["measured match"].firstMatch, 300, "measuring"); shot("score")
        app.descendants(matching: .any)["Compare side by side"].firstMatch.tap(); sleep(2); shot("compare")
        app.navigationBars.buttons.firstMatch.tap(); tap("openTimeline"); sleep(2); shot("reconstructed-timeline")

        // The clips follow each other, so a transition can go between them.
        let clip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clip 2'")).firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout: 10)); clip.tap()
        tap("tab-effects")
        let add = find("addTransition")
        var n = 0
        while !(add.exists && add.isHittable) && n < 8 { app.collectionViews.firstMatch.swipeUp(); n += 1 }
        XCTAssertTrue(add.exists, "no transition offered"); add.tap()
        XCTAssertTrue(find("transition-crossfade").waitForExistence(timeout: 20)); sleep(4); shot("transitions")
        tap("group-3D"); sleep(4); shot("transitions-3d")
        tap("transition-cube")
        XCTAssertTrue(find("transition-cube").waitForNonExistence(timeout: 20), "the browser closes")
        sleep(1); shot("transition-added")
        XCTAssertFalse(app.alerts["Something went wrong"].exists)
    }

    func testWorkspacesOpen() {
        app.launch()
        for w in ["effects", "presets", "styles", "models", "queue", "settings", "projects"] {
            tap("workspace-\(w)"); sleep(1); shot("workspace-\(w)")
            app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        }
    }
}
