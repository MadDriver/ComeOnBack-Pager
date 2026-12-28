//
//  EarlyTapsTests.swift
//  ComeOnBackPagerTests
//
//  A finger already on its way must not hit what has just moved under it: after a banner
//  came or went, after a refresh put another row there, after a failure was dismissed and
//  the next one took its place. And a refresh that moves nothing costs nothing.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

final class EarlyTapsTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func testAScreenIgnoresTapsInItsFirstHalfSecond() {
        let taps = EarlyTaps(shownAt: start)
        XCTAssertTrue(taps.ignores(at: start))
        XCTAssertTrue(taps.ignores(at: start.addingTimeInterval(0.49)))
        XCTAssertFalse(taps.ignores(at: start.addingTimeInterval(0.5)))
    }

    func testAMoveStartsTheHalfSecondAgain() {
        var taps = EarlyTaps(shownAt: start)
        taps.moved(at: start.addingTimeInterval(10))
        XCTAssertTrue(taps.ignores(at: start.addingTimeInterval(10.4)))
        XCTAssertFalse(taps.ignores(at: start.addingTimeInterval(10.5)))

        // A second move while it still waits: half a second from that one.
        taps.moved(at: start.addingTimeInterval(20))
        taps.moved(at: start.addingTimeInterval(20.3))
        XCTAssertTrue(taps.ignores(at: start.addingTimeInterval(20.7)))
        XCTAssertFalse(taps.ignores(at: start.addingTimeInterval(20.8)))
    }

    /// Something that moves five times a second for a minute.
    func testItNeverStaysDeadHoweverOftenThingsMove() {
        var taps = EarlyTaps(shownAt: start)
        var deadFor = 0.0, longest = 0.0, alive = 0
        for step in 0..<6000 {
            let time = start.addingTimeInterval(Double(step) / 100)
            if step % 20 == 0 { taps.moved(at: time) }
            if taps.ignores(at: time) {
                deadFor += 0.01
                longest = max(longest, deadFor)
            } else {
                deadFor = 0
                alive += 1
            }
        }
        XCTAssertLessThanOrEqual(longest, EarlyTaps.longestDead + 0.02)
        XCTAssertGreaterThan(alive, 0)
        // And each move after such a pause is guarded again.
        taps.moved(at: start.addingTimeInterval(100))
        XCTAssertTrue(taps.ignores(at: start.addingTimeInterval(100.4)))
    }
}

/// The view modifier itself, in a window.
@MainActor
final class EarlyTapsOnScreenTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var order = ["SV", "OP"]
        @Published var showsOld = false
        @Published var failures: [CGFloat] = []
        var reports: [Bool] = []
        var heights: [Int] = []
    }

    private struct Rows: View {
        @ObservedObject var model: Model
        @State private var height = 0

        var body: some View {
            VStack(spacing: 0) {
                // Two views side by side, as the banners are.
                Group {
                    if model.showsOld { Color.gray.frame(height: 60) }
                    ForEach(model.failures.indices, id: \.self) { Color.gray.frame(height: model.failures[$0]) }
                }
                .reportingHeight(to: $height)
                Color.clear
                    .ignoresEarlyTaps(restartingOn: [String(height)] + model.order) { model.reports.append($0) }
            }
            .frame(width: 300, height: 400)
            .onChange(of: height) { model.heights.append($0) }
        }
    }

    private var model: Model!
    private var window: AnyObject?

    override func setUp() async throws {
        model = Model()
        window = try Self.show(Rows(model: model))
        try await wait(for: [false], "Dead at first, then it takes taps")
        model.reports = []
    }

    override func tearDown() async throws {
        Self.close(window)
        window = nil
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Until the modifier has reported this, or for five seconds: a test machine can be slow.
    private func wait(for reports: [Bool], _ message: String = "", line: UInt = #line) async throws {
        for _ in 0..<100 where model.reports.count < reports.count { try await pause(0.05) }
        XCTAssertEqual(model.reports, reports, message, line: line)
    }

    private func waitForHeight(_ height: Int, _ message: String = "", line: UInt = #line) async throws {
        for _ in 0..<100 where model.heights.last != height { try await pause(0.05) }
        XCTAssertEqual(model.heights.last, height, message, line: line)
    }

    func testRowsThatChangePlacesAreDeadForHalfASecond() async throws {
        let moved = Date()
        model.order = ["OP"]
        try await wait(for: [true], "SV left and OP is where SV was")
        XCTAssertLessThan(Date().timeIntervalSince(moved), 0.4, "Dead at once, not after the tap has landed")
        try await wait(for: [true, false])
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(moved), EarlyTaps.delay)
    }

    func testARefreshThatMovesNothingChangesNothing() async throws {
        model.order = ["SV", "OP"]
        model.objectWillChange.send()
        try await pause(0.4)
        XCTAssertEqual(model.reports, [])
    }

    func testABannerThatGoesAwayIsNoticedWhileAnotherStays() async throws {
        model.failures = [80]
        try await waitForHeight(80)
        try await wait(for: [true, false])
        model.showsOld = true
        try await waitForHeight(140, "Both parts together")
        try await wait(for: [true, false, true, false])

        model.reports = []
        model.failures = []
        try await waitForHeight(60)
        try await wait(for: [true], "The rows moved up by 80 points")
        try await wait(for: [true, false])

        // One banner in the place and size of another: nothing below has moved.
        model.reports = []
        model.showsOld = false
        model.failures = [60]
        try await pause(0.4)
        XCTAssertEqual(model.reports, [])
    }

    func testRowsTakeTapsAgainWhileTheBoardKeepsChanging() async throws {
        for round in 0..<20 {
            model.order = round.isMultiple(of: 2) ? ["OP", "SV"] : ["SV", "OP"]
            try await pause(0.2)
        }
        XCTAssertTrue(model.reports.dropFirst().contains(false), "Alive in between: \(model.reports)")
    }

    // MARK: - A window

    #if canImport(UIKit)
    private static func show(_ view: some View) throws -> AnyObject {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private static func close(_ window: AnyObject?) {
        (window as? UIWindow)?.isHidden = true
    }
    #else
    private static func show(_ view: some View) throws -> AnyObject {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        return window
    }

    private static func close(_ window: AnyObject?) {
        (window as? NSWindow)?.close()
    }
    #endif
}

/// What the board hands to the guard: it changes exactly when a tap would land on something else.
@MainActor
final class UnderAFingerTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!
    private let clock = MovableClock(localTime(10, 5))

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient(), now: { [clock] in clock.now })
    }

    private func onPosition(_ initials: String, _ position: String, minute: Int = 0) -> String {
        BoardJSON.controller(initials, "ON_POSITION", on: position, minute: minute)
    }

    /// A double tap on SV: the refresh lands between the taps and OP is where SV was.
    func testARefreshThatMovesARowUpChangesTheOrder() async throws {
        server.board = BoardJSON.board(controllers: [onPosition("SV", "FD"), onPosition("OP", "LC1")], version: 1)
        await viewModel.refresh()
        let before = viewModel.boardOrder
        XCTAssertEqual(before, ["single-SV", "single-OP", "available"])

        server.board = BoardJSON.board(
            controllers: [BoardJSON.controller("SV", "AVAILABLE", minute: 5), onPosition("OP", "LC1")], version: 2
        )
        await viewModel.refresh()

        XCTAssertNotEqual(viewModel.boardOrder, before)
        XCTAssertEqual(viewModel.boardOrder, ["single-OP", "available", "single-SV"])
    }

    func testARefreshThatLeavesEveryRowInPlaceDoesNot() async throws {
        server.board = BoardJSON.board(controllers: [onPosition("SV", "FD"), onPosition("OP", "LC1")], version: 1)
        await viewModel.refresh()
        let before = viewModel.boardOrder

        // The same board again, and one where only what a row says has changed.
        await viewModel.refresh()
        XCTAssertEqual(viewModel.boardOrder, before)
        server.board = BoardJSON.board(controllers: [onPosition("SV", "FD"), onPosition("OP", "LC2")], version: 2)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.getController(withInitials: "OP")?.position, "LC2")
        XCTAssertEqual(viewModel.boardOrder, before)
    }

    /// One tap on a team takes somebody off position, so its row must not change places.
    func testTheTeamsKeepTheirOrder() async throws {
        let people = (1...8).flatMap { ["A\($0)", "B\($0)"] }.map { onPosition($0, "LC1") }
        for ids in [[5, 2, 8, 1, 7, 3, 6, 4], [4, 6, 3, 7, 1, 8, 2, 5]] {
            server.board = BoardJSON.board(controllers: people, teams: ids.map { BoardJSON.team($0, "A\($0)", "B\($0)") })
            await viewModel.refresh()
            XCTAssertEqual(viewModel.teamUnits.map(\.id), Array(1...8))
        }
    }

    /// Whatever moves the teams on their screen, also from above, starts the half second again.
    func testAChangeAmongOrAboveTheTeamsIsNoticed() async throws {
        let free = ["EF", "GH"].map { BoardJSON.controller($0, "AVAILABLE") }
        let teamed = ["AB", "CD", "WM", "HD"].map { onPosition($0, "LC1") }
        let both = [BoardJSON.team(3, "AB", "CD"), BoardJSON.team(4, "WM", "HD")]
        func order(_ controllers: [String], _ teams: [String]) async -> [String] {
            server.board = BoardJSON.board(controllers: controllers, teams: teams)
            await viewModel.refresh()
            return viewModel.teamsOrder
        }
        let before = await order(teamed + free, both)
        XCTAssertEqual(before, ["EF", "GH", "teams", "team-3", "team-4"])
        let backwards: [String] = (teamed + free).reversed()
        let sameAgain = await order(backwards, [both[1], both[0]])
        XCTAssertEqual(sameAgain, before)

        let split = await order(teamed + free, [both[1]])
        XCTAssertEqual(split, ["AB", "CD", "EF", "GH", "teams", "team-4"])
        let paired = await order(teamed + free, both + [BoardJSON.team(5, "EF", "GH")])
        XCTAssertEqual(paired, ["teams", "team-3", "team-4", "team-5"])
        let signedOut = await order(teamed + [free[0]], both)
        XCTAssertEqual(signedOut, ["EF", "teams", "team-3", "team-4"])
    }

    /// The trainee has no app: the console marks that half as reached by phone, and the
    /// team is not waiting for a call any more.
    func testATeamMemberWithoutTheAppIsMarkedAsReachedByPhone() async throws {
        func team(reached: Bool) -> StubResponse {
            BoardJSON.board(controllers: [
                BoardJSON.controller("WM", "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: true),
                BoardJSON.controller("HD", "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: reached, hasApp: false),
            ], teams: [BoardJSON.team(3, "WM", "HD")], version: reached ? 2 : 1)
        }
        server.board = team(reached: false)
        await viewModel.refresh()
        let waiting = try XCTUnwrap(viewModel.teamUnits.first)
        XCTAssertEqual(waiting.stillToCall.map(\.initials), ["HD"])
        XCTAssertEqual(waiting.acknowledgement, .nothing)

        server.board = team(reached: true)
        await viewModel.perform(.acknowledge(try XCTUnwrap(waiting.stillToCall.first)))

        XCTAssertEqual(server.writes.map { "\($0.method) \($0.path)" }, ["POST controllers/HD/beback/acknowledge"])
        XCTAssertEqual(viewModel.failures.map(\.title), [])
        await viewModel.refresh()
        let reached = try XCTUnwrap(viewModel.teamUnits.first)
        XCTAssertEqual(reached.stillToCall, [])
        XCTAssertEqual(reached.acknowledgement, .all)
    }

    /// Neither of the team has the app. Once WM is marked as reached, the same button in the
    /// same place is HD's: the second tap of a double tap must not mark HD too.
    func testTheTeamsPhoneButtonChangingHandsChangesTheOrder() async throws {
        func team(reached: [String]) -> StubResponse {
            BoardJSON.board(controllers: ["WM", "HD"].map {
                BoardJSON.controller(
                    $0, "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: reached.contains($0), hasApp: false
                )
            }, teams: [BoardJSON.team(3, "WM", "HD")], version: reached.count + 1)
        }
        server.board = team(reached: [])
        await viewModel.refresh()
        let first = viewModel.boardOrder
        let button = try XCTUnwrap(viewModel.teamUnits.first?.stillToCall.first)
        XCTAssertEqual(button.initials, "WM")

        // The first tap, and the board that answers it.
        server.board = team(reached: ["WM"])
        await viewModel.perform(.acknowledge(button))
        await viewModel.refresh()

        XCTAssertEqual(viewModel.teamUnits.first?.stillToCall.first?.initials, "HD", "The button is HD's now")
        XCTAssertNotEqual(viewModel.boardOrder, first, "Nothing tells the guard that the button changed hands")
        XCTAssertEqual(server.writes.map { "\($0.method) \($0.path)" }, ["POST controllers/WM/beback/acknowledge"])

        // The same board again leaves it alone, and HD can be marked after the wait.
        let second = viewModel.boardOrder
        await viewModel.refresh()
        XCTAssertEqual(viewModel.boardOrder, second)
        server.board = team(reached: ["WM", "HD"])
        await viewModel.perform(.acknowledge(try XCTUnwrap(viewModel.teamUnits.first?.stillToCall.first)))
        XCTAssertEqual(server.writes.last?.path, "controllers/HD/beback/acknowledge")
    }

    /// A double tap on the X of a failure must not dismiss the next one unread.
    func testDismissingAFailureChangesTheBanners() async throws {
        server.board = BoardJSON.board(controllers: [
            BoardJSON.controller("AB", "AVAILABLE"), BoardJSON.controller("CD", "AVAILABLE"),
        ], version: 1)
        await viewModel.refresh()
        server.write = .error(400, code: "bad_request", message: "No.")
        for initials in ["AB", "CD"] {
            let person = try XCTUnwrap(viewModel.getController(withInitials: initials))
            await viewModel.perform(.page(.controller(person), BeBack(timeString: "ASAP", forPosition: "LC1")))
        }
        let both = viewModel.bannersShown(planPrompts: true)
        XCTAssertEqual(both.count, 2)

        await viewModel.refresh()
        XCTAssertEqual(viewModel.bannersShown(planPrompts: true), both, "A refresh alone moves no banner")

        viewModel.dismiss(try XCTUnwrap(viewModel.failures.first))
        let one = viewModel.bannersShown(planPrompts: true)
        XCTAssertEqual(one, [both[1]])
        XCTAssertNotEqual(one, both)
    }

    func testAnOldBoardAndMoreFailuresThanFitAreBannersToo() async throws {
        server.board = BoardJSON.board(controllers: ["AB", "CD", "EF", "GH"].map { BoardJSON.controller($0, "AVAILABLE") }, version: 1)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.bannersShown(planPrompts: true), [])

        server.write = .error(400, code: "bad_request", message: "No.")
        for initials in ["AB", "CD", "EF", "GH"] {
            let person = try XCTUnwrap(viewModel.getController(withInitials: initials))
            await viewModel.perform(.page(.controller(person), BeBack(timeString: "ASAP", forPosition: "LC1")))
        }
        XCTAssertEqual(viewModel.bannersShown(planPrompts: true).last, "more failures")
        XCTAssertEqual(viewModel.bannersShown(planPrompts: true).count, 4)

        server.board = .offline
        clock.now = clock.now.addingTimeInterval(60)
        XCTAssertEqual(viewModel.bannersShown(planPrompts: true).first, "old board")
    }
}

/// The larger board is for a wide screen on which everyone still fits.
final class BoardFitTests: XCTestCase {
    /// The 13 inch iPad's lists, below the top bar.
    private let wide: CGFloat = 1376
    private let high: CGFloat = 955

    func testEightPositionsAndFifteenPeopleAreShownLarger() {
        XCTAssertTrue(BoardFit.showsLarger(width: wide, height: high, onPosition: 6, available: 8))
    }

    func testFifteenPositionsAndTwentyFivePeopleKeepTheUsualSizeSoThatAllFit() {
        XCTAssertFalse(BoardFit.showsLarger(width: wide, height: high, onPosition: 13, available: 12))
        // Either list alone is enough.
        XCTAssertFalse(BoardFit.showsLarger(width: wide, height: high, onPosition: 13, available: 2))
        XCTAssertFalse(BoardFit.showsLarger(width: wide, height: high, onPosition: 2, available: 12))
    }

    func testTheLastRowThatFitsDecides() {
        let row = BoardFit.rowHeight * BoardFit.largerScale + BoardFit.rowGap * 2
        let rows = Int((high - BoardFit.aboveAvailable) / row)
        XCTAssertTrue(BoardFit.showsLarger(width: wide, height: high, onPosition: 0, available: rows))
        XCTAssertFalse(BoardFit.showsLarger(width: wide, height: high, onPosition: 0, available: rows + 1))
        // A banner takes room from the lists.
        XCTAssertFalse(BoardFit.showsLarger(width: wide, height: high - row, onPosition: 0, available: rows))
    }

    func testSmallerIPadsKeepTheUsualSize() {
        XCTAssertFalse(BoardFit.showsLarger(width: 1194, height: 760, onPosition: 1, available: 1))
        XCTAssertFalse(BoardFit.showsLarger(width: 1024, height: 690, onPosition: 1, available: 1))
    }

    /// Nothing but the room and the number of rows decides, so an unchanged board keeps its size.
    func testTheSameBoardInTheSameRoomAlwaysHasTheSameSize() {
        for (onPosition, available) in [(6, 8), (13, 12), (11, 11), (12, 11)] {
            let answers = (0..<5).map { _ in
                BoardFit.showsLarger(width: wide, height: high, onPosition: onPosition, available: available)
            }
            XCTAssertEqual(Set(answers).count, 1)
        }
    }
}
