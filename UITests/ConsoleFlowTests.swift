//
//  ConsoleFlowTests.swift
//  ComeOnBackPagerUITests
//
//  The app as the person at the console uses it: started, tapped and read from the outside,
//  against a stand-in server. What reached the server counts as much as what is on screen.
//  All people are invented.
//

import XCTest

@MainActor
final class ConsoleFlowTests: XCTestCase {
    private var local: LocalServer!
    private var app: XCUIApplication!
    private var server: StubServer { local.stub }

    private let available = BoardJSON.controller("AB", "AVAILABLE", name: "Avery Bell")
    private let bystander = BoardJSON.controller("CD", "AVAILABLE", minute: 5, name: "Chris Dunn")

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        local = try LocalServer()
        app = XCUIApplication()
        app.launchEnvironment = [
            "COB_UITEST_SERVER": local.url.absoluteString,
            "COB_UITEST_TOKEN": stubAccessToken,
        ]
    }

    override func tearDown() async throws {
        app.terminate()
        local.stop()
        XCTAssertEqual(local.unexpected, [])
    }

    // MARK: - Page, change, cancel

    func testPagingChangingAndCancelling() throws {
        serverHas(available, version: 1)
        app.launch()

        openForm()
        choose("ASAP")
        app.buttons["LC2"].tap()
        expectText("Page AB ASAP for LC2")
        serverWillPage("ASAP", for: "LC2", version: 2)
        app.buttons["Page"].tap()
        waitForRow(toShow: ["ASAP", "LC2", "Not acknowledged"])
        XCTAssertEqual(server.writes.map(\.line), ["POST controllers/AB/beback"])
        XCTAssertEqual(server.writes.last?.body, ["time": "ASAP", "forPosition": "LC2"])

        openForm()
        choose("SOON")
        app.buttons["LC2"].tap() // a second tap takes the position away
        expectText("Page AB SOON")
        serverWillPage("SOON", for: nil, version: 3)
        app.buttons["Page"].tap()
        waitForRow(toShow: ["SOON"], notToShow: ["ASAP", "LC2"])
        XCTAssertEqual(server.writes.count, 2)
        XCTAssertEqual(server.writes.last?.body, ["time": "SOON"])

        openForm()
        choose("Normal")
        app.buttons["30 min"].tap()
        app.buttons["LC1"].tap()
        let time = try clockTimeInTitle()
        serverWillPage(time, for: "LC1", version: 4)
        app.buttons["Page"].tap()
        waitForRow(toShow: [time, "LC1"], notToShow: ["SOON"])
        XCTAssertEqual(server.writes.count, 3)
        XCTAssertEqual(server.writes.last?.body, ["time": time, "forPosition": "LC1"])

        openForm()
        server.write = .http(200, available)
        serverChangesOnWrite(to: available, version: 5)
        app.buttons["Cancel page"].tap()
        waitForRow(toShow: ["AB"], notToShow: [time, "LC1"])
        XCTAssertEqual(server.writes.count, 4)
        XCTAssertEqual(server.writes.last?.line, "DELETE controllers/AB/beback")

        expectNothingMoreIsSent()
        XCTAssertFalse(app.buttons["Dismiss"].exists, "Nothing failed")
    }

    // MARK: - An old board

    /// The iPad slept with the form open, and another console paged AB in the meantime.
    func testPagingFromAnOldBoardSendsNothing() throws {
        serverHas(available, version: 1)
        app.launch()
        openForm()
        choose("ASAP")

        XCUIDevice.shared.press(.home)
        waitUntilTheBoardIsOld()
        serverHas(paged("10:10", for: "LC1", minute: 1), version: 2)
        let held = DispatchSemaphore(value: 0)
        server.boardGate = held
        let fetchesBefore = server.boardFetches.count

        app.activate()
        // The notice moves the form, and right after that the form takes no taps.
        expectText(containing: "This board is")
        pause(0.6)
        app.buttons["Page"].tap()
        wait("the app to ask for the board") { server.boardFetches.count > fetchesBefore }
        pause(1)
        XCTAssertEqual(server.writes.map(\.line), [], "Sent from an old board")

        server.boardGate = nil
        for _ in 0..<20 { held.signal() }
        expectText(containing: "Nothing was sent. AB has since been paged for 10:10 LC1.")
        app.buttons["Close"].tap()
        waitForRow(toShow: ["10:10", "LC1"], notToShow: ["ASAP"])
        XCTAssertFalse(app.buttons["Send again"].exists)
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.map(\.line), [])
    }

    // MARK: - A lost answer

    func testALostAnswerToAPageThatArrivedPagesOnce() throws {
        serverHas(available, version: 1)
        app.launch()
        openForm()
        choose("ASAP")

        server.write = .offline
        serverChangesOnWrite(to: paged("ASAP", for: nil, minute: 1), version: 2)
        app.buttons["Page"].tap()

        waitForRow(toShow: ["ASAP"])
        XCTAssertFalse(app.buttons["Dismiss"].exists, "The board shows that it went through")
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.map(\.line), ["POST controllers/AB/beback"])
    }

    func testAPageThatGotLostCanBeSentAgain() throws {
        serverHas(available, version: 1)
        app.launch()
        openForm()
        choose("ASAP")

        server.write = .offline
        app.buttons["Page"].tap()
        expectText(containing: "it may or may not have gone through")
        XCTAssertFalse(app.buttons["Send again"].exists, "The form has its own button for this")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Send again"].waitForExistence(timeout: 5))
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.count, 1, "It was sent again without anyone asking")

        serverWillPage("ASAP", for: nil, version: 2)
        app.buttons["Send again"].tap()
        waitForRow(toShow: ["ASAP"])
        wait("the notice to go") { !app.buttons["Dismiss"].exists }
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.count, 2)
        XCTAssertEqual(server.writes.last?.body, ["time": "ASAP"])
    }

    func testALostPageIsNotRepeatedOverSomeoneElses() throws {
        serverHas(available, version: 1)
        app.launch()
        openForm()
        choose("ASAP")

        server.write = .offline
        serverChangesOnWrite(to: paged("10:10", for: "LC1", minute: 1), version: 2)
        app.buttons["Page"].tap()
        expectText(containing: "The board has changed since: check AB")
        app.buttons["Close"].tap()

        waitForRow(toShow: ["10:10", "LC1"])
        expectText(containing: "The board has changed since: check AB")
        XCTAssertFalse(app.buttons["Send again"].exists)
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.count, 1)
    }

    /// Nothing gets through, neither boards nor pages, as with the Wi-Fi gone.
    func testPagingWithoutAConnection() throws {
        serverHas(available, version: 1)
        app.launch()
        openForm()
        choose("ASAP")
        server.board = .offline
        server.write = .offline
        expectText(containing: "This board is")
        pause(0.6) // The notice moves the form, and right after that the form takes no taps.
        app.buttons["Page"].tap()
        expectText(containing: "so nothing was sent")
        XCTAssertEqual(server.writes.map(\.line), [])
        app.buttons["Close"].tap()

        serverHas(available, version: 1)
        serverWillPage("ASAP", for: nil, version: 2)
        XCTAssertTrue(app.buttons["Send again"].waitForExistence(timeout: 15))
        expectNothingMoreIsSent()
        app.buttons["Send again"].tap()
        waitForRow(toShow: ["ASAP"])
        wait("the notice to go") { !app.buttons["Dismiss"].exists }
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.map(\.line), ["POST controllers/AB/beback"])
    }

    /// Suspended by iPadOS for two minutes with the form open. It never does that to an app that
    /// a test started, so the Mac has to: it waits for the step below in the log and is told the
    /// app by COB_APP_ID. Real iPads only.
    func testPagingAfterRealSuspensionSendsNothing() throws {
        guard let id = ProcessInfo.processInfo.environment["COB_APP_ID"] else {
            throw XCTSkip("Needs a Mac that starts the app")
        }
        serverHas(available, version: 1)
        app = XCUIApplication(bundleIdentifier: id)
        app.terminate()
        XCTContext.runActivity(named: "MAC: start the app with \(local.url.absoluteString) \(stubAccessToken)") { _ in }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "The Mac did not start the app")
        openForm()
        choose("ASAP")

        XCUIDevice.shared.press(.home)
        wait("iPadOS to suspend the app", timeout: 60) { app.state == .runningBackgroundSuspended }
        let asked = server.boardFetches.count
        pause(120)
        XCTAssertEqual(app.state, .runningBackgroundSuspended)
        XCTAssertEqual(server.boardFetches.count, asked, "Asked for the board while suspended")
        serverHas(paged("10:10", for: "LC1", minute: 1), version: 2)
        let held = DispatchSemaphore(value: 0)
        server.boardGate = held

        app.activate()
        app.buttons["Page"].tap()
        pause(2)
        XCTAssertEqual(server.writes.map(\.line), [], "Sent from an old board")
        server.boardGate = nil
        for _ in 0..<20 { held.signal() }
        expectText(containing: "Nothing was sent. AB has since been paged for 10:10 LC1.")
        expectNothingMoreIsSent()
        XCTAssertEqual(server.writes.map(\.line), [])
    }

    /// More people than fit on the screen: the last one can be reached and paged.
    func testLargestTextReachesEveryone() throws {
        let people = (0..<9).map { BoardJSON.controller("Z\($0)", "AVAILABLE", minute: $0, name: "Person \($0)") }
        server.board = BoardJSON.board(controllers: people, version: 1)
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(app.initials("Z0").waitForExistence(timeout: 20))
        for name in ["Messages", "Teams", "Plan", "Sign out", "Sign in"] {
            XCTAssertTrue(app.buttons[name].isHittable, "\(name) can't be tapped")
        }
        let last = app.initials("Z8")
        // On the list itself: a swipe across the middle of the app misses it.
        for _ in 0..<6 where !last.exists || !last.isHittable { list.swipeUp(); pause(1) }
        XCTAssertTrue(last.exists && last.isHittable, "The last person can't be reached")
        last.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10))
        choose("ASAP")
        XCTAssertTrue(app.buttons["Page"].isHittable, "Page can't be tapped")
    }

    // MARK: - The server

    private func paged(_ time: String, for position: String?, minute: Int) -> String {
        BoardJSON.controller("AB", "PAGED_BACK", page: time, for: position, minute: minute, name: "Avery Bell")
    }

    private func serverHas(_ ab: String, version: Int) {
        server.board = BoardJSON.board(controllers: [ab, bystander], version: version)
    }

    private func serverChangesOnWrite(to ab: String, version: Int) {
        let board = BoardJSON.board(controllers: [ab, bystander], version: version)
        server.onWrite = { [server] in server.board = board }
    }

    private func serverWillPage(_ time: String, for position: String?, version: Int) {
        let ab = paged(time, for: position, minute: version)
        server.write = .http(201, ab)
        serverChangesOnWrite(to: ab, version: version)
    }

    /// Longer than one poll, so that anything the app does by itself has happened.
    private func expectNothingMoreIsSent(line: UInt = #line) {
        let before = server.writes.count
        pause(5)
        XCTAssertEqual(server.writes.count, before, "Sent without a tap", line: line)
    }

    /// The app calls a board old after 10 seconds. It keeps asking until the system suspends it.
    private func waitUntilTheBoardIsOld() {
        var count = server.boardFetches.count
        var since = Date()
        wait("the app to stop asking for the board", timeout: 60) {
            if server.boardFetches.count != count {
                count = server.boardFetches.count
                since = Date()
            }
            return Date().timeIntervalSince(since) > 11
        }
    }

    // MARK: - The screen

    private var row: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "available.AB").firstMatch
    }

    private func openForm(line: UInt = #line) {
        XCTAssertTrue(row.waitForExistence(timeout: 20), "AB is not on the board", line: line)
        let sent = server.writes.count
        pause(0.6) // Right after a form closes, the board takes no taps.
        // On the initials: a tap on the row as a whole goes to its first button, the arrow.
        row.initials("AB").tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10), "The form did not open", line: line)
        XCTAssertEqual(server.writes.count, sent, "Opening the form sent something", line: line)
    }

    private func choose(_ kind: String) {
        app.segmentedControls.buttons[kind].tap()
    }

    private func clockTimeInTitle(line: UInt = #line) throws -> String {
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Page AB at '")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), line: line)
        let time = String(title.label.dropFirst("Page AB at ".count).prefix(5))
        let parts = time.split(separator: ":").compactMap { Int($0) }
        XCTAssertEqual(title.label, "Page AB at \(time) for LC1", line: line)
        XCTAssertEqual(parts.count, 2, line: line)

        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let ahead = (parts[0] * 60 + parts[1] - now.hour! * 60 - now.minute! + 24 * 60) % (24 * 60)
        XCTAssertTrue((29...35).contains(ahead), "\(time) is \(ahead) minutes from now", line: line)
        return time
    }

    private func expectText(_ text: String, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 10), "No \"\(text)\"", line: line)
    }

    private func expectText(containing text: String, line: UInt = #line) {
        let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), "No \"…\(text)…\"", line: line)
    }

    private func waitForRow(toShow texts: [String], notToShow others: [String] = [], line: UInt = #line) {
        XCTAssertTrue(row.waitForExistence(timeout: 10), "AB is not on the board", line: line)
        wait("the row of AB to show \(texts), not \(others)", line: line) {
            let label = spoken(row)
            return texts.allSatisfy(label.contains) && !others.contains(where: label.contains)
        }
    }

    /// What VoiceOver can read in an element, whether its parts are merged or not.
    private func spoken(_ element: XCUIElement) -> String {
        func labels(_ part: XCUIElementSnapshot) -> [String] { [part.label] + part.children.flatMap(labels) }
        return (try? element.snapshot()).map { labels($0).joined(separator: "\n") } ?? ""
    }

    private func wait(
        _ what: String, timeout: TimeInterval = 10, line: UInt = #line, until condition: () -> Bool
    ) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Still waiting for \(what)", line: line) }
            pause(0.2)
        }
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }
}
