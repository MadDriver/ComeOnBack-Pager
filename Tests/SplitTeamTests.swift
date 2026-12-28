//
//  SplitTeamTests.swift
//  ComeOnBackPagerTests
//
//  Splitting a team also takes the trainee off position or cancels their page. The button says
//  so beforehand, a board that is out of date splits nobody, Undo restores all of it or says
//  why not, and nothing is claimed that the server didn't do.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class SplitTeamTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!

    private let team = BoardJSON.team(3, "WM", "HD")
    private let wmOn = BoardJSON.controller("WM", "ON_POSITION", on: "LC2", rev: "wm-on")
    private let hdOn = BoardJSON.controller("HD", "ON_POSITION", on: "LC2", rev: "hd-on")
    private let hdOff = BoardJSON.controller("HD", "AVAILABLE", minute: 30, rev: "hd-off")
    private let wmPaged = BoardJSON.controller("WM", "PAGED_BACK", page: "10:20", for: "LC1", rev: "wm-paged")
    private let hdPaged = BoardJSON.controller("HD", "PAGED_BACK", page: "10:20", for: "LC1", rev: "hd-paged")

    override func setUp() async throws {
        server = StubServer()
        viewModel = PagingViewModel(api: server.makeClient(), now: { localTime(10, 0) }, noticeDelay: 0, undoTime: 600)
    }

    private func board(_ controllers: String..., teams: [String] = []) -> StubResponse {
        BoardJSON.board(controllers: controllers, teams: teams)
    }

    /// The team as a board with these two shows it.
    private func unit(_ wm: String, _ hd: String) async throws -> TeamUnit {
        server.board = board(wm, hd, teams: [team])
        await viewModel.refresh()
        return try XCTUnwrap(viewModel.teamUnits.first)
    }

    private func status(_ initials: String) -> ControllerStatus? {
        viewModel.getController(withInitials: initials)?.status
    }

    private func explanation() throws -> String {
        let failure = try XCTUnwrap(viewModel.failures.first)
        return failure.explanation(viewModel.advice(for: failure))
    }

    // MARK: - What the button says

    func testTheButtonSaysWhatHappensToTheTrainee() async throws {
        let wmFree = BoardJSON.controller("WM", "AVAILABLE", rev: "wm")
        let hdNowhere = BoardJSON.controller("HD", "ON_POSITION", rev: "hd")
        let cases: [(String, String, title: String, spoken: String)] = [
            (wmOn, hdOn, "Split team · HD off LC2", "Split WM and HD. HD goes off LC2."),
            (wmOn, hdNowhere, "Split team · HD off position", "Split WM and HD. HD goes off position."),
            (wmPaged, hdPaged, "Split team · cancel HD's page", "Split WM and HD. Cancels HD's page."),
            (wmFree, hdOff, "Split team", "Split WM and HD"),
            // Only the trainee counts: the instructor stays as they are.
            (wmOn, hdOff, "Split team", "Split WM and HD"),
            (wmPaged, hdOff, "Split team", "Split WM and HD"),
            (wmFree, hdPaged, "Split team · cancel HD's page", "Split WM and HD. Cancels HD's page."),
        ]
        for (wm, hd, title, spoken) in cases {
            let unit = try await unit(wm, hd)
            XCTAssertEqual(unit.splitTitle, title)
            XCTAssertEqual(unit.splitSpoken, spoken)
        }
    }

    func testOnlyAPagedTraineeIsAskedAbout() async throws {
        let paged = try await unit(wmPaged, hdPaged)
        XCTAssertEqual(paged.splitWarning, "Page for HD is cancelled. HD will be Available.")
        let onPosition = try await unit(wmOn, hdOn)
        XCTAssertNil(onPosition.splitWarning)
        let onBreak = try await unit(wmPaged, hdOff)
        XCTAssertNil(onBreak.splitWarning)
    }

    // MARK: - What is sent

    func testASplitCarriesWhatThisBoardShowed() async throws {
        let unit = try await unit(wmOn, hdOn)
        let after = board(wmOn, hdOff)
        server.onWrite = { [server] in server!.board = after }
        let done = await viewModel.perform(.splitTeam(unit))
        XCTAssertTrue(done)
        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/3"])
        XCTAssertEqual(server.writes.last?.body, ["seen": ["people": ["WM": "wm-on", "HD": "hd-on"]]])
    }

    /// Another console paged the trainee, and this one still shows them on LC2.
    func testAnOutdatedBoardSplitsNobodyAndSaysSo() async throws {
        let unit = try await unit(wmOn, hdOn)
        let since = board(wmOn, BoardJSON.controller("HD", "PAGED_BACK", page: "10:20", for: "GC1", minute: 31, rev: "hd-later"),
                          teams: [team])
        server.onWrite = { [server] in server!.board = since }
        server.write = .error(
            409, code: "changed", message: "Changed since your board was last updated: HD. Nothing was done."
        )
        let done = await viewModel.perform(.splitTeam(unit))
        XCTAssertFalse(done)
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertEqual(failure.title, "Not done: split WM and HD")
        XCTAssertEqual(viewModel.advice(for: failure), .boardChanged)
        XCTAssertTrue(try explanation().contains("Changed since your board was last updated: HD. Nothing was done."))
    }

    /// Paged elsewhere, and this board hasn't heard of it: no question came up, so only the
    /// server can notice. The next tap asks.
    func testAPageThatThisBoardDoesNotShowYetIsNotCancelled() async throws {
        let unit = try await unit(BoardJSON.controller("WM", "AVAILABLE", rev: "wm"), hdOff)
        XCTAssertNil(unit.splitWarning)
        let paged = board(wmPaged, hdPaged, teams: [team])
        server.onWrite = { [server] in server!.board = paged }
        server.write = .error(
            409, code: "changed", message: "Changed since your board was last updated: WM, HD. Nothing was done."
        )
        let done = await viewModel.perform(.splitTeam(unit))
        XCTAssertFalse(done)
        XCTAssertEqual(server.writes.last?.body, ["seen": ["people": ["WM": "wm", "HD": "hd-off"]]])
        XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: split WM and HD"])
        XCTAssertEqual(viewModel.teamUnits.first?.splitWarning, "Page for HD is cancelled. HD will be Available.")
    }

    /// The question stayed open while the page was taken away and another one sent.
    func testAYesToAnOlderQuestionSendsNothing() async throws {
        let unit = try await unit(wmPaged, hdPaged)
        server.board = board(
            wmPaged, BoardJSON.controller("HD", "PAGED_BACK", page: "10:40", for: "GC1", minute: 5, rev: "hd-later"), teams: [team]
        )
        await viewModel.refresh()
        let done = await viewModel.perform(.splitTeam(unit))
        XCTAssertFalse(done)
        XCTAssertEqual(server.writes, [])
        XCTAssertEqual(
            try explanation(), "Nothing was sent. HD has since been paged for 10:40 GC1. Check before doing anything more."
        )
    }

    /// The instructor's sign-out ends the team and leaves the trainee on position.
    func testATeamThatEndedOtherwiseIsNotCalledDone() async throws {
        let unit = try await unit(wmOn, hdOn)
        server.board = board(BoardJSON.controller("WM", "NOT_SIGNED_IN", rev: "wm-out"), hdOn)
        await viewModel.refresh()
        let done = await viewModel.perform(.splitTeam(unit))
        XCTAssertFalse(done)
        XCTAssertEqual(server.writes, [])
        XCTAssertEqual(try explanation(), "Nothing was sent. WM has since signed out. Check before doing anything more.")
    }

    // MARK: - Undo

    private let bothAfter = StubResponse.http(200, #"{"message":"Team split.","seen":{"people":{"WM":"wm-on","HD":"hd-off"}}}"#)
    private let teamAgain = StubResponse.http(
        201, #"{"id":9,"ojti":"WM","trainee":"HD","seen":{"people":{"WM":"wm-again","HD":"hd-again"}}}"#
    )
    private let teamNine = BoardJSON.team(9, "WM", "HD")

    /// WM and HD are split on LC2, and the board shows HD available.
    private func splitOnLC2(answer: StubResponse? = nil) async throws {
        let unit = try await unit(wmOn, hdOn)
        let after = board(wmOn, hdOff)
        server.write = answer ?? bothAfter
        server.onWrite = { [server] in server!.board = after }
        await viewModel.perform(.splitTeam(unit))
        await viewModel.refresh()
        XCTAssertEqual(status("HD"), .AVAILABLE)
        server.onWrite = nil
    }

    private func onlyOffer(line: UInt = #line) throws -> UndoOffer {
        XCTAssertEqual(viewModel.undoOffers.count, 1, line: line)
        return try XCTUnwrap(viewModel.undoOffers.first, line: line)
    }

    /// The first write restores team and position together, the second only their time.
    func testUndoRestoresTheTeamThePositionAndTheTime() async throws {
        try await splitOnLC2()
        let offer = try onlyOffer()
        XCTAssertEqual(offer.off.title, "HD is off LC2")
        XCTAssertEqual(offer.action.summary, "Put HD back on LC2 with WM")

        server.write = teamAgain
        let back = board(wmOn, hdOn, teams: [teamNine])
        server.onWrite = { [server] in server!.board = back }
        await viewModel.undo(offer)
        await viewModel.refresh()

        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/3", "POST teams", "POST teams/9/since"])
        XCTAssertEqual(server.writes[1].body, ["ojti": "WM", "trainee": "HD", "seen": ["people": ["WM": "wm-on", "HD": "hd-off"]]])
        XCTAssertEqual(server.writes[2].body, [
            "since": ["HD": "2026-01-01T10:00:00Z"], "seen": ["people": ["WM": "wm-again", "HD": "hd-again"]],
        ])
        XCTAssertEqual(status("HD"), .ON_POSITION)
        XCTAssertEqual(viewModel.teamUnits.map(\.id), [9])
        XCTAssertEqual(viewModel.undoOffers, [])
        XCTAssertEqual(viewModel.failures, [])
        XCTAssertEqual(viewModel.restartedTimes, [])
    }

    func testIfOnlyTheTimeIsLostThatIsSaid() async throws {
        try await splitOnLC2()
        server.write = teamAgain
        let back = board(wmOn, BoardJSON.controller("HD", "ON_POSITION", on: "LC2", minute: 31, rev: "hd-again"), teams: [teamNine])
        server.onWrite = { [server] in
            server!.board = back
            if server!.writes.count == 2 { server!.write = .offline } // the third
        }
        await viewModel.undo(try onlyOffer())
        await viewModel.refresh()
        XCTAssertEqual(server.writes.count, 3)
        XCTAssertEqual(viewModel.failures, [])
        XCTAssertEqual(viewModel.restartedTimes.map(\.title), ["HD is back on LC2"])
        XCTAssertEqual(viewModel.restartedTimes.map(\.detail), ["The time on LC2 started again."])
    }

    /// Above all a page to the instructor: pairing would page the trainee too.
    func testUndoOfASplitNeverOverwritesWhatSomebodyElseDid() async throws {
        let wmOnLC1 = BoardJSON.controller("WM", "ON_POSITION", on: "LC1", minute: 31, rev: "wm-later")
        let wmLater = BoardJSON.controller("WM", "PAGED_BACK", page: "10:20", for: "GC1", minute: 31, rev: "wm-later")
        let hdLater = BoardJSON.controller("HD", "PAGED_BACK", page: "10:20", for: "GC1", minute: 30, rev: "hd-later")
        let cd = BoardJSON.controller("CD", "ON_POSITION", on: "LC2", minute: 31)
        let cases: [(StubResponse, String)] = [
            (board(wmLater, hdOff), "WM has since been paged for 10:20 GC1"),
            (board(wmOnLC1, hdOff), "WM has changed since"),
            (board(BoardJSON.controller("WM", "NOT_SIGNED_IN", rev: "wm-out"), hdOff), "WM has since signed out"),
            (board(wmOn, hdLater), "HD has since been paged for 10:20 GC1"),
            (board(wmOn, BoardJSON.controller("HD", "AVAILABLE", minute: 30, rev: "hd-later")), "HD has changed since"),
            (board(wmOn, hdOff, cd), "CD is on LC2 now"),
            (board(wmOn, hdOff, cd, teams: [BoardJSON.team(9, "WM", "CD")]), "WM is in a team with CD now, CD is on LC2 now"),
        ]
        for (meanwhile, change) in cases {
            try await setUp()
            try await splitOnLC2()
            server.board = meanwhile
            await viewModel.undo(try onlyOffer())
            XCTAssertEqual(server.writes.count, 1, "\(change): something was sent")
            XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: put HD back on LC2 with WM"], change)
            XCTAssertEqual(try explanation(), "Nothing was sent. \(change). Check before doing anything more.")
        }
    }

    /// Changed between the look at the board and the write: the server refuses, and nothing follows.
    func testARefusedPairingEndsTheUndo() async throws {
        try await splitOnLC2()
        server.write = .error(409, code: "changed", message: "Changed since your board was last updated: WM. Nothing was done.")
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/3", "POST teams"])
        XCTAssertEqual(viewModel.failures.map(\.title), ["Not done: put HD back on LC2 with WM"])
        XCTAssertEqual(status("HD"), .AVAILABLE)
    }

    /// Back on the position, but without the team: that isn't what was asked for.
    func testThePositionAloneIsNotCalledUndone() async throws {
        try await splitOnLC2()
        server.write = .offline
        await viewModel.undo(try onlyOffer())
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not be done: put HD back on LC2 with WM"])
        server.board = board(wmOn, hdOn)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures.count, 1)
        server.board = board(wmOn, hdOn, teams: [teamNine])
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures, [])
    }

    func testNoUndoWhereItCouldNotRestoreEverything() async throws {
        // The server didn't say how it left them.
        try await splitOnLC2(answer: .ok)
        XCTAssertEqual(viewModel.undoOffers, [])

        let elsewhere = BoardJSON.controller("WM", "ON_POSITION", on: "LC1", rev: "wm-on")
        for (wm, hd, why) in [
            (wmPaged, hdPaged, "a page would go out again"), (elsewhere, hdOn, "a team is put on one position"),
            (wmPaged, hdOn, "the trainee would be paged"), (wmOn, hdOff, "nobody was moved"),
        ] {
            try await setUp()
            let unit = try await unit(wm, hd)
            let after = board(wm, hdOff)
            server.write = bothAfter
            server.onWrite = { [server] in server!.board = after }
            let done = await viewModel.perform(.splitTeam(unit))
            XCTAssertTrue(done, why)
            XCTAssertEqual(viewModel.undoOffers, [], why)
        }
    }

    // MARK: - No connection

    func testASplitWhoseReplyIsLostIsDoneOnceTheBoardShowsIt() async throws {
        let unit = try await unit(wmPaged, hdPaged)
        server.write = .offline
        let done = await viewModel.perform(.splitTeam(unit))
        XCTAssertFalse(done)
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not be done: split WM and HD"])

        server.board = board(wmPaged, hdOff)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures, [])
    }

    // MARK: - An older server

    /// It sends no `rev`, and leaves the trainee where they are.
    func testNothingIsPromisedOrClaimedWithAnOlderServer() async throws {
        let wm = BoardJSON.controller("WM", "ON_POSITION", on: "LC2"), hd = BoardJSON.controller("HD", "ON_POSITION", on: "LC2")
        let unit = try await unit(wm, hd)
        XCTAssertEqual(unit.splitTitle, "Split team")
        let paged = try await self.unit(
            BoardJSON.controller("WM", "PAGED_BACK", page: "SOON"), BoardJSON.controller("HD", "PAGED_BACK", page: "SOON")
        )
        XCTAssertEqual(paged.splitTitle, "Split team")
        XCTAssertNil(paged.splitWarning)

        for reply in [StubResponse.ok, .offline] {
            _ = try await self.unit(wm, hd)
            let after = board(wm, hd)
            server.write = reply
            server.onWrite = { [server] in server!.board = after }
            let done = await viewModel.perform(.splitTeam(unit))
            XCTAssertTrue(done, "The team has ended, which is all that the button said")
            await viewModel.refresh()
            XCTAssertEqual(server.writes.last?.body, [:])
            XCTAssertEqual(viewModel.failures, [])
            XCTAssertEqual(viewModel.notYetOnBoard, [])
            XCTAssertEqual(viewModel.undoOffers, [])
            XCTAssertEqual(status("HD"), .ON_POSITION, "The board shows them where they are")
            server.onWrite = nil
        }
    }
}
