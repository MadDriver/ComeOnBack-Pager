//
//  SplitTeamTests.swift
//  ComeOnBackPagerTests
//
//  Splitting a team also takes the trainee off position or cancels their page. The button says
//  so beforehand, a board that is out of date splits nobody, and nothing is claimed that the
//  server didn't do.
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
        XCTAssertEqual(viewModel.undoOffers, [], "Undo could restore only one of the two")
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
