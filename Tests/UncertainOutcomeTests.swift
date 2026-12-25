//
//  UncertainOutcomeTests.swift
//  ComeOnBackPagerTests
//
//  A write whose reply is lost may have gone through, and the API has no duplicate check:
//  sending it again pages someone twice, or undoes what another console did since.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class UncertainOutcomeTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!
    private var clock: Date!

    private let abAvailable = BoardJSON.controller("AB", "AVAILABLE")
    private let abPaged = BoardJSON.controller("AB", "PAGED_BACK", page: "ASAP", for: "LC2")

    override func setUp() async throws {
        server = StubServer()
        clock = localTime(10, 0)
        viewModel = PagingViewModel(api: server.makeClient(), now: { [unowned self] in clock }, noticeDelay: 0.05)
    }

    private func load(_ controllers: String..., teams: [String] = [], plans: [String] = []) async {
        server.board = BoardJSON.board(controllers: controllers, teams: teams, plans: plans)
        await viewModel.refresh()
    }

    private func pageAB(at time: String = "ASAP") throws -> ConsoleAction {
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        return .page(.controller(ab), BeBack(timeString: time, forPosition: "LC2"))
    }

    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "Timed out", line: line)
    }

    func testLostReplyIsTreatedAsSentWhenTheBoardShowsThePage() async throws {
        await load(abAvailable)
        let action = try pageAB()
        let paged = BoardJSON.board(controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "ASAP", for: "LC2")])
        server.onWrite = { [server] in server!.board = paged }
        server.write = .offline

        let sent = await viewModel.perform(action)

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(server.writes.count, 1)
    }

    // MARK: - A doubt is kept

    /// The page was sent and its reply lost. Whatever the board shows later, nobody knows
    /// that it did not go out, so "Not sent" would be false.
    func testAPageThatMayHaveGoneOutIsNeverCalledNotSent() async throws {
        let changes = [
            "paged for another time": BoardJSON.board(
                controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "10:20", for: "LC2", minute: 4)], version: 3
            ),
            "the page cancelled": BoardJSON.board(controllers: [BoardJSON.controller("AB", "AVAILABLE", minute: 4)], version: 3),
        ]
        for (name, change) in changes {
            server = StubServer()
            viewModel = PagingViewModel(api: server.makeClient(), now: { [unowned self] in clock }, noticeDelay: 0.05)
            server.board = BoardJSON.board(controllers: [abAvailable], version: 1)
            await viewModel.refresh()
            let action = try pageAB(at: "10:10")
            server.write = .offline
            server.onWrite = { [server] in server!.board = .offline }
            _ = await viewModel.perform(action)
            XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page AB at 10:10 for LC2"], name)

            server.onWrite = nil
            server.board = change
            let sentBefore = server.writes.count
            // The banner still offers "Send again": this board has not arrived yet.
            await viewModel.retry(try XCTUnwrap(viewModel.failures.first))

            XCTAssertEqual(server.writes.count, sentBefore, "\(name): nothing is sent over a change")
            let failure = try XCTUnwrap(viewModel.failures.first, name)
            XCTAssertTrue(failure.outcomeUnknown, name)
            XCTAssertEqual(failure.title, "May not have gone out: page AB at 10:10 for LC2", name)
            XCTAssertEqual(viewModel.advice(for: failure), .boardChanged, name)
            XCTAssertTrue(failure.explanation(.boardChanged).contains("first try may have gone through"), name)
        }
    }

    // MARK: - Retry

    func testRetrySendsAgainWhenNothingHasChanged() async throws {
        await load(abAvailable)
        server.write = .offline
        await viewModel.perform(try pageAB())
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
        server.write = .ok

        let sent = await viewModel.retry(failure)

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(server.writes.count, 2)
        XCTAssertEqual(server.writes[0], server.writes[1])
        XCTAssertEqual(
            server.requests.prefix(5).map(\.line),
            ["GET ", "POST controllers/AB/beback", "GET ", "GET ", "POST controllers/AB/beback"],
            "The board is checked before resending"
        )
    }

    func testRetryDoesNotOverwriteAPageSentSince() async throws {
        await load(abAvailable)
        server.write = .offline
        await viewModel.perform(try pageAB())
        server.write = .ok
        server.board = BoardJSON.board(controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "10:30")])

        // Tapped before a poll has shown the change.
        let sent = await viewModel.retry(try XCTUnwrap(viewModel.failures.first))

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1, "The second page would replace 10:30 and alert again")
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
        XCTAssertTrue(failure.explanation(.boardChanged).contains("AB has since been paged for 10:30"))
    }

    func testRetryIsNotOfferedOnceAPollShowsAChange() async throws {
        await load(abAvailable)
        server.write = .offline
        await viewModel.perform(try pageAB())
        await load(BoardJSON.controller("AB", "ON_POSITION", minute: 20))
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
    }

    func testRetryIsNotOfferedOnceTheTimeHasPassed() async throws {
        await load(abAvailable)
        server.write = .offline
        await viewModel.perform(try pageAB(at: "10:10"))
        let failure = try XCTUnwrap(viewModel.failures.first)
        clock = localTime(10, 9)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
        clock = localTime(10, 10)
        XCTAssertEqual(viewModel.advice(for: failure), .timePassed("10:10"))
        // Later the nearest 10:10 is tomorrow's; it must not become current again.
        clock = localTime(23, 0)
        let sent = await viewModel.retry(failure)
        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1)
    }

    func testRetryAcrossMidnight() async throws {
        await load(abAvailable)
        clock = localTime(23, 50)
        server.write = .offline
        await viewModel.perform(try pageAB(at: "00:05"))
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
        clock = localTime(0, 4, dayOffset: 1)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
        clock = localTime(0, 5, dayOffset: 1)
        XCTAssertEqual(viewModel.advice(for: failure), .timePassed("00:05"))
    }

    func testRetryWithoutABoardSendsNothing() async throws {
        await load(abAvailable)
        server.write = .offline
        server.board = .offline
        await viewModel.perform(try pageAB())
        server.write = .ok

        let sent = await viewModel.retry(try XCTUnwrap(viewModel.failures.first))

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertEqual(viewModel.failures.first?.outcomeUnknown, true)
    }

    func testLaterPollClearsAFailureTheBoardShowsAsDoneAndTellsItsScreen() async throws {
        await load(abAvailable)
        server.write = .offline
        server.board = .offline
        let action = try pageAB()
        await viewModel.perform(action)
        XCTAssertEqual(viewModel.failures.count, 1)
        var confirmed: [ConsoleAction] = []
        let subscription = viewModel.confirmations.sink { confirmed.append($0) }

        await load(abPaged)

        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(confirmed, [action])
        subscription.cancel()
    }

    func testPressingPageAgainAfterALostReplyDoesNotPageTwice() async throws {
        await load(abAvailable)
        server.write = .offline
        server.board = .offline
        let action = try pageAB()
        await viewModel.perform(action)
        server.write = .ok
        server.board = BoardJSON.board(controllers: [abPaged])

        let sent = await viewModel.perform(action)

        XCTAssertTrue(sent)
        XCTAssertEqual(server.writes.count, 1)
    }

    func testMessageIsNeverResentFromABanner() async throws {
        await load(abAvailable)
        let message = CannedMessage(id: 9, text: "Call the desk", phoneNumber: nil, sortOrder: 0)
        server.write = .offline
        await viewModel.perform(.sendMessage(message, to: viewModel.signedIn, attempt: UUID()))
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .useMessages)
        await viewModel.retry(failure)
        XCTAssertEqual(server.writes.count, 1)
    }

    // MARK: - Plans

    func testAssignWithALostReplyIsNotReportedAsAConflict() async throws {
        await load(abAvailable, plans: [BoardJSON.plan(7, "LC2", "ASAP")])
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        let action = ConsoleAction.assignPlan(viewModel.plannedPositions[0], to: .controller(ab))
        server.board = BoardJSON.board(
            controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "ASAP", for: "LC2")],
            plans: [BoardJSON.plan(7, "LC2", "ASAP", controller: "AB")]
        )
        server.write = .error(409, code: "already_assigned",
                              message: "Plan 7 is already paged; cancel or overwrite it first.")

        let sent = await viewModel.perform(action)

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testAlreadyAssignedNeverAdvisesCancelling() async throws {
        await load(abAvailable, plans: [BoardJSON.plan(7, "LC2", "ASAP")])
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        server.write = .error(409, code: "already_assigned",
                              message: "Plan 7 is already paged; cancel or overwrite it first.")
        await viewModel.perform(.assignPlan(viewModel.plannedPositions[0], to: .controller(ab)))
        let failure = try XCTUnwrap(viewModel.failures.first)
        for advice in [FailureAdvice.retry, .boardChanged, .timePassed("10:10")] {
            let text = failure.explanation(advice)
            XCTAssertFalse(text.lowercased().contains("cancel"), text)
        }
    }

    func testPlanAssignedToSomeoneElseIsNotTreatedAsSent() async throws {
        await load(abAvailable, plans: [BoardJSON.plan(7, "LC2", "ASAP")])
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        let action = ConsoleAction.assignPlan(viewModel.plannedPositions[0], to: .controller(ab))
        server.board = BoardJSON.board(controllers: [abAvailable], plans: [BoardJSON.plan(7, "LC2", "ASAP", controller: "CD")])
        server.write = .error(409, code: "already_assigned", message: "Plan 7 is already paged; cancel or overwrite it first.")
        let sent = await viewModel.perform(action)
        XCTAssertFalse(sent)
        XCTAssertEqual(viewModel.advice(for: try XCTUnwrap(viewModel.failures.first)), .boardChanged)
    }

    func testPageRetriedFromTheBoardStillAsksAboutTheUnassignedPlan() async throws {
        await load(abAvailable, plans: [BoardJSON.plan(7, "LC2", "ASAP")])
        server.write = .offline
        await viewModel.perform(try pageAB())
        XCTAssertTrue(viewModel.planPrompts.isEmpty)
        server.write = .ok
        server.onWrite = { [server, abPaged] in
            server!.board = BoardJSON.board(controllers: [abPaged], plans: [BoardJSON.plan(7, "LC2", "ASAP")])
        }

        await viewModel.retry(try XCTUnwrap(viewModel.failures.first))
        try await waitUntil { !viewModel.pagedBack.isEmpty }

        let prompt = try XCTUnwrap(viewModel.planPrompts.first)
        XCTAssertEqual(prompt.plan.id, 7)
        guard case .controller(let controller) = prompt.target else { return XCTFail("Expected a controller") }
        await viewModel.resolve(prompt, with: .adoptPlan(prompt.plan, by: controller, page: prompt.page))
        XCTAssertTrue(viewModel.planPrompts.isEmpty)
        XCTAssertEqual(server.writes.last?.body, ["controllerInitials": "AB", "adoptExistingBeBack": true])
    }

    func testPlanPromptGoesAwayWhenThePlanIsFilledElsewhere() async throws {
        await load(abAvailable, plans: [BoardJSON.plan(7, "LC2", "ASAP")])
        await viewModel.perform(try pageAB())
        XCTAssertEqual(viewModel.planPrompts.count, 1)
        await load(abPaged, plans: [BoardJSON.plan(7, "LC2", "ASAP", controller: "CD")])
        XCTAssertTrue(viewModel.planPrompts.isEmpty)
    }

    func testFailedOverwriteIsReported() async throws {
        await load(abAvailable, plans: [BoardJSON.plan(7, "LC2", "10:30")])
        let attempt = UUID(), existing = viewModel.plannedPositions[0]
        func action(overwrite: Bool) -> ConsoleAction {
            .createPlan(position: "LC2", time: "10:40", existing: existing, overwrite: overwrite, attempt: attempt)
        }
        server.write = .error(409, code: "plan_exists", message: "A plan for LC2 already exists (id 7).")
        await viewModel.perform(action(overwrite: false))
        XCTAssertEqual(viewModel.failure(for: action(overwrite: false))?.code, "plan_exists")
        server.write = .http(500, "")
        await viewModel.perform(action(overwrite: true))
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not be done: plan LC2 at 10:40"])
        XCTAssertNil(viewModel.failures.first?.code)
    }

    // MARK: - The board after a write

    func testAcceptedPageIsShownAsSentWhileTheBoardCannotRefresh() async throws {
        await load(abAvailable)
        server.board = .offline
        let action = try pageAB()

        let sent = await viewModel.perform(action)
        try await waitUntil { !viewModel.notYetOnBoard.isEmpty }

        XCTAssertTrue(sent)
        XCTAssertTrue(viewModel.failures.isEmpty)
        XCTAssertEqual(viewModel.notYetOnBoard.map(\.summary), ["Page AB ASAP for LC2"])

        await viewModel.perform(action)
        XCTAssertEqual(server.writes.count, 1, "The row still looks unpaged, but it must not be paged twice")

        await load(abPaged)
        XCTAssertTrue(viewModel.notYetOnBoard.isEmpty)
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testAcceptedWriteDoesNotWaitForTheBoard() async throws {
        await load(abAvailable)
        let gate = DispatchSemaphore(value: 0)
        server.boardGate = gate
        let action = try pageAB()
        let accepted = expectation(description: "accepted")
        Task {
            let sent = await viewModel.perform(action)
            XCTAssertTrue(sent)
            accepted.fulfill()
        }
        await fulfillment(of: [accepted], timeout: 3)
        XCTAssertFalse(viewModel.isRunning(action))
        gate.signal()
    }

    func testBoardFetchedBeforeAWriteCannotReplaceTheOneAfterIt() async throws {
        await load(abAvailable)
        let gate = DispatchSemaphore(value: 0)
        server.boardGate = gate
        let stalePoll = Task { await viewModel.refresh() }
        while server.boardFetches.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        server.boardGate = nil
        server.board = BoardJSON.board(controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "ASAP", for: "LC2")])

        await viewModel.perform(try pageAB())
        while viewModel.pagedBack.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        gate.signal()
        _ = await stalePoll.value

        XCTAssertEqual(viewModel.pagedBack.map(\.initials), ["AB"])
    }

    func testOnePairingDoesNotClearAnothersFailure() async throws {
        await load(abAvailable, BoardJSON.controller("CD", "AVAILABLE"),
                   BoardJSON.controller("EF", "AVAILABLE"), BoardJSON.controller("GH", "AVAILABLE"))
        let people = viewModel.signedIn
        server.write = .error(409, code: "already_teamed", message: "AB is already in a team.")
        await viewModel.perform(.pairTeam(ojti: people[0], trainee: people[1]))
        server.write = .ok
        await viewModel.perform(.pairTeam(ojti: people[2], trainee: people[3]))
        XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: pair AB and CD"])
    }

    func testARefusalOfAnEarlierLoginLeavesTheEnrollmentAlone() async throws {
        let tokens = MemoryTokenStore()
        let store = SessionStore(auth: AuthManager(oauth: HangingRevoke(), store: tokens))
        await store.bootstrap()

        await store.forceLoggedOut(refused: StubTokens.make("earlier"))
        await store.forceLoggedOut(refused: nil)

        XCTAssertEqual(store.session, .loggedIn(facility: "TST"))
        XCTAssertNil(store.loginError)
        XCTAssertNotNil(try tokens.load())
    }

    func testForcedLogoutLeavesTheBoardBeforeTheRevokeReturns() async throws {
        let oauth = HangingRevoke()
        let tokens = MemoryTokenStore()
        let store = SessionStore(auth: AuthManager(oauth: oauth, store: tokens))
        await store.bootstrap()
        XCTAssertEqual(store.session, .loggedIn(facility: "TST"))

        let logout = Task { await store.forceLoggedOut(refused: StubTokens.token) }
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(store.session, .loggedOut)
        XCTAssertNotNil(store.loginError)
        XCTAssertNil(try tokens.load(), "Clearing after the revoke could wipe a new enrollment")
        logout.cancel()
        await logout.value
    }
}

/// A revoke that answers only when its task is cancelled.
private struct HangingRevoke: OAuthTokenClient {
    func exchangeCode(code: String, verifier: String) async throws -> RawTokens { throw OAuthError.network }
    func refresh(refreshToken: String) async throws -> RawTokens { throw OAuthError.network }
    func revoke(refreshToken: String) async throws { try await Task.sleep(nanoseconds: 5_000_000_000) }
}

private final class MemoryTokenStore: TokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: StoredTokens? = StoredTokens(accessToken: StubTokens.token, refreshToken: "r")
    func load() throws -> StoredTokens? { lock.withLock { tokens } }
    func save(_ tokens: StoredTokens) throws { lock.withLock { self.tokens = tokens } }
    func clear() throws { lock.withLock { tokens = nil } }
}
