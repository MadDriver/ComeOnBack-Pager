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

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient())
        server.board = BoardJSON.board(
            controllers: [
                BoardJSON.controller("AB", "PAGED_BACK", page: "SOON"), BoardJSON.controller("CD", "AVAILABLE"),
                BoardJSON.controller("EF", "AVAILABLE"), BoardJSON.controller("GH", "AVAILABLE"),
                BoardJSON.controller("TA", "PAGED_BACK", page: "SOON"), BoardJSON.controller("TB", "PAGED_BACK", page: "SOON"),
                BoardJSON.controller("OP", "ON_POSITION"),
                BoardJSON.controller("OA", "ON_POSITION"), BoardJSON.controller("OB", "ON_POSITION"),
                BoardJSON.controller("NS", "NOT_SIGNED_IN"),
            ],
            teams: [BoardJSON.team(3, "TA", "TB"), BoardJSON.team(4, "OA", "OB")],
            plans: [BoardJSON.plan(7, "LC2", "9:40")]
        )
        await viewModel.refresh()
    }

    private func person(_ initials: String) -> Controller { viewModel.getController(withInitials: initials)! }
    private func team(_ id: Int) -> TeamUnit { viewModel.teamUnits.first { $0.id == id }! }
    private var plan: PlannedPosition { viewModel.plannedPositions[0] }

    private func pageCD(at time: String = "10:10", for position: String? = "LC1") -> ConsoleAction {
        .page(.controller(person("CD")), BeBack(timeString: time, forPosition: position))
    }

    // MARK: - A failed page is never shown as sent

    func testFailedPageIsReportedAndLeavesTheBoardUnpaged() async {
        server.write = .http(500, "")

        let sent = await viewModel.perform(pageCD())

        XCTAssertFalse(sent)
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page CD at 10:10 for LC1"])
        XCTAssertEqual(viewModel.failures.first?.reason, "The server reported an error (500).")
        XCTAssertNil(person("CD").beBack)
        XCTAssertFalse(viewModel.isRunning(pageCD()))
    }

    func testLostConnectionSaysTheOutcomeIsUnknown() async {
        server.write = .offline
        await viewModel.perform(pageCD())
        XCTAssertEqual(viewModel.failures.first?.outcomeUnknown, true)
        XCTAssertEqual(
            viewModel.failures.first?.reason, "No answer from the server, so it may or may not have gone through."
        )
    }

    func testServerReasonIsShown() async {
        server.write = .error(409, code: "not_signed_in", message: "CD is not signed in.")
        await viewModel.perform(pageCD())
        XCTAssertEqual(viewModel.failures.first?.reason, "CD is not signed in.")
        XCTAssertEqual(viewModel.failures.first?.outcomeUnknown, false)
    }

    func testSuccessfulPageReportsNothing() async {
        let sent = await viewModel.perform(pageCD())
        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(server.writes.map(\.line), ["POST controllers/CD/beback"])
        XCTAssertEqual(server.writes.first?.body, ["time": "10:10", "forPosition": "LC1"])
    }

    // MARK: - Supersede, dismiss

    func testPageWithNewTimeReplacesTheFailedOne() async {
        server.write = .http(500, "")
        await viewModel.perform(pageCD(at: "ASAP"))
        await viewModel.perform(pageCD(at: "SOON"))
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page CD SOON for LC1"])

        server.write = .ok
        await viewModel.perform(pageCD(at: "ASAP"))
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testFailuresOfDifferentActionsAreAllKept() async {
        server.write = .offline
        await viewModel.perform(pageCD())
        await viewModel.perform(.page(.controller(person("EF")), BeBack(timeString: "ASAP")))
        await viewModel.perform(.acknowledge(person("AB")))
        XCTAssertEqual(
            viewModel.failures.map(\.title),
            ["May not be done: acknowledge for AB", "May not have gone out: page EF ASAP",
             "May not have gone out: page CD at 10:10 for LC1"]
        )

        server.write = .ok
        await viewModel.perform(.acknowledge(person("AB")))
        XCTAssertEqual(viewModel.failures.count, 2, "A success must not hide another action's failure")
    }

    func testDismissRemovesOnlyThatFailure() async throws {
        server.write = .offline
        await viewModel.perform(pageCD())
        await viewModel.perform(.acknowledge(person("AB")))
        viewModel.dismiss(try XCTUnwrap(viewModel.failures.first))
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page CD at 10:10 for LC1"])
    }

    func testDoubleTapSendsOnePage() async {
        let gate = DispatchSemaphore(value: 0)
        server.writeGate = gate
        let action = pageCD()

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

    func testResubmittingOneSignInScreenDoesNotHideAnothersFailure() async {
        let earlier = UUID(), current = UUID()
        server.write = .http(500, "")
        await viewModel.perform(.signIn([person("NS")], attempt: earlier))
        await viewModel.perform(.signIn([person("NS")], attempt: current))
        server.write = .ok
        await viewModel.perform(.signIn([person("NS")], attempt: current))
        XCTAssertEqual(viewModel.failures.map(\.action.id), ["form-\(earlier)"])
    }

    // MARK: - Every write

    func testEveryWriteReachesItsRouteAndReportsItsFailure() async {
        let attempt = UUID()
        let message = CannedMessage(id: 9, text: "Call the desk", phoneNumber: nil, sortOrder: 0)
        let cases: [(ConsoleAction, route: String, title: String)] = [
            (pageCD(for: nil), "POST controllers/CD/beback", "Not sent: page CD at 10:10"),
            (.page(.team(team(3)), BeBack(timeString: "ASAP")), "POST teams/3/beback", "Not sent: page TA instructs TB ASAP"),
            (.cancelPage(.controller(person("AB"))), "DELETE controllers/AB/beback", "Not done: cancel the page to AB"),
            (.cancelPage(.team(team(3))), "DELETE teams/3/beback", "Not done: cancel the page to TA instructs TB"),
            (.acknowledge(person("AB")), "POST controllers/AB/beback/acknowledge", "Not done: acknowledge for AB"),
            (.moveOnPosition(.controller(person("CD")), position: nil), "POST controllers/CD/position",
             "Not done: move CD on position"),
            (.moveOnPosition(.team(team(3)), position: "LC2"), "POST teams/3/position",
             "Not done: move TA instructs TB on position LC2"),
            (.moveOffPosition(.controller(person("OP"))), "DELETE controllers/OP/position",
             "Not done: move OP off position"),
            (.moveOffPosition(.team(team(4))), "DELETE teams/4/position", "Not done: move OA instructs OB off position"),
            (.signIn([person("NS")], attempt: attempt), "POST controllers/signin", "Not done: sign in NS"),
            (.signOut([person("AB"), person("CD")], attempt: attempt), "POST controllers/signout",
             "Not done: sign out AB, CD"),
            (.pairTeam(ojti: person("EF"), trainee: person("GH")), "POST teams", "Not done: pair EF and GH"),
            (.splitTeam(team(3)), "DELETE teams/3", "Not done: split TA and TB"),
            (.createPlan(position: "LC1", time: "9:50", existing: nil, overwrite: false, attempt: attempt),
             "POST positions/planned", "Not done: plan LC1 at 09:50"),
            (.assignPlan(plan, to: .controller(person("CD"))), "POST positions/planned/7/assign",
             "Not sent: page CD at 09:40 for LC2"),
            (.assignPlan(plan, to: .team(team(3))), "POST positions/planned/7/assign",
             "Not sent: page TA instructs TB at 09:40 for LC2"),
            (.adoptPlan(plan, by: person("AB"), page: BeBack(timeString: "SOON")), "POST positions/planned/7/assign",
             "AB was paged, but not linked to the LC2 plan"),
            (.cancelPlan(plan), "DELETE positions/planned/7", "Not done: cancel the plan for LC2 at 09:40"),
            (.sendMessage(message, to: [person("AB"), person("CD")], attempt: attempt), "POST messages/send",
             "Not sent: message \u{201C}Call the desk\u{201D} to AB, CD"),
        ]
        server.write = .error(400, code: "bad_request", message: "No.")

        for (action, route, title) in cases {
            let sent = await viewModel.perform(action)
            XCTAssertFalse(sent, title)
            XCTAssertEqual(server.writes.last?.line, route)
            XCTAssertEqual(viewModel.failures.first?.title, title)
            XCTAssertEqual(viewModel.failures.first?.reason, "No.")
        }
    }

    func testPlanWritesSendDifferentBodies() async {
        let attempt = UUID()
        server.write = .error(400, code: "bad_request", message: "No.")
        await viewModel.perform(.assignPlan(plan, to: .controller(person("CD"))))
        await viewModel.perform(.assignPlan(plan, to: .team(team(3))))
        await viewModel.perform(.adoptPlan(plan, by: person("AB"), page: BeBack(timeString: "SOON")))
        await viewModel.perform(.createPlan(position: "LC2", time: "ASAP", existing: plan, overwrite: true, attempt: attempt))
        XCTAssertEqual(server.writes.map(\.body), [
            ["controllerInitials": "CD"],
            ["teamId": 3],
            ["controllerInitials": "AB", "adoptExistingBeBack": true],
            ["position": "LC2", "time": "ASAP", "overwrite": true],
        ])
    }

    func testMessageOutcomesReachTheScreenThatSentThem() async {
        let attempt = UUID()
        let message = CannedMessage(id: 9, text: "Call the desk", phoneNumber: nil, sortOrder: 0)
        server.write = .http(200, #"{"results":[{"initials":"AB","result":"sent"},{"initials":"CD","result":"no_devices"}]}"#)
        let sent = await viewModel.perform(.sendMessage(message, to: [person("AB"), person("CD")], attempt: attempt))
        XCTAssertTrue(sent)
        XCTAssertEqual(viewModel.messageResults[attempt]?.map(\.delivered), [true, false])
    }

    // MARK: - Losing the session mid-write

    func testRevokedConsoleForcesLogoutAndIsNotReportedAsSent() async {
        let loggedOut = expectation(description: "forced logout")
        viewModel = PagingViewModel(api: server.makeClient(onForceLogout: { loggedOut.fulfill() }))
        await viewModel.refresh()
        server.write = .error(403, code: "missing_role", message: "Console role required.")

        let sent = await viewModel.perform(pageCD())

        XCTAssertFalse(sent)
        await fulfillment(of: [loggedOut], timeout: 5)
    }

    func testExpiredTokenWithNoRefreshReportsWhy() async {
        let auth = StubTokens(refresh: .failed(message: "Unable to connect."))
        viewModel = PagingViewModel(api: server.makeClient(auth: auth))
        await viewModel.refresh()
        server.write = .error(401, code: "token_expired", message: "Expired.")
        await viewModel.perform(pageCD())
        XCTAssertEqual(viewModel.failures.first?.reason, "Unable to connect.")
    }

    func testExpiredTokenIsRefreshedAndThePageSentOnceMore() async {
        let auth = StubTokens(refresh: .refreshed(accessToken: StubTokens.token))
        viewModel = PagingViewModel(api: server.makeClient(auth: auth))
        await viewModel.refresh()
        server.write = .error(401, code: "token_expired", message: "Expired.")
        let sent = await viewModel.perform(pageCD())
        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 2, "One retry after the refresh, then give up")
    }

    func testForcedLogoutExplainsItselfOnTheEnrollmentScreen() async {
        let store = SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        await store.forceLoggedOut(refused: nil)
        XCTAssertEqual(store.session, .loggedOut)
        XCTAssertNotNil(store.loginError)
    }

    func testManualLogoutShowsNoError() async {
        let store = SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        await store.logout()
        XCTAssertNil(store.loginError)
    }
}

struct UnusedOAuth: OAuthTokenClient {
    func exchangeCode(code: String, verifier: String) async throws -> RawTokens { throw OAuthError.network }
    func refresh(refreshToken: String) async throws -> RawTokens { throw OAuthError.network }
    func revoke(refreshToken: String) async throws {}
}

struct EmptyTokenStore: TokenStoring {
    func load() throws -> StoredTokens? { nil }
    func save(_ tokens: StoredTokens) throws {}
    func clear() throws {}
}
