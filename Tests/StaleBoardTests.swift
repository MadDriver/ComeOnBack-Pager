//
//  StaleBoardTests.swift
//  ComeOnBackPagerTests
//
//  Several consoles share one board. A write based on an older board than the server's must
//  not undo what another console did since.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class StaleBoardTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!
    private var clock: Date!

    private let available = BoardJSON.controller("AB", "AVAILABLE")

    override func setUp() async throws {
        server = StubServer()
        clock = localTime(10, 0)
        viewModel = PagingViewModel(api: server.makeClient(), now: { [unowned self] in clock })
    }

    private func paged(_ time: String, for position: String? = "LC2") -> String {
        BoardJSON.controller("AB", "PAGED_BACK", page: time, for: position)
    }

    /// What the server holds from now on; the app does not know yet.
    private func serverHas(_ controllers: String..., version: Int) {
        server.board = BoardJSON.board(controllers: controllers, version: version)
    }

    private func ab() throws -> Controller {
        try XCTUnwrap(viewModel.getController(withInitials: "AB"))
    }

    private func pageAB(at time: String) throws -> ConsoleAction {
        .page(.controller(try ab()), BeBack(timeString: time, forPosition: "LC2"))
    }

    private func onlyFailure(line: UInt = #line) throws -> ActionFailure {
        XCTAssertEqual(viewModel.failures.count, 1, line: line)
        return try XCTUnwrap(viewModel.failures.first, line: line)
    }

    // MARK: - A lost reply, then someone else's cancel

    func testRetryIsNotOfferedOnceTheBoardHasMovedOn() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.write = .offline
        await viewModel.perform(try pageAB(at: "ASAP"))
        XCTAssertEqual(viewModel.advice(for: try onlyFailure()), .retry)

        // Paged and cancelled since: AB looks exactly as before.
        serverHas(available, version: 3)
        await viewModel.refresh()

        let failure = try onlyFailure()
        XCTAssertEqual(viewModel.advice(for: failure), .mayBeUndone)
        let text = failure.explanation(.mayBeUndone)
        XCTAssertTrue(text.hasSuffix(
            "it may have been cancelled since. Ask AB. If it's still needed, page again."
        ), text)
    }

    func testPagingAgainAfterTheBannerSaidToCheckTakesOnePress() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.write = .offline
        await viewModel.perform(try pageAB(at: "ASAP"))
        server.write = .ok
        serverHas(available, version: 3)
        await viewModel.refresh()

        let sent = await viewModel.perform(try pageAB(at: "ASAP"))

        XCTAssertTrue(sent)
        XCTAssertEqual(server.writes.count, 2)
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testPagingAgainAfterTheBannerStillNoticesANewPage() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.write = .offline
        await viewModel.perform(try pageAB(at: "ASAP"))
        server.write = .ok
        serverHas(available, version: 3)
        await viewModel.refresh()
        let action = try pageAB(at: "ASAP")
        serverHas(paged("10:20"), version: 4)

        let sent = await viewModel.perform(action)

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertEqual(try onlyFailure().change, "AB has since been paged for 10:20 LC2")
    }

    func testRetryTappedBeforeThePollDoesNotUndoACancel() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.write = .offline
        let action = try pageAB(at: "ASAP")
        await viewModel.perform(action)
        server.write = .ok
        serverHas(available, version: 3)

        let sent = await viewModel.retry(try onlyFailure())

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertEqual(viewModel.advice(for: try onlyFailure()), .mayBeUndone)

        let sentOnPurpose = await viewModel.perform(action)
        XCTAssertTrue(sentOnPurpose, "Once told, the person can still page from the form")
        XCTAssertEqual(server.writes.count, 2)
    }

    func testRetrySendsWhileTheBoardHasNotMoved() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.write = .offline
        await viewModel.perform(try pageAB(at: "ASAP"))
        server.write = .ok
        let sent = await viewModel.retry(try onlyFailure())
        XCTAssertTrue(sent)
        XCTAssertEqual(server.writes.count, 2)
    }

    func testARefusedWriteCanBeRetriedAfterOthersHaveMoved() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.write = .error(429, code: "rate_limited", message: "Too many requests.")
        await viewModel.perform(try pageAB(at: "ASAP"))
        serverHas(available, version: 2)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.advice(for: try onlyFailure()), .retry, "It certainly was not applied")
    }

    func testRepeatedPageThatWentThroughIsNotSentAgain() async throws {
        serverHas(paged("10:10"), version: 1)
        await viewModel.refresh()
        let after = BoardJSON.board(controllers: [paged("10:10")], version: 2)
        server.onWrite = { [server] in server!.board = after }
        server.write = .offline

        await viewModel.perform(try pageAB(at: "10:10"))
        let failure = try onlyFailure()
        XCTAssertEqual(viewModel.advice(for: failure), .mayBeUndone)
        await viewModel.retry(failure)

        XCTAssertEqual(server.writes.count, 1)
    }

    // MARK: - Waking up with an old board

    func testAnOldBoardIsCheckedBeforePaging() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        serverHas(paged("10:10"), version: 2)
        clock.addTimeInterval(11)

        let sent = await viewModel.perform(try pageAB(at: "10:20"))

        XCTAssertFalse(sent)
        XCTAssertTrue(server.writes.isEmpty, "It would have replaced 10:10")
        XCTAssertEqual(try ab().beBack?.stringValue, "10:10")
        XCTAssertEqual(viewModel.advice(for: try onlyFailure()), .boardChanged)

        let sentOnPurpose = await viewModel.perform(try pageAB(at: "10:20"))
        XCTAssertTrue(sentOnPurpose)
        XCTAssertEqual(server.writes.count, 1)
    }

    func testAnOldBoardDoesNotStopAPageNobodyElseTouched() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        serverHas(available, BoardJSON.controller("CD", "AVAILABLE"), version: 2)
        clock.addTimeInterval(11)

        let sent = await viewModel.perform(try pageAB(at: "10:20"))

        XCTAssertTrue(sent)
        XCTAssertEqual(server.requests.prefix(3).map(\.line), ["GET ", "GET ", "POST controllers/AB/beback"])
    }

    func testARecentBoardIsNotCheckedFirst() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        clock.addTimeInterval(9)
        await viewModel.perform(try pageAB(at: "10:20"))
        XCTAssertEqual(server.requests.prefix(2).map(\.line), ["GET ", "POST controllers/AB/beback"])
    }

    func testAnOldBoardThatCannotBeRefreshedSendsNothing() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        server.board = .offline
        clock.addTimeInterval(11)

        let sent = await viewModel.perform(try pageAB(at: "10:20"))

        XCTAssertFalse(sent)
        XCTAssertTrue(server.writes.isEmpty)
        let failure = try onlyFailure()
        XCTAssertFalse(failure.outcomeUnknown)
        XCTAssertTrue(failure.reason.contains("nothing was sent"), failure.reason)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
    }

    func testABoardAskedForBeforeSleepingIsOldWhenItArrives() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        let gate = DispatchSemaphore(value: 0)
        server.boardGate = gate
        let fetch = Task { await viewModel.refresh() }
        while server.boardFetches.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        server.boardGate = nil
        clock.addTimeInterval(3600)
        gate.signal()
        _ = await fetch.value
        serverHas(paged("11:10"), version: 2)

        await viewModel.perform(try pageAB(at: "11:20"))

        XCTAssertTrue(server.writes.isEmpty)
    }

    func testRequestsGiveUpAfterTenSeconds() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        await viewModel.perform(try pageAB(at: "ASAP"))
        XCTAssertEqual(server.requests.prefix(2).map(\.timeout), [10, 10])
    }

    // MARK: - A form left open while the board refreshes

    func testAFormOpenedBeforeSomeoneElsePagedSendsNothing() async throws {
        serverHas(available, version: 1)
        await viewModel.refresh()
        let action = try pageAB(at: "10:10")
        serverHas(paged("10:20", for: "LC1"), version: 2)
        await viewModel.refresh()

        let sent = await viewModel.perform(action)

        XCTAssertFalse(sent)
        XCTAssertTrue(server.writes.isEmpty)
        let failure = try onlyFailure()
        XCTAssertEqual(
            failure.explanation(viewModel.advice(for: failure)),
            "Nothing was sent. AB has since been paged for 10:20 LC1. Check before doing anything more."
        )
    }

    func testAFormIsNotHeldBackBecauseOthersChanged() async throws {
        serverHas(available, BoardJSON.controller("CD", "AVAILABLE"), version: 1)
        await viewModel.refresh()
        let action = try pageAB(at: "10:10")
        serverHas(available, BoardJSON.controller("CD", "ON_POSITION", on: "LC1", minute: 5), version: 2)
        await viewModel.refresh()

        let sent = await viewModel.perform(action)

        XCTAssertTrue(sent)
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testATeamFormNoticesAChangeToTheTraineeAlone() async throws {
        let team = BoardJSON.team(3, "AB", "CD")
        func serverHasTrainee(_ trainee: String, version: Int) {
            server.board = BoardJSON.board(controllers: [available, trainee], teams: [team], version: version)
        }
        serverHasTrainee(BoardJSON.controller("CD", "AVAILABLE"), version: 1)
        await viewModel.refresh()
        let opened = try XCTUnwrap(viewModel.facility)
        let live = PageTarget.team(try XCTUnwrap(viewModel.teamUnits.first))
        serverHasTrainee(BoardJSON.controller("CD", "PAGED_BACK", page: "SOON"), version: 2)
        await viewModel.refresh()

        let asOpened = try XCTUnwrap(opened.current(live))
        for action in [ConsoleAction.page(asOpened, BeBack(timeString: "10:20")), .moveOnPosition(asOpened, position: "LC2")] {
            let sent = await viewModel.perform(action)
            XCTAssertFalse(sent)
            XCTAssertEqual(viewModel.failures.first?.change, "CD has since been paged for SOON")
        }
        XCTAssertTrue(server.writes.isEmpty)

        let now = try XCTUnwrap(viewModel.facility?.current(live))
        let sentOnPurpose = await viewModel.perform(.page(now, BeBack(timeString: "10:20")))
        XCTAssertTrue(sentOnPurpose)
        XCTAssertEqual(server.writes.map(\.line), ["POST teams/3/beback"])
    }

    func testFillingAPlanNoticesThatThePersonWasPagedMeanwhile() async throws {
        let plan = BoardJSON.plan(7, "LC2", "10:30")
        server.board = BoardJSON.board(controllers: [available], plans: [plan], version: 1)
        await viewModel.refresh()
        let action = ConsoleAction.assignPlan(viewModel.plannedPositions[0], to: .controller(try ab()))
        server.board = BoardJSON.board(controllers: [paged("10:10", for: "LC1")], plans: [plan], version: 2)
        await viewModel.refresh()

        await viewModel.perform(action)

        XCTAssertTrue(server.writes.isEmpty)
        XCTAssertEqual(try onlyFailure().change, "AB has since been paged for 10:10 LC1")
    }

    func testSigningOutSeveralNoticesAPageForOneOfThem() async throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE")
        for (meanwhile, change) in [
            (paged("10:20", for: "LC1"), "AB has since been paged for 10:20 LC1"),
            (BoardJSON.controller("AB", "ON_POSITION", on: "LC2", minute: 5), "AB has since moved on position LC2"),
        ] {
            try await setUp()
            serverHas(available, cd, version: 1)
            await viewModel.refresh()
            let opened = viewModel.facility
            serverHas(meanwhile, cd, version: 2)
            await viewModel.refresh()
            let attempt = UUID()
            func signOut(opened: Facility?) -> ConsoleAction {
                let roster = viewModel.signedIn
                return .signOut(
                    RosterSelection(["AB", "CD"], in: roster, visible: roster, opened: opened).controllers, attempt: attempt
                )
            }

            let sent = await viewModel.perform(signOut(opened: opened))

            XCTAssertFalse(sent)
            XCTAssertTrue(server.writes.isEmpty, "Not even the one nobody touched")
            let failure = try onlyFailure()
            XCTAssertEqual(
                failure.explanation(viewModel.advice(for: failure)),
                "Nothing was sent. \(change). Check before doing anything more."
            )

            let sentOnPurpose = await viewModel.perform(signOut(opened: viewModel.facility))
            XCTAssertTrue(sentOnPurpose)
            XCTAssertEqual(server.writes.map(\.body), [["initials": ["AB", "CD"]]])
        }
    }

    func testAnAcknowledgementDoesNotHoldAnythingBack() async throws {
        let plan = BoardJSON.plan(7, "LC1", "10:30")
        func serverHasAB(acknowledged: Bool, version: Int) {
            let ab = BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: acknowledged)
            server.board = BoardJSON.board(controllers: [ab], plans: [plan], version: version)
        }
        serverHasAB(acknowledged: false, version: 1)
        await viewModel.refresh()
        let opened = PageTarget.controller(try ab())
        let actions: [ConsoleAction] = [
            try pageAB(at: "10:20"), .cancelPage(opened), .moveOnPosition(opened, position: "LC2"),
            .assignPlan(viewModel.plannedPositions[0], to: opened), .signOut([try ab()], attempt: UUID()),
        ]
        serverHasAB(acknowledged: true, version: 2)
        await viewModel.refresh()

        for action in actions {
            let sent = await viewModel.perform(action)
            XCTAssertTrue(sent, action.summary)
        }
        XCTAssertEqual(server.writes.count, actions.count)
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testANewPlanForATakenPositionStillAsksAboutOverwriting() async throws {
        server.board = BoardJSON.board(controllers: [available], plans: [BoardJSON.plan(7, "LC2", "10:30")], version: 1)
        await viewModel.refresh()
        server.write = .error(409, code: "plan_exists", message: "A plan for LC2 already exists.")
        await viewModel.perform(.createPlan(
            position: "LC2", time: "10:40", existing: viewModel.plannedPositions[0], overwrite: false, attempt: UUID()
        ))
        XCTAssertEqual(server.writes.count, 1)
        let failure = try onlyFailure()
        XCTAssertEqual(failure.code, "plan_exists")
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
    }

    // MARK: - Acknowledging what was on screen

    func testAcknowledgeSaysWhatWasOnScreen() async throws {
        serverHas(paged("9:40"), version: 1)
        await viewModel.refresh()
        await viewModel.perform(.acknowledge(try ab()))
        serverHas(paged("ASAP", for: nil), version: 2)
        await viewModel.refresh()
        await viewModel.perform(.acknowledge(try ab()))
        XCTAssertEqual(server.writes.map(\.body), [["time": "09:40", "forPosition": "LC2"], ["time": "ASAP"]])
    }

    func testAcknowledgingAChangedPageShowsTheNewOne() async throws {
        serverHas(paged("10:10"), version: 1)
        await viewModel.refresh()
        serverHas(paged("10:20"), version: 2)
        server.write = .error(409, code: "recall_changed", message: "The recall is now for 10:20, not 10:10.")

        let acknowledged = await viewModel.perform(.acknowledge(try ab()))

        XCTAssertFalse(acknowledged)
        XCTAssertEqual(try ab().beBack?.stringValue, "10:20")
        let failure = try onlyFailure()
        XCTAssertEqual(failure.reason, "The recall is now for 10:20, not 10:10.")
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)

        server.write = .ok
        await viewModel.perform(.acknowledge(try ab()))
        XCTAssertEqual(server.writes.map { $0.body["time"] as? String }, ["10:10", "10:20"])
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    // MARK: - A team made while the sign-out form is open

    func testSigningOutDoesNotEndATeamNobodyWasShown() async throws {
        let server = StubServer()
        let viewModel = PagingViewModel(api: server.makeClient())
        let two = [BoardJSON.controller("AB", "AVAILABLE"), BoardJSON.controller("CD", "AVAILABLE")]
        server.board = BoardJSON.board(controllers: two)
        await viewModel.refresh()
        let opened = viewModel.facility
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        let cd = try XCTUnwrap(viewModel.getController(withInitials: "CD"))
        server.board = BoardJSON.board(controllers: two, teams: [BoardJSON.team(3, "AB", "CD")])
        await viewModel.refresh()

        let action = ConsoleAction.signOut([ab], attempt: UUID())
        let sent = await viewModel.perform(action, openedOn: opened)
        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes, [])
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(
            failure.explanation(viewModel.advice(for: failure)),
            "Nothing was sent. AB and CD are now a team. Check before doing anything more."
        )

        // The form shows the team by now, so the next tap is a decision.
        let again = await viewModel.perform(action, openedOn: viewModel.facility)
        XCTAssertTrue(again)
        XCTAssertTrue(viewModel.failures.isEmpty)

        // Both leave: nobody is left without their partner.
        let both = await viewModel.perform(.signOut([ab, cd], attempt: UUID()), openedOn: opened)
        XCTAssertTrue(both)
    }

    /// "Send again" on the banner, against a server that compares nothing.
    func testSendingASignOutAgainDoesNotEndATeamNobodyWasShown() async throws {
        for lostAnswer in [true, false] {
            let server = StubServer(), clock = MovableClock(localTime(10, 0))
            let viewModel = PagingViewModel(api: server.makeClient(), now: { clock.now })
            let two = [BoardJSON.controller("AB", "AVAILABLE"), BoardJSON.controller("CD", "AVAILABLE")]
            server.board = BoardJSON.board(controllers: two)
            await viewModel.refresh()
            let opened = viewModel.facility
            let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
            (server.board, server.write) = (.offline, .offline)
            if !lostAnswer { clock.now.addTimeInterval(60) } // an old board is checked first, so nothing goes out
            await viewModel.perform(.signOut([ab], attempt: UUID()), openedOn: opened)
            let before = server.writes.count
            XCTAssertEqual(before, lostAnswer ? 1 : 0)

            server.write = .ok
            server.board = BoardJSON.board(controllers: two, teams: [BoardJSON.team(3, "AB", "CD")])
            let sent = await viewModel.retry(try XCTUnwrap(viewModel.failures.first))

            XCTAssertFalse(sent)
            XCTAssertEqual(server.writes.count, before)
            let failure = try XCTUnwrap(viewModel.failures.first)
            XCTAssertEqual(failure.change, "AB and CD are now a team")
            XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
        }
    }
}
