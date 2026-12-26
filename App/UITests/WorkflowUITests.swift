import XCTest

final class WorkflowUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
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
        XCTAssertTrue(app.descendants(matching: .any)["exportFinished"].firstMatch.waitForExistence(timeout: 240)); shot("render-queue")
    }

    func testRecreateReferenceEdit() {
        app.launchArguments = ["-seedReference"]; app.launch()
        XCTAssertTrue(app.staticTexts["Clip B"].firstMatch.waitForExistence(timeout: 120) || app.staticTexts["Clip B.mov"].firstMatch.exists)
        tap("analyze"); shot("analyzing")
        let summary = app.staticTexts["Reference blueprint"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 180)); shot("blueprint")
        tap("match", 30); sleep(1)
        XCTAssertTrue(app.buttons["Match again"].firstMatch.waitForExistence(timeout: 120)); shot("matched")
        tap("build"); sleep(3); shot("built")
        tap("measure", 60)
        XCTAssertTrue(app.staticTexts["measured match"].firstMatch.waitForExistence(timeout: 240)); shot("score")
        app.descendants(matching: .any)["Compare side by side"].firstMatch.tap(); sleep(2); shot("compare")
        app.navigationBars.buttons.firstMatch.tap(); tap("openTimeline"); sleep(2); shot("reconstructed-timeline")
    }

    func testWorkspacesOpen() {
        app.launch()
        for w in ["effects", "plugins", "models", "presets", "styles", "queue", "settings", "space3D"] {
            tap("workspace-\(w)"); sleep(1); shot("workspace-\(w)")
            app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        }
    }
}
