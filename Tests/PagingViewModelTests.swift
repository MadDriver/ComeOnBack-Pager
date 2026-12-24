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

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient())
    }

    /// Load a one-area board from controller, team and plan JSON fragments.
    private func load(controllers: [String], teams: [String] = [], plans: [String] = []) async {
        server.board = .http(200, """
            {"name":"Test","areas":[{"name":"A","positions":["LC1","LC2"],
            "controllers":[\(controllers.joined(separator: ","))]}],
            "trainingTeams":[\(teams.joined(separator: ","))],
            "plannedPositions":[\(plans.joined(separator: ","))]}
            """)
        await viewModel.refresh()
    }

    private func controller(_ initials: String, _ status: String, page: String? = nil, at minute: Int = 0) -> String {
        let beBack = page.map { #","beBack":{"time":"\#($0)","acknowledged":false}"# } ?? ""
        let time = String(format: "2026-01-01T10:%02d:00Z", minute)
        return #"{"initials":"\#(initials)","status":"\#(status)","atTime":"\#(time)"\#(beBack)}"#
    }

    private func plan(_ id: Int, _ position: String, _ time: String, status: String = "planned", assignee: String = "") -> String {
        #"{"id":\#(id),"position":"\#(position)","time":"\#(time)","status":"\#(status)"\#(assignee)}"#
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
            plans: [plan(1, "LC1", "9:40"), plan(2, "LC2", "10:30", status: "paged", assignee: #","controllerInitials":"TM""#)]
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
            plan(1, "LC1", "9:40"),
            plan(2, "LC2", "9:50", status: "paged", assignee: #","controllerInitials":"AB""#),
        ])
        XCTAssertEqual(viewModel.matchingUnassignedPlan(forPosition: "lc1")?.id, 1)
        XCTAssertNil(viewModel.matchingUnassignedPlan(forPosition: "LC2"))
        XCTAssertNil(viewModel.matchingUnassignedPlan(forPosition: nil))
    }

    func testMinutePresetsLandOnFiveMinuteMarks() throws {
        for preset in [10, 15, 30, 40] {
            let minute = try XCTUnwrap(viewModel.roundUpToNext5Minutes(minutes: preset))
            XCTAssertEqual(minute % 5, 0)
        }
    }
}
