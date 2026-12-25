//
//  LiveServerTests.swift
//  ComeOnBackPagerUITests
//
//  The app on a real iPad with a real test server: update over version 1.0, enroll, page, come
//  back with an old form or board while a second console pages the same person, largest text,
//  sign out. The second console is this test itself, through the API. All people are invented.
//
//  Skipped unless these are given (xcodebuild passes them on with TEST_RUNNER_ in front):
//    COB_LIVE_API                    the facility's address in the API
//    COB_LIVE_TOKEN                  a console's access token there
//    COB_LIVE_CODE, COB_LIVE_CODE2   unused enrollment codes
//    COB_APP_ID                      the app the Mac starts, for test6
//  Q1 to Q4 have to be available, without a phone, in an area with the positions I1 and I2.
//  The numbers put the steps in order. 0 and 1 need the right version installed before them.
//

import XCTest

@MainActor
final class LiveServerTests: XCTestCase {
    private var app: XCUIApplication!
    private let given = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipIf(given["COB_LIVE_TOKEN"] == nil, "No test server given")
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
    }

    override func tearDown() async throws { app?.terminate() }

    // MARK: - Updating over version 1.0

    /// Runs with version 1.0 as the app under test.
    func test0EnrollOnTheOldApp() throws {
        app.launch()
        enroll(with: given["COB_LIVE_CODE"]!, from: "Enroll this workstation", thenShows: "PLAN")
        XCTAssertTrue(app.staticTexts["Q1"].waitForExistence(timeout: 20), "Q1 is not on the old app's board")
        picture("version-1.0-enrolled")
    }

    /// Runs after the new version was installed over it.
    func test1StillEnrolledAfterTheUpdate() async throws {
        app.launch()
        XCTAssertFalse(app.buttons["Enroll this iPad"].waitForExistence(timeout: 12), "The update lost the enrollment")
        XCTAssertTrue(app.buttons["Plan"].exists, "Not the new board")
        picture("after-the-update")
        open("Q1")
        app.segmentedControls.buttons["ASAP"].tap()
        send()
        try await serverShows("Q1", "ASAP", nil)
    }

    // MARK: - Paging

    func test2PageChangeAndCancel() async throws {
        launchOnBoard()
        open("Q1")
        app.segmentedControls.buttons["ASAP"].tap()
        app.buttons["I1"].tap()
        send()
        try await serverShows("Q1", "ASAP", "I1")

        open("Q1")
        app.segmentedControls.buttons["Normal"].tap()
        app.buttons["30 min"].tap()
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Page Q1 at '")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let time = String(title.label.dropFirst("Page Q1 at ".count).prefix(5))
        send()
        try await serverShows("Q1", time, "I1")

        open("Q1")
        app.buttons["Cancel page"].tap()
        try await serverShows("Q1", nil, nil)
    }

    /// The form was open when the iPad went away; the other console paged the same person.
    func test3FormOpenWhileAway() async throws {
        launchOnBoard()
        open("Q2")
        app.segmentedControls.buttons["ASAP"].tap()

        XCUIDevice.shared.press(.home)
        // The app goes on asking for the board under test, unless the Mac holds it still meanwhile.
        try await Task.sleep(for: .seconds(30))
        try await secondConsolePages("Q2", "SOON", for: "I2")
        app.activate()
        try await Task.sleep(for: .seconds(1.5)) // The board comes in and moves the form, which then takes no taps for a moment.
        app.buttons["Page"].tap()

        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nothing was sent. Q2 has since been paged'"))
        XCTAssertTrue(notice.firstMatch.waitForExistence(timeout: 15), "No word about the other console's page")
        try await Task.sleep(for: .seconds(6))
        try await serverShows("Q2", "SOON", "I2")
    }

    /// The board was open; the person is paged as fast as the test can tap after coming back.
    func test4BoardOpenWhileAway() async throws {
        launchOnBoard()
        _ = find("Q3")
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(30))
        try await secondConsolePages("Q3", "SOON", for: "I2")
        app.activate()
        open("Q3")
        let sawOtherPage = app.staticTexts["Page Q3 SOON for I2"].exists
        app.buttons["Close"].tap()
        XCTAssertTrue(sawOtherPage, "The form opened without the other console's page")
        try await serverShows("Q3", "SOON", "I2")
    }

    func test5LargestText() throws {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Plan"].waitForExistence(timeout: 20))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 5))
        picture("largest-text-board")
        for name in ["Messages", "Teams", "Plan", "Sign out", "Sign in"] {
            XCTAssertTrue(app.buttons[name].isHittable, "\(name) can't be tapped")
        }
        for name in ["Messages", "Plan"] {
            app.buttons[name].tap()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
            picture("largest-text-\(name)")
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["Plan"].waitForExistence(timeout: 20))
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 5))
        XCTAssertTrue(find("Q1").exists, "Q1 is not on the board")
    }

    /// Suspended by iPadOS for two minutes with the form open. It never does that to an app that
    /// a test started, so the Mac has to: it waits for the step below in the log.
    func test6SuspendedWithTheFormOpen() async throws {
        guard let id = given["COB_APP_ID"] else { throw XCTSkip("Needs a Mac that starts the app") }
        launchOnBoard()
        app.terminate()
        app = XCUIApplication(bundleIdentifier: id)
        XCTContext.runActivity(named: "MAC: start the app") { _ in }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "The Mac did not start the app")
        XCTAssertTrue(app.buttons["Plan"].waitForExistence(timeout: 20), "Not on the board")
        open("Q4")
        app.segmentedControls.buttons["ASAP"].tap()

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackgroundSuspended, timeout: 60), "Still running in the background")
        try await Task.sleep(for: .seconds(60))
        try await secondConsolePages("Q4", "SOON", for: "I2")
        try await Task.sleep(for: .seconds(60))
        XCTAssertEqual(app.state, .runningBackgroundSuspended)
        app.activate()
        try await Task.sleep(for: .seconds(1.5)) // The board comes in and moves the form, which then takes no taps for a moment.
        app.buttons["Page"].tap()

        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nothing was sent. Q4 has since been paged'"))
        XCTAssertTrue(notice.firstMatch.waitForExistence(timeout: 15), "No word about the other console's page")
        try await Task.sleep(for: .seconds(6))
        try await serverShows("Q4", "SOON", "I2")
    }

    // MARK: - Leaving and enrolling again

    func test7SignOutOfTheConsole() throws {
        launchOnBoard()
        app.buttons["More"].tap()
        app.buttons["Sign this iPad out…"].tap()
        let sure = app.buttons["Sign this iPad out"]
        XCTAssertTrue(sure.waitForExistence(timeout: 5), "It signs out without asking")
        sure.tap()
        XCTAssertTrue(app.buttons["Enroll this iPad"].waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Enroll this iPad"].waitForExistence(timeout: 15), "Signed in again after a restart")
    }

    func test8Enroll() throws {
        app.launch()
        enroll(with: given["COB_LIVE_CODE2"]!)
        XCTAssertTrue(find("Q1").exists, "Q1 is not on the board")
    }

    // MARK: - The app

    private func enroll(with code: String, from start: String = "Enroll this iPad", thenShows button: String = "Plan") {
        let enroll = app.buttons[start]
        XCTAssertTrue(enroll.waitForExistence(timeout: 15), "Not on the enrollment screen")
        enroll.tap()

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let go = system.alerts.buttons["Continue"].firstMatch
        if go.waitForExistence(timeout: 15) { go.tap() }

        let field = app.webViews.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), "The sign-in page has no field for the code")
        field.tap()
        field.typeText(code + "\n")
        XCTAssertTrue(app.buttons[button].waitForExistence(timeout: 30), "No board after enrolling")
    }

    private func launchOnBoard() {
        app.launch()
        let plan = app.buttons["Plan"], needed = app.buttons["Enroll this iPad"]
        for _ in 0..<40 where !plan.exists && !needed.exists { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5)) }
        // An old sign-in shows the board for a moment before the server refuses it.
        if needed.exists || needed.waitForExistence(timeout: 3) { enroll(with: given["COB_LIVE_CODE"]!) }
        XCTAssertTrue(plan.waitForExistence(timeout: 20), "Not on the board")
        XCTAssertTrue(find("Q1").exists, "Q1 is not on the board")
    }

    private func find(_ who: String) -> XCUIElement {
        let row = app.descendants(matching: .any).matching(identifier: "available.\(who)").firstMatch
        _ = row.waitForExistence(timeout: 10)
        for _ in 0..<8 where !row.exists || !row.isHittable { app.collectionViews.firstMatch.swipeUp() }
        return row
    }

    private func open(_ who: String, line: UInt = #line) {
        let row = find(who)
        XCTAssertTrue(row.exists, "\(who) is not on the board", line: line)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6)) // Right after a form closes, the board takes no taps.
        row.initials(who).tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10), "The form did not open", line: line)
    }

    private func send() {
        app.buttons["Page"].tap()
        XCTAssertTrue(app.buttons["Plan"].waitForExistence(timeout: 15), "The form stayed open")
    }

    /// Only while the app is in front.
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - The second console

    private func call(_ method: String, _ path: String, _ body: [String: String]? = nil) async throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: given["COB_LIVE_API"]! + path)!)
        request.httpMethod = method
        request.setValue("Bearer " + given["COB_LIVE_TOKEN"]!, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, data)
    }

    private func secondConsolePages(_ who: String, _ time: String, for position: String) async throws {
        let (status, _) = try await call("POST", "/controllers/\(who)/beback", ["time": time, "forPosition": position])
        XCTAssertEqual(status, 201)
    }

    private func serverShows(_ who: String, _ time: String?, _ position: String?, line: UInt = #line) async throws {
        var seen = "nothing"
        for _ in 0..<20 {
            let (_, data) = try await call("GET", "")
            let board = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let people = (board?["areas"] as? [[String: Any]] ?? []).flatMap { $0["controllers"] as? [[String: Any]] ?? [] }
            let page = people.first { $0["initials"] as? String == who }?["beBack"] as? [String: Any]
            let (hasTime, hasPosition) = (page?["time"] as? String, page?["forPosition"] as? String)
            if hasTime == time && hasPosition == position { return }
            seen = "\(hasTime ?? "no page") \(hasPosition ?? "")"
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTFail("The server has \(seen) for \(who)", line: line)
    }
}
