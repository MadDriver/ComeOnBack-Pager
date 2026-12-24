//
//  FailureHandlingTests.swift
//  ComeOnBackPagerTests
//
//  A write that fails must be named on screen, must stay until dealt with, must be
//  retryable, and must never leave the board looking as if it had worked.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class FailureHandlingTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!

    private let ab = Controller(initials: "AB", status: .AVAILABLE, registered: true)
    private let cd = Controller(initials: "CD", status: .AVAILABLE)
    private let plan = PlannedPosition(
        id: 7, position: "LC2", time: "9:40", status: "planned", controllerInitials: nil, teamId: nil
    )
    private var team: TeamUnit {
        TeamUnit(team: TrainingTeam(id: 3, ojti: "AB", trainee: "CD"), ojti: ab, trainee: cd)
    }

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient())
    }

    private func pageAB(at time: String = "10:10", for position: String? = "LC2") -> ConsoleAction {
        .page(.controller(ab), BeBack(timeString: time, forPosition: position))
    }

    // MARK: - A failed page is never shown as sent

    func testFailedPageIsReportedAndLeavesTheBoardUnpaged() async {
        server.board = .http(200, #"{"areas":[{"name":"A","controllers":[{"initials":"AB","status":"AVAILABLE"}]}]}"#)
        await viewModel.refresh()
        server.write = .http(500, "")

        let sent = await viewModel.perform(pageAB())

        XCTAssertFalse(sent)
        XCTAssertEqual(viewModel.failures.map(\.title), ["Page failed: AB at 10:10 for LC2"])
        XCTAssertEqual(viewModel.failures.first?.detail, "The server reported an error (500). Try again.")
        XCTAssertNil(viewModel.getController(withInitials: "AB")?.beBack)
        XCTAssertFalse(viewModel.isRunning(pageAB()))
    }

    func testLostConnectionSaysTheOutcomeIsUnknown() async {
        server.write = .offline

        let sent = await viewModel.perform(pageAB())

        XCTAssertFalse(sent)
        XCTAssertEqual(
            viewModel.failures.first?.detail,
            "No answer from the server, so it may not have gone through. Check the board, then try again."
        )
    }

    func testServerReasonIsShown() async {
        server.write = .error(409, code: "not_signed_in", message: "AB is not signed in.")
        await viewModel.perform(pageAB())
        XCTAssertEqual(viewModel.failures.first?.detail, "AB is not signed in.")
    }

    func testSuccessfulPageReportsNothingAndRefetchesTheBoard() async {
        let sent = await viewModel.perform(pageAB())

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(server.requests.map(\.line), ["POST controllers/AB/beback", "GET "])
        XCTAssertEqual(server.writes.first?.body, ["time": "10:10", "forPosition": "LC2"])
    }

    func testAcceptedPageIsNotAFailureWhenOnlyTheRefetchFails() async {
        server.board = .offline

        let sent = await viewModel.perform(pageAB())

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    // MARK: - Retry, supersede, dismiss

    func testRetrySendsTheSamePageAndClearsTheFailure() async throws {
        server.write = .offline
        await viewModel.perform(pageAB())
        let failure = try XCTUnwrap(viewModel.failures.first)
        server.write = .ok

        let sent = await viewModel.perform(failure.action)

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(server.writes.count, 2)
        XCTAssertEqual(server.writes[0], server.writes[1])
    }

    func testFailedRetryKeepsOneFailureWithTheLatestReason() async {
        server.write = .offline
        await viewModel.perform(pageAB())
        server.write = .error(409, code: "not_signed_in", message: "AB is not signed in.")
        await viewModel.perform(pageAB())
        XCTAssertEqual(viewModel.failures.map(\.detail), ["AB is not signed in."])
    }

    func testPageWithNewTimeReplacesTheFailedOne() async {
        server.write = .offline
        await viewModel.perform(pageAB(at: "10:10"))
        await viewModel.perform(pageAB(at: "10:15"))
        XCTAssertEqual(viewModel.failures.map(\.title), ["Page failed: AB at 10:15 for LC2"])

        server.write = .ok
        await viewModel.perform(pageAB(at: "10:20"))
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testFailuresOfDifferentActionsAreAllKept() async {
        server.write = .offline
        await viewModel.perform(pageAB())
        await viewModel.perform(.page(.controller(cd), BeBack(timeString: "ASAP")))
        await viewModel.perform(.acknowledge(ab))
        XCTAssertEqual(
            viewModel.failures.map(\.title),
            ["Acknowledge failed: AB", "Page failed: CD ASAP", "Page failed: AB at 10:10 for LC2"]
        )

        server.write = .ok
        await viewModel.perform(.acknowledge(ab))
        XCTAssertEqual(viewModel.failures.count, 2, "A success must not hide another action's failure")
    }

    func testPollingDoesNotClearAFailure() async {
        server.write = .offline
        await viewModel.perform(pageAB())
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures.count, 1)
    }

    func testDismissRemovesOnlyThatFailure() async throws {
        server.write = .offline
        await viewModel.perform(pageAB())
        await viewModel.perform(.acknowledge(ab))
        viewModel.dismiss(try XCTUnwrap(viewModel.failures.first))
        XCTAssertEqual(viewModel.failures.map(\.title), ["Page failed: AB at 10:10 for LC2"])
    }

    func testDoubleTapSendsOnePage() async {
        let gate = DispatchSemaphore(value: 0)
        server.writeGate = gate
        let action = pageAB()

        async let first = viewModel.perform(action)
        while !viewModel.isRunning(action) { await Task.yield() }
        let second = await viewModel.perform(action)
        gate.signal()
        let sent = await first

        XCTAssertTrue(sent)
        XCTAssertFalse(second)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(server.writes.count, 1)
    }

    // MARK: - Every write

    func testEveryWriteReachesItsRouteAndReportsItsFailure() async {
        let attempt = UUID()
        let cases: [(ConsoleAction, route: String, title: String)] = [
            (pageAB(for: nil), "POST controllers/AB/beback", "Page failed: AB at 10:10"),
            (.page(.team(team), BeBack(timeString: "SOON")), "POST teams/3/beback", "Page failed: AB + CD SOON"),
            (.cancelPage(.controller(ab)), "DELETE controllers/AB/beback", "Cancel page failed: AB"),
            (.cancelPage(.team(team)), "DELETE teams/3/beback", "Cancel page failed: AB + CD"),
            (.acknowledge(cd), "POST controllers/CD/beback/acknowledge", "Acknowledge failed: CD"),
            (.moveOnPosition(.controller(ab), position: nil), "POST controllers/AB/position",
             "Move on position failed: AB"),
            (.moveOnPosition(.team(team), position: "LC2"), "POST teams/3/position",
             "Move on position failed: AB + CD to LC2"),
            (.moveOffPosition(.controller(ab)), "DELETE controllers/AB/position", "Move off position failed: AB"),
            (.moveOffPosition(.team(team)), "DELETE teams/3/position", "Move off position failed: AB + CD"),
            (.signIn([ab, cd], attempt: attempt), "POST controllers/signin", "Sign in failed: AB, CD"),
            (.signOut([ab, cd], attempt: attempt), "POST controllers/signout", "Sign out failed: AB, CD"),
            (.pairTeam(ojti: ab, trainee: cd), "POST teams", "Pair team failed: AB + CD"),
            (.splitTeam(team), "DELETE teams/3", "Split team failed: AB + CD"),
            (.assignPlan(plan, to: .controller(ab)), "POST positions/planned/7/assign",
             "Page failed: AB at 09:40 for LC2"),
            (.assignPlan(plan, to: .team(team)), "POST positions/planned/7/assign",
             "Page failed: AB + CD at 09:40 for LC2"),
            (.adoptPlan(plan, by: ab), "POST positions/planned/7/assign",
             "AB was paged, but not linked to the LC2 plan"),
            (.cancelPlan(plan), "DELETE positions/planned/7", "Cancel plan failed: LC2 at 09:40"),
        ]
        server.write = .http(503, "")

        for (action, route, title) in cases {
            let sent = await viewModel.perform(action)
            XCTAssertFalse(sent, title)
            XCTAssertEqual(server.writes.last?.line, route)
            XCTAssertEqual(viewModel.failures.first?.title, title)
        }
    }

    func testAssigningAndAdoptingAPlanSendDifferentBodies() async {
        await viewModel.perform(.assignPlan(plan, to: .controller(ab)))
        await viewModel.perform(.assignPlan(plan, to: .team(team)))
        await viewModel.perform(.adoptPlan(plan, by: ab))
        XCTAssertEqual(server.writes.map(\.body), [
            ["controllerInitials": "AB"],
            ["teamId": 3],
            ["controllerInitials": "AB", "adoptExistingBeBack": true],
        ])
    }

    func testResubmittingOneSignInScreenDoesNotHideAnothersFailure() async {
        let earlier = UUID(), current = UUID()
        server.write = .offline
        await viewModel.perform(.signIn([ab], attempt: earlier))
        await viewModel.perform(.signIn([ab, cd], attempt: current))
        server.write = .ok
        await viewModel.perform(.signIn([cd], attempt: current))
        XCTAssertEqual(viewModel.failures.map(\.title), ["Sign in failed: AB"])
    }

    // MARK: - Losing the session mid-write

    func testRevokedConsoleForcesLogoutAndIsNotReportedAsSent() async {
        let loggedOut = expectation(description: "forced logout")
        viewModel = PagingViewModel(api: server.makeClient(onForceLogout: { loggedOut.fulfill() }))
        server.write = .error(403, code: "missing_role", message: "Console role required.")

        let sent = await viewModel.perform(pageAB())

        XCTAssertFalse(sent)
        await fulfillment(of: [loggedOut], timeout: 5)
    }

    func testExpiredTokenWithNoRefreshReportsWhy() async {
        let auth = StubTokens(refresh: .failed(message: "Unable to connect."))
        viewModel = PagingViewModel(api: server.makeClient(auth: auth))
        server.write = .error(401, code: "token_expired", message: "Expired.")
        await viewModel.perform(pageAB())
        XCTAssertEqual(viewModel.failures.first?.detail, "Unable to connect.")
    }

    func testExpiredTokenIsRefreshedAndThePageSentOnceMore() async {
        let auth = StubTokens(refresh: .refreshed(accessToken: StubTokens.token))
        viewModel = PagingViewModel(api: server.makeClient(auth: auth))
        server.write = .error(401, code: "token_expired", message: "Expired.")
        let sent = await viewModel.perform(pageAB())
        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 2, "One retry after the refresh, then give up")
    }

    func testForcedLogoutExplainsItselfOnTheEnrollmentScreen() async {
        let store = SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        await store.forceLoggedOut()
        XCTAssertEqual(store.session, .loggedOut)
        XCTAssertNotNil(store.loginError)
    }

    func testManualLogoutShowsNoError() async {
        let store = SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        await store.logout()
        XCTAssertNil(store.loginError)
    }
}

private struct UnusedOAuth: OAuthTokenClient {
    func exchangeCode(code: String, verifier: String) async throws -> RawTokens { throw OAuthError.network }
    func refresh(refreshToken: String) async throws -> RawTokens { throw OAuthError.network }
    func revoke(refreshToken: String) async throws {}
}

private struct EmptyTokenStore: TokenStoring {
    func load() throws -> StoredTokens? { nil }
    func save(_ tokens: StoredTokens) throws {}
    func clear() throws {}
}
