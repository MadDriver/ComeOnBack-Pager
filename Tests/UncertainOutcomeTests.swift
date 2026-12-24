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

    private let abAvailable = BoardJSON.controller("AB", "AVAILABLE")

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient())
    }

    private func load(_ controllers: String..., teams: [String] = [], plans: [String] = []) async {
        server.board = BoardJSON.board(controllers: controllers, teams: teams, plans: plans)
        await viewModel.refresh()
    }

    private func pageAB() throws -> ConsoleAction {
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        return .page(.controller(ab), BeBack(timeString: "ASAP", forPosition: "LC2"))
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

    func testRetryDoesNotOverwriteAPageSentSince() async throws {
        await load(abAvailable)
        server.write = .offline
        await viewModel.perform(try pageAB())
        server.write = .ok
        server.board = BoardJSON.board(controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "10:30")])

        let failure = try XCTUnwrap(viewModel.failures.first)
        let sent = await viewModel.perform(failure.action)

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1, "The second page would replace 10:30 and alert again")
    }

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
        let detail = try XCTUnwrap(viewModel.failures.first?.detail)
        XCTAssertFalse(detail.lowercased().contains("cancel"), detail)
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
        XCTAssertEqual(viewModel.failures.map(\.title), ["Pair team failed: AB + CD"])
    }

    func testForcedLogoutLeavesTheBoardBeforeTheRevokeReturns() async throws {
        let oauth = HangingRevoke()
        let tokens = MemoryTokenStore()
        let store = SessionStore(auth: AuthManager(oauth: oauth, store: tokens))
        await store.bootstrap()
        XCTAssertEqual(store.session, .loggedIn(facility: "TST"))

        let logout = Task { await store.forceLoggedOut() }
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
