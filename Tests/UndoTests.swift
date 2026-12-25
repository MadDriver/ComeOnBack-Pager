//
//  UndoTests.swift
//  ComeOnBackPagerTests
//
//  Undo after somebody was taken off position: it puts them back where they were, never over
//  what somebody else did since, and never looks as if it had worked when it hasn't.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class UndoTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!

    private let taOn = BoardJSON.controller("TA", "ON_POSITION", on: "MO1")
    private let taOff = BoardJSON.controller("TA", "AVAILABLE", minute: 30, rev: "ta-off")
    private let wmFree = BoardJSON.controller("WM", "AVAILABLE")

    override func setUp() async throws {
        server = StubServer()
        viewModel = makeViewModel()
    }

    private func makeViewModel(undoTime: TimeInterval = 600) -> PagingViewModel {
        PagingViewModel(api: server.makeClient(), now: { localTime(10, 0) }, undoTime: undoTime)
    }

    private func board(_ controllers: String..., teams: [String] = []) -> StubResponse {
        BoardJSON.board(controllers: controllers, teams: teams)
    }

    /// The next write is accepted, and the server's board is this one from then on.
    private func nextWriteLeads(to board: StubResponse) {
        server.write = .ok
        server.onWrite = { [server] in server!.board = board }
    }

    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "Timed out", line: line)
    }

    private func status(_ initials: String) -> ControllerStatus? {
        viewModel.getController(withInitials: initials)?.status
    }

    /// Taps the row, and waits until the board shows them off position.
    private func takeOff(_ initials: String, leadingTo after: StubResponse) async throws {
        nextWriteLeads(to: after)
        let person = try XCTUnwrap(viewModel.getController(withInitials: initials))
        let done = await viewModel.perform(.moveOffPosition(.controller(person)))
        XCTAssertTrue(done)
        try await waitUntil { status(initials) != .ON_POSITION }
        server.onWrite = nil
    }

    private func takeOffTA() async throws {
        server.board = board(taOn, wmFree)
        await viewModel.refresh()
        try await takeOff("TA", leadingTo: board(taOff, wmFree))
    }

    private func onlyOffer(line: UInt = #line) throws -> UndoOffer {
        XCTAssertEqual(viewModel.undoOffers.count, 1, line: line)
        return try XCTUnwrap(viewModel.undoOffers.first, line: line)
    }

    private func explanation() throws -> String {
        let failure = try XCTUnwrap(viewModel.failures.first)
        return failure.explanation(viewModel.advice(for: failure))
    }

    // MARK: - Putting them back

    func testOneTapTakesThemOffAtOnceAndUndoPutsThemBackWhereTheyWere() async throws {
        try await takeOffTA()
        XCTAssertEqual(server.writes.map(\.line), ["DELETE controllers/TA/position"], "Nothing waits for the five seconds")
        let offer = try onlyOffer()
        XCTAssertEqual(offer.off.title, "TA is off MO1")

        nextWriteLeads(to: board(taOn, wmFree))
        await viewModel.undo(offer)

        XCTAssertEqual(server.writes.last?.line, "POST controllers/TA/position")
        XCTAssertEqual(server.writes.last?.body, [
            "position": "MO1", "seen": ["people": ["TA": "ta-off"]], "since": "2026-01-01T10:00:00Z",
        ])
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(viewModel.failures, [])
        try await waitUntil { status("TA") == .ON_POSITION }
        XCTAssertEqual(viewModel.restartedTimes, [], "The time went on, so nothing is said about it")
    }

    /// An older server ignores `since`.
    func testATimeThatStartedAgainIsSaid() async throws {
        viewModel = makeViewModel(undoTime: 0.5)
        try await takeOffTA()
        nextWriteLeads(to: board(BoardJSON.controller("TA", "ON_POSITION", on: "MO1", minute: 31), wmFree))
        await viewModel.undo(try onlyOffer())
        try await waitUntil { !viewModel.restartedTimes.isEmpty }
        let said = try XCTUnwrap(viewModel.restartedTimes.first)
        XCTAssertEqual(said.title, "TA is back on MO1")
        XCTAssertEqual(said.detail, "The time on MO1 started again.")
        XCTAssertEqual(viewModel.failures, [])
        try await waitUntil { viewModel.restartedTimes.isEmpty }
    }

    /// Nothing is said before the board shows them back, and it is said once.
    func testATimeThatStartedAgainIsSaidAlsoIfTheReplyWasLost() async throws {
        try await takeOffTA()
        server.write = .offline
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(viewModel.failures.count, 1)
        XCTAssertEqual(viewModel.restartedTimes, [])
        server.board = board(BoardJSON.controller("TA", "ON_POSITION", on: "MO1", minute: 31), wmFree)
        await viewModel.refresh()
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures, [])
        XCTAssertEqual(viewModel.restartedTimes.map(\.title), ["TA is back on MO1"])
    }

    func testNothingIsSaidOfTheTimeOnceSomebodyMovedThemElsewhere() async throws {
        try await takeOffTA()
        nextWriteLeads(to: board(BoardJSON.controller("TA", "ON_POSITION", on: "LC2", minute: 32), wmFree))
        await viewModel.undo(try onlyOffer())
        try await waitUntil { status("TA") == .ON_POSITION }
        XCTAssertEqual(viewModel.restartedTimes, [])
    }

    func testTheBoardIsLookedAtRightBeforePuttingThemBack() async throws {
        try await takeOffTA()
        let before = server.requests.count
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(server.requests.dropFirst(before).prefix(2).map(\.line), ["GET ", "POST controllers/TA/position"])
    }

    /// An older server sends no `rev`, and somebody can be on position without a name for it.
    func testWithoutAPositionOrARev() async throws {
        server.board = board(BoardJSON.controller("TA", "ON_POSITION"))
        await viewModel.refresh()
        try await takeOff("TA", leadingTo: board(BoardJSON.controller("TA", "AVAILABLE", minute: 30)))
        let offer = try onlyOffer()
        XCTAssertEqual(offer.off.title, "TA is off position")
        XCTAssertEqual(offer.action.summary, "Put TA back on position")
        await viewModel.undo(offer)
        XCTAssertEqual(server.writes.last?.line, "POST controllers/TA/position")
        XCTAssertEqual(server.writes.last?.body, ["since": "2026-01-01T10:00:00Z"])
    }

    /// They were paired while on position, so each has a time of their own.
    func testATeamGoesBackAsOneWithTheirOwnTimesAndRoles() async throws {
        let team = BoardJSON.team(3, "WM", "HD")
        func pair(_ status: String, on position: String?, minute: Int, hdMinute: Int? = nil) -> [String] {
            [BoardJSON.controller("WM", status, on: position, minute: minute, rev: "WM-\(minute)"),
             BoardJSON.controller("HD", status, on: position, minute: hdMinute ?? minute, rev: "HD-\(minute)")]
        }
        let on = BoardJSON.board(controllers: pair("ON_POSITION", on: "MO1", minute: 0, hdMinute: 12), teams: [team])
        server.board = on
        await viewModel.refresh()
        nextWriteLeads(to: BoardJSON.board(controllers: pair("AVAILABLE", on: nil, minute: 30), teams: [team]))
        await viewModel.perform(.moveOffPosition(.team(try XCTUnwrap(viewModel.teamUnits.first))))
        try await waitUntil { status("WM") == .AVAILABLE }
        let offer = try onlyOffer()
        XCTAssertEqual(offer.off.title, "WM and HD are off MO1")

        nextWriteLeads(to: on)
        await viewModel.undo(offer)

        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/3/position", "POST teams/3/position"])
        XCTAssertEqual(server.writes.last?.body, [
            "position": "MO1", "seen": ["people": ["WM": "WM-30", "HD": "HD-30"]],
            "since": ["WM": "2026-01-01T10:00:00Z", "HD": "2026-01-01T10:12:00Z"],
        ])
        try await waitUntil { status("WM") == .ON_POSITION }
        let unit = try XCTUnwrap(viewModel.teamUnits.first)
        XCTAssertEqual([unit.ojti.initials, unit.trainee.initials], ["WM", "HD"])
        XCTAssertEqual(viewModel.restartedTimes, [])
    }

    func testATeamWhoseTimeStartedAgain() async throws {
        let team = BoardJSON.team(3, "WM", "HD")
        let wm = BoardJSON.controller("WM", "ON_POSITION", on: "MO1")
        let cases = [(0, "The time on MO1 started again for HD."), (31, "The time on MO1 started again.")]
        for (wmMinute, detail) in cases {
            try await setUp()
            server.board = board(wm, BoardJSON.controller("HD", "ON_POSITION", on: "MO1"), teams: [team])
            await viewModel.refresh()
            nextWriteLeads(to: board(
                BoardJSON.controller("WM", "AVAILABLE", minute: 30), BoardJSON.controller("HD", "AVAILABLE", minute: 30),
                teams: [team]
            ))
            await viewModel.perform(.moveOffPosition(.team(try XCTUnwrap(viewModel.teamUnits.first))))
            try await waitUntil { status("WM") == .AVAILABLE }
            nextWriteLeads(to: board(
                BoardJSON.controller("WM", "ON_POSITION", on: "MO1", minute: wmMinute),
                BoardJSON.controller("HD", "ON_POSITION", on: "MO1", minute: 31), teams: [team]
            ))
            await viewModel.undo(try onlyOffer())
            try await waitUntil { !viewModel.restartedTimes.isEmpty }
            XCTAssertEqual(viewModel.restartedTimes.map(\.title), ["WM and HD are back on MO1"])
            XCTAssertEqual(viewModel.restartedTimes.map(\.detail), [detail])
        }
    }

    /// The server puts a team on one position, so Undo could not restore this.
    func testNoUndoForATeamThatWasOnTwoPositions() async throws {
        let team = BoardJSON.team(3, "WM", "HD")
        server.board = board(
            BoardJSON.controller("WM", "ON_POSITION", on: "MO1"), BoardJSON.controller("HD", "ON_POSITION", on: "MO2"), teams: [team]
        )
        await viewModel.refresh()
        await viewModel.perform(.moveOffPosition(.team(try XCTUnwrap(viewModel.teamUnits.first))))
        XCTAssertEqual(viewModel.undoOffers, [])
    }

    func testNoUndoForAMoveThatWasRefused() async throws {
        server.board = board(taOn)
        await viewModel.refresh()
        server.write = .error(409, code: "paged_since", message: "TA has since been paged. Nobody was moved.")
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOffPosition(.controller(ta)))
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(viewModel.failures.count, 1)
    }

    /// Off position all the same, but not by this tap.
    func testNoUndoForSomebodyWhomAnotherConsolePagedFirst() async throws {
        server.board = board(taOn)
        await viewModel.refresh()
        let paged = board(BoardJSON.controller("TA", "PAGED_BACK", page: "10:20", for: "LC2", minute: 31))
        server.onWrite = { [server] in server!.board = paged }
        server.write = .error(409, code: "paged_since", message: "TA has since been paged for LC2. Nobody was moved.")
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOffPosition(.controller(ta)))
        XCTAssertEqual(status("TA"), .PAGED_BACK)
        XCTAssertEqual(viewModel.undoOffers, [])
    }

    // MARK: - A board that was old already when they were taken off

    private let changed = StubResponse.error(
        409, code: "changed", message: "Changed since your board was last updated: TA. Nothing was done."
    )

    /// Another console has moved TA to LC2, and this one still shows MO1.
    func testNobodyIsTakenOffAPositionThatThisBoardDoesNotShow() async throws {
        server.board = board(BoardJSON.controller("TA", "ON_POSITION", on: "MO1", rev: "ta-mo1"))
        await viewModel.refresh()
        let onLC2 = board(BoardJSON.controller("TA", "ON_POSITION", on: "LC2", minute: 31, rev: "ta-lc2"))
        server.onWrite = { [server] in server!.board = onLC2 }
        server.write = changed
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOffPosition(.controller(ta)))

        XCTAssertEqual(server.writes.map(\.line), ["DELETE controllers/TA/position"])
        XCTAssertEqual(server.writes.last?.body, ["seen": ["people": ["TA": "ta-mo1"]]])
        XCTAssertEqual(viewModel.undoOffers, [])
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(failure.title, "Not done: move TA off position")
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
        XCTAssertEqual(status("TA"), .ON_POSITION)
    }

    func testNorIsATeam() async throws {
        let team = BoardJSON.team(3, "WM", "HD")
        func pair(on position: String) -> StubResponse {
            board(BoardJSON.controller("WM", "ON_POSITION", on: position, rev: "wm-\(position)"),
                  BoardJSON.controller("HD", "ON_POSITION", on: position, rev: "hd-\(position)"), teams: [team])
        }
        server.board = pair(on: "MO1")
        await viewModel.refresh()
        let onLC2 = pair(on: "LC2")
        server.onWrite = { [server] in server!.board = onLC2 }
        server.write = changed
        await viewModel.perform(.moveOffPosition(.team(try XCTUnwrap(viewModel.teamUnits.first))))

        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/3/position"])
        XCTAssertEqual(server.writes.last?.body, ["seen": ["people": ["WM": "wm-MO1", "HD": "hd-MO1"]]])
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(viewModel.advice(for: try XCTUnwrap(viewModel.failures.first)), .boardChanged)
    }

    /// Another console moved TA to LC2 and off again. The server then accepts a move off, does
    /// nothing, and leaves TA out of `seen`.
    func testNoUndoForSomebodyWhoWasOffAlready() async throws {
        server.board = board(BoardJSON.controller("TA", "ON_POSITION", on: "MO1", rev: "ta-mo1"))
        await viewModel.refresh()
        nextWriteLeads(to: board(BoardJSON.controller("TA", "AVAILABLE", minute: 31, rev: "ta-later")))
        server.write = .http(200, #"{"seen":{"people":{}}}"#)
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        let done = await viewModel.perform(.moveOffPosition(.controller(ta)))
        XCTAssertTrue(done)
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(viewModel.failures, [])
    }

    func testUndoIsOfferedAlsoIfOnlyTheReplyToTheMoveWasLost() async throws {
        server.board = board(taOn)
        await viewModel.refresh()
        nextWriteLeads(to: board(taOff))
        server.write = .offline
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOffPosition(.controller(ta)))
        XCTAssertEqual(try onlyOffer().off.title, "TA is off MO1")
    }

    // MARK: - Something changed since

    func testUndoNeverOverwritesWhatSomebodyElseDidAndSaysWhat() async throws {
        let wmOn = BoardJSON.controller("WM", "ON_POSITION", on: "MO1", minute: 31)
        let cases: [(StubResponse, String)] = [
            (board(BoardJSON.controller("TA", "PAGED_BACK", page: "10:20", for: "LC2", minute: 31), wmFree),
             "TA has since been paged for 10:20 LC2"),
            (board(BoardJSON.controller("TA", "ON_POSITION", on: "LC2", minute: 31), wmFree),
             "TA has since moved on position LC2"),
            (board(BoardJSON.controller("TA", "NOT_SIGNED_IN"), wmFree), "TA has since signed out"),
            (board(BoardJSON.controller("TA", "AVAILABLE", minute: 31), wmFree), "TA has changed since"),
            (board(taOff, wmOn), "WM is on MO1 now"),
            (board(taOff, wmFree, teams: [BoardJSON.team(3, "WM", "TA")]), "TA is in a team with WM now"),
        ]
        for (meanwhile, change) in cases {
            try await setUp()
            try await takeOffTA()
            // Another console's change: this one has not heard of it yet.
            server.board = meanwhile
            await viewModel.undo(try onlyOffer())

            XCTAssertEqual(server.writes.count, 1, "\(change): something was sent")
            XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: put TA back on MO1"], change)
            XCTAssertEqual(try explanation(), "Nothing was sent. \(change). Check before doing anything more.")
            XCTAssertEqual(viewModel.undoOffers, [], change)
        }
    }

    func testATeamThatWasSplitOrHalfPagedStaysAsItIs() async throws {
        let team = BoardJSON.team(3, "WM", "HD")
        let wmOff = BoardJSON.controller("WM", "AVAILABLE", minute: 30), hdOff = BoardJSON.controller("HD", "AVAILABLE", minute: 30)
        let cases: [(StubResponse, String)] = [
            (board(wmOff, hdOff), "WM and HD are not a team any more"),
            (board(wmOff, BoardJSON.controller("HD", "PAGED_BACK", page: "SOON", minute: 31), teams: [team]),
             "HD has since been paged for SOON"),
        ]
        for (meanwhile, change) in cases {
            try await setUp()
            server.board = board(
                BoardJSON.controller("WM", "ON_POSITION", on: "MO1"), BoardJSON.controller("HD", "ON_POSITION", on: "MO1"),
                teams: [team]
            )
            await viewModel.refresh()
            nextWriteLeads(to: board(wmOff, hdOff, teams: [team]))
            await viewModel.perform(.moveOffPosition(.team(try XCTUnwrap(viewModel.teamUnits.first))))
            try await waitUntil { status("WM") == .AVAILABLE }
            server.onWrite = nil
            server.board = meanwhile
            await viewModel.undo(try onlyOffer())
            XCTAssertEqual(server.writes.count, 1, change)
            XCTAssertEqual(viewModel.failures.first?.change, change)
        }
    }

    /// WM relieved TA and was on MO1 already when TA was taken off: that is how it was.
    func testWhoeverWasOnThePositionBeforeIsNotInTheWay() async throws {
        let wmOn = BoardJSON.controller("WM", "ON_POSITION", on: "MO1")
        server.board = board(taOn, wmOn)
        await viewModel.refresh()
        try await takeOff("TA", leadingTo: board(taOff, wmOn))
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(server.writes.map(\.line), ["DELETE controllers/TA/position", "POST controllers/TA/position"])
    }

    /// Changed between the look at the board and the write: only the server can notice.
    func testARefusalByTheServerIsReported() async throws {
        try await takeOffTA()
        server.write = .error(
            409, code: "changed", message: "Changed since your board was last updated: TA. Nothing was done."
        )
        let paged = board(BoardJSON.controller("TA", "PAGED_BACK", page: "10:20", for: "LC2", minute: 31), wmFree)
        server.onWrite = { [server] in server!.board = paged }
        await viewModel.undo(try onlyOffer())
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(failure.title, "Not done: put TA back on MO1")
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
        XCTAssertEqual(viewModel.undoOffers, [])
    }

    // MARK: - No connection

    func testWithoutAConnectionUndoSaysThatNothingHappenedAndCanBeTriedAgain() async throws {
        try await takeOffTA()
        server.board = .offline
        await viewModel.undo(try onlyOffer())

        XCTAssertEqual(server.writes.count, 1)
        XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: put TA back on MO1"])
        XCTAssertEqual(try explanation(), "No answer from the server, so nothing was sent.")
        XCTAssertEqual(status("TA"), .AVAILABLE, "The board does not show TA back")

        server.board = board(taOff, wmFree)
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
        let done = await viewModel.retry(failure)
        XCTAssertTrue(done)
        XCTAssertEqual(server.writes.last?.line, "POST controllers/TA/position")
    }

    /// The connection went right after the move, so the board still shows TA on position.
    /// That is no sign that Undo has worked, nor that an earlier try went out.
    func testWithoutAConnectionSinceTheMove() async throws {
        server.board = board(taOn)
        await viewModel.refresh()
        nextWriteLeads(to: .offline)
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOffPosition(.controller(ta)))
        XCTAssertEqual(status("TA"), .ON_POSITION)

        await viewModel.undo(try onlyOffer())

        XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: put TA back on MO1"])
        XCTAssertEqual(try explanation(), "No answer from the server, so nothing was sent.")
    }

    /// TA is taken off MO1, the connection goes before the board shows it, and Undo fails.
    private func undoWithoutASingleBoardSince(_ answer: StubResponse, rev: String?) async throws -> ActionFailure {
        server.board = board(BoardJSON.controller("TA", "ON_POSITION", on: "MO1", rev: rev))
        await viewModel.refresh()
        server.board = .offline
        server.write = answer
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOffPosition(.controller(ta)))
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(server.writes.count, 1)
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
        return failure
    }

    /// Meanwhile another console put TA on LC2 and took them off again, so TA is available,
    /// just as after the move.
    func testTryingAgainNeverUndoesATurnThatThisIPadHasNotSeen() async throws {
        let answer = StubResponse.http(200, #"{"seen":{"people":{"TA":"ta-off"}}}"#)
        let failure = try await undoWithoutASingleBoardSince(answer, rev: "ta-mo1")
        server.board = board(BoardJSON.controller("TA", "AVAILABLE", minute: 45, rev: "ta-later"))
        let done = await viewModel.retry(failure)
        XCTAssertFalse(done)
        XCTAssertEqual(server.writes.count, 1, "Something was sent")
        XCTAssertEqual(try explanation(), "Nothing was sent. TA has changed since. Check before doing anything more.")

        // Without such a turn it works, though no board has shown TA off position before.
        try await setUp()
        let second = try await undoWithoutASingleBoardSince(answer, rev: "ta-mo1")
        server.board = board(taOff)
        let undone = await viewModel.retry(second)
        XCTAssertTrue(undone)
        XCTAssertEqual(server.writes.last?.line, "POST controllers/TA/position")
    }

    /// An older server doesn't say how it left TA.
    func testTryingAgainIsRefusedIfNobodyCanTellWhetherSomethingChanged() async throws {
        let failure = try await undoWithoutASingleBoardSince(.ok, rev: nil)
        server.board = board(BoardJSON.controller("TA", "AVAILABLE", minute: 45))
        let done = await viewModel.retry(failure)
        XCTAssertFalse(done)
        XCTAssertEqual(server.writes.count, 1, "Something was sent")
        XCTAssertEqual(
            try explanation(),
            "Nothing was sent. This iPad can't tell whether TA has changed since. Check before doing anything more."
        )
    }

    func testAnUndoWhoseReplyIsLostIsNotCalledDoneNorNotDone() async throws {
        try await takeOffTA()
        server.write = .offline
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not be done: put TA back on MO1"])

        // Once the board shows TA back on MO1, it was done after all.
        server.board = board(taOn, wmFree)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures, [])
    }

    // MARK: - Two of them, and the five seconds

    func testTwoTakenOffQuicklyCanEachBeUndone() async throws {
        let wmOn = BoardJSON.controller("WM", "ON_POSITION", on: "LC2")
        let wmOff = BoardJSON.controller("WM", "AVAILABLE", minute: 31)
        server.board = board(taOn, wmOn)
        await viewModel.refresh()
        try await takeOff("TA", leadingTo: board(taOff, wmOn))
        try await takeOff("WM", leadingTo: board(taOff, wmOff))
        XCTAssertEqual(viewModel.undoOffers.map(\.off.title), ["WM is off LC2", "TA is off MO1"], "The latest first")

        nextWriteLeads(to: board(taOn, wmOff))
        await viewModel.undo(try XCTUnwrap(viewModel.undoOffers.last))
        XCTAssertEqual(server.writes.last?.line, "POST controllers/TA/position")
        XCTAssertEqual(viewModel.undoOffers.map(\.off.title), ["WM is off LC2"])

        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(server.writes.last?.line, "POST controllers/WM/position")
        XCTAssertEqual(server.writes.last?.body["position"] as? String, "LC2")
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(viewModel.failures, [])
    }

    func testTheOfferEndsByItself() async throws {
        viewModel = makeViewModel(undoTime: 0.2)
        try await takeOffTA()
        try await waitUntil { viewModel.undoOffers.isEmpty }
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertEqual(viewModel.failures, [])
    }

    /// The time runs out while the answer is awaited: the notice stays until it is there, and
    /// a second tap sends nothing.
    func testAnUndoUnderWayIsNotCutOff() async throws {
        viewModel = makeViewModel(undoTime: 0.5)
        try await takeOffTA()
        let offer = try onlyOffer()
        let gate = DispatchSemaphore(value: 0)
        server.writeGate = gate
        async let undone: Void = viewModel.undo(offer)
        try await waitUntil { server.writes.count == 2 }
        await viewModel.undo(offer)
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(viewModel.undoOffers.map(\.id), [offer.id])
        XCTAssertTrue(viewModel.isRunning(offer.action))

        server.writeGate = nil
        gate.signal()
        await undone
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(server.writes.count, 2)
    }

    func testMovingThemOnAgainByHandEndsTheOffer() async throws {
        try await takeOffTA()
        let ta = try XCTUnwrap(viewModel.getController(withInitials: "TA"))
        await viewModel.perform(.moveOnPosition(.controller(ta), position: nil))
        XCTAssertEqual(viewModel.undoOffers, [])
    }
}
