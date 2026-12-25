//
//  PagingViewModelTests.swift
//  ComeOnBackPagerTests
//
//  The poll (200 / 304 / failure / terminal) and the board lists derived from a payload.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class PagingViewModelTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!
    private var clock = localTime(9, 30)

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient(), now: { [unowned self] in clock })
    }

    private func load(controllers: [String], teams: [String] = [], plans: [String] = []) async {
        server.board = BoardJSON.board(controllers: controllers, teams: teams, plans: plans)
        await viewModel.refresh()
    }

    private func controller(_ initials: String, _ status: String, page: String? = nil, at minute: Int = 0) -> String {
        BoardJSON.controller(initials, status, page: page, minute: minute)
    }

    // MARK: - Poll

    func testUnchangedBoardIsKeptAndAskedForByETag() async {
        server.board = .http(200, #"{"name":"Test","areas":[]}"#, headers: ["Etag": "\"v1\""])
        await viewModel.refresh()
        server.board = .http(304, "")
        await viewModel.refresh()

        XCTAssertEqual(viewModel.facility?.name, "Test")
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(server.boardFetches.map(\.ifNoneMatch), [nil, "\"v1\""])
    }

    func testLostConnectionKeepsTheLastBoardAndSaysSoUntilItRecovers() async {
        await load(controllers: [controller("AB", "AVAILABLE")])
        let good = server.board
        server.board = .offline
        await viewModel.refresh()
        XCTAssertEqual(viewModel.signedIn.map(\.initials), ["AB"])
        XCTAssertNotNil(viewModel.errorMessage)

        server.board = good
        await viewModel.refresh()
        XCTAssertNil(viewModel.errorMessage)
    }

    func testPollStopsWhenTheConsoleIsRevoked() async {
        server.board = .error(403, code: "missing_role", message: "Console role required.")
        await viewModel.poll()
        XCTAssertEqual(server.boardFetches.count, 1)
        XCTAssertNil(viewModel.errorMessage)
    }

    // MARK: - Derived lists

    func testSignedInListsIgnoreUnknownStatuses() async {
        await load(controllers: [
            controller("AB", "AVAILABLE"), controller("CD", "ON_POSITION"),
            controller("EF", "NOT_SIGNED_IN"), controller("GH", "SOMETHING_NEW"),
        ])
        XCTAssertEqual(viewModel.signedIn.map(\.initials), ["AB", "CD"])
        XCTAssertEqual(viewModel.notSignedIn.map(\.initials), ["EF"])
        XCTAssertEqual(viewModel.onPosition.map(\.initials), ["CD"])
    }

    func testMalformedControllerDoesNotWipeTheBoard() async {
        await load(controllers: [#"{"status":"AVAILABLE"}"#, controller("AB", "AVAILABLE")])
        XCTAssertEqual(viewModel.signedIn.map(\.initials), ["AB"])
    }

    func testAvailableSideQueuesPagesAndHolesThenAvailableBySignOnTime() async {
        await load(
            controllers: [
                controller("LT", "AVAILABLE", at: 30), controller("ER", "AVAILABLE", at: 5),
                controller("TM", "PAGED_BACK", page: "10:30"), controller("SN", "PAGED_BACK", page: "SOON"),
                controller("AS", "PAGED_BACK", page: "ASAP"), controller("OP", "ON_POSITION"),
            ],
            plans: [BoardJSON.plan(1, "LC1", "9:40"), BoardJSON.plan(2, "LC2", "10:30", controller: "TM")]
        )
        XCTAssertEqual(
            viewModel.availableItems.map(\.id),
            ["single-AS", "single-SN", "hole-1", "single-TM", "single-ER", "single-LT"]
        )
        guard case .single(_, let assigned) = viewModel.availableItems[3] else { return XCTFail("Expected TM") }
        XCTAssertEqual(assigned?.position, "LC2")
    }

    func testTeamIsOneRowOnlyWhileItsMembersMoveTogether() async {
        let team = [#"{"id":3,"ojti":"AB","trainee":"CD"}"#]
        await load(controllers: [controller("AB", "AVAILABLE"), controller("CD", "AVAILABLE")], teams: team)
        XCTAssertEqual(viewModel.availableItems.map(\.id), ["team-3"])

        await load(controllers: [controller("AB", "ON_POSITION"), controller("CD", "ON_POSITION")], teams: team)
        XCTAssertEqual(viewModel.onPositionItems.map(\.id), ["team-3"])
        XCTAssertTrue(viewModel.availableItems.isEmpty)

        await load(controllers: [controller("AB", "ON_POSITION"), controller("CD", "AVAILABLE")], teams: team)
        XCTAssertEqual(viewModel.onPositionItems.map(\.id), ["single-AB"])
        XCTAssertEqual(viewModel.availableItems.map(\.id), ["single-CD"])
    }

    func testOnlyAnUnassignedPlanMatchesADirectPage() async {
        await load(controllers: [], plans: [
            BoardJSON.plan(1, "LC1", "9:40"),
            BoardJSON.plan(2, "LC2", "9:50", controller: "AB"),
        ])
        XCTAssertEqual(viewModel.matchingUnassignedPlan(forPosition: "lc1")?.id, 1)
        XCTAssertNil(viewModel.matchingUnassignedPlan(forPosition: "LC2"))
        XCTAssertNil(viewModel.matchingUnassignedPlan(forPosition: nil))
    }

    func testQueueStaysInOrderAcrossMidnight() async {
        clock = localTime(23, 50)
        await load(
            controllers: [controller("LT", "PAGED_BACK", page: "00:05"), controller("ER", "PAGED_BACK", page: "23:55")],
            plans: [BoardJSON.plan(1, "LC1", "0:00")]
        )
        XCTAssertEqual(viewModel.availableItems.map(\.id), ["single-ER", "hole-1", "single-LT"])
        XCTAssertEqual(viewModel.pagedBack.map(\.initials), ["ER", "LT"])

        clock = localTime(0, 2)
        XCTAssertEqual(viewModel.availableItems.map(\.id), ["single-ER", "hole-1", "single-LT"])
    }

    func testTimesMoreThanTwelveHoursAwayBelongToTheNeighbouringDay() throws {
        let night = localTime(23, 50), morning = localTime(0, 5), noon = localTime(12, 0)
        func minutesAway(_ time: String, from now: Date) throws -> Double {
            FacilityClock().moment(of: try BasicTime(time), near: now).timeIntervalSince(now) / 60
        }
        XCTAssertEqual(try minutesAway("00:05", from: night), 15)
        XCTAssertEqual(try minutesAway("23:40", from: night), -10)
        XCTAssertEqual(try minutesAway("23:55", from: morning), -10)
        XCTAssertEqual(try minutesAway("00:15", from: morning), 10)
        XCTAssertEqual(try minutesAway("00:00", from: noon), -720)
        XCTAssertEqual(try minutesAway("23:59", from: noon), 719)
        XCTAssertEqual(FacilityClock().moment(of: try BasicTime("00:05"), near: night), localTime(0, 5, dayOffset: 1))
        XCTAssertEqual(FacilityClock().moment(of: try BasicTime("23:55"), near: morning), localTime(23, 55, dayOffset: -1))
    }

    func testSelectionHiddenByAFilterIsStillSentAndCounted() async {
        await load(controllers: ["AB", "CD", "EF"].map { controller($0, "NOT_SIGNED_IN") })
        let roster = viewModel.notSignedIn
        let selection = RosterSelection(["AB", "EF", "ZZ"], in: roster, visible: roster.filter { $0.initials == "EF" })
        XCTAssertEqual(selection.controllers.map(\.initials), ["AB", "EF"])
        XCTAssertEqual(selection.buttonTitle("Sign in"), "Sign in 2 (1 hidden)")
        XCTAssertEqual(RosterSelection(["AB"], in: roster, visible: roster).buttonTitle("Sign in"), "Sign in 1")
        XCTAssertEqual(RosterSelection([], in: roster, visible: roster).buttonTitle("Sign in"), "Sign in")
    }

    func testMinutePresetsLandOnFiveMinuteMarks() {
        for preset in [10, 15, 30, 40] {
            let pick = viewModel.clock.pick(minutesAhead: preset, now: Date())
            XCTAssertEqual(pick.time.minutes % 5, 0)
        }
    }
}
