//
//  SplitButtonTests.swift
//  ComeOnBackPagerTests
//
//  The split button pressed on its screen: a paged trainee is asked about, and only a yes splits.
//  The Teams screen closes after a split, because Undo is on the board underneath.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class SplitButtonTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!
    private var stage: PictureStage!
    private let now = localTime(10, 5)

    /// The Teams screen over the board, as `HomeScreen` shows it.
    private struct TeamsOverTheBoard: View {
        @State private var showsTeams = true

        var body: some View {
            Color.clear.fullScreenCover(isPresented: $showsTeams) { PairTeamView() }
        }
    }

    override func setUp() async throws {
        server = StubServer()
        server.board = Invented.main(at: now)
        viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now }, undoTime: 600)
        stage = PictureStage(for: self)
        await viewModel.refresh()
    }

    override func tearDown() async throws { stage.close() }

    private func waitUntil(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<100 where !condition() { try await Task.sleep(nanoseconds: 50_000_000) }
        return condition()
    }

    private func showTeams() async throws {
        try stage.show(TeamsOverTheBoard().environmentObject(viewModel), on: .largest)
        let shown = try await waitUntil { stage.presented != nil }
        XCTAssertTrue(shown)
        // Nothing takes taps for the first half second.
        try await Task.sleep(nanoseconds: 700_000_000)
    }

    /// The next write ends this team, and the server says how it left the two.
    private func nextWriteSplits(_ id: Int, _ ojti: String, _ trainee: String) {
        guard case .http(let status, let json, _) = server.board else { return XCTFail("unreachable") }
        let team = BoardJSON.team(id, ojti, trainee)
        let after = json.replacingOccurrences(of: team + ",", with: "").replacingOccurrences(of: "," + team, with: "")
        XCTAssertNotEqual(after, json)
        server.write = .http(200, #"{"seen":{"people":{"\#(ojti)":"a","\#(trainee)":"b"}}}"#)
        server.onWrite = { [server] in server!.board = .http(status, after) }
    }

    func testATapDecidesByTheTrainee() throws {
        for (instructor, asks) in [("WM", true), ("MW", false)] {
            let unit = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == instructor })
            var split: [TeamUnit] = []
            let askingAbout = SplitTeamButton.tap(on: unit) { split.append($0) }
            XCTAssertEqual(askingAbout, asks ? unit : nil)
            XCTAssertEqual(split, asks ? [] : [unit])
        }
    }

    func testTeamsClosesAfterASplitSoThatUndoCanBeSeen() async throws {
        try await showTeams()
        nextWriteSplits(4, "MW", "GH")
        try await stage.press("Split MW and GH. GH goes off LC2.")
        let closed = try await waitUntil { stage.presented == nil }
        XCTAssertTrue(closed, "Undo is on the board underneath")
        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/4"])
        XCTAssertEqual(viewModel.undoOffers.map(\.off.title), ["GH is off LC2"])
    }

    func testAPagedTraineeIsSplitOnlyAfterAYes() async throws {
        try await showTeams()
        nextWriteSplits(3, "WM", "HD")
        try await stage.press("Split WM and HD. Cancels HD's page.")
        let asked = try await waitUntil { stage.question != nil }
        XCTAssertTrue(asked, "Nothing asks before a page is cancelled")
        XCTAssertEqual(stage.question?.message, "Page for HD is cancelled. HD will be Available.")
        XCTAssertEqual(server.writes, [], "Split before anybody answered")

        try await stage.answer("Split team")
        let closed = try await waitUntil { stage.presented == nil }
        XCTAssertEqual(server.writes.map(\.line), ["DELETE teams/3"])
        XCTAssertEqual(viewModel.failures.map(\.title), [])
        XCTAssertTrue(closed)
    }

    func testTeamsStaysOpenIfTheSplitFailed() async throws {
        try await showTeams()
        server.write = .error(409, code: "changed", message: "Changed since your board was last updated: GH. Nothing was done.")
        try await stage.press("Split MW and GH. GH goes off LC2.")
        let failed = try await waitUntil { !viewModel.failures.isEmpty }
        XCTAssertTrue(failed)
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertNotNil(stage.presented)
        let text = try await stage.buttons().text
        XCTAssertTrue(text.contains("Not done: split MW and GH"), text)
    }

    /// The reply is lost, and the next board shows that it went through.
    func testTeamsClosesOnceTheBoardShowsTheSplit() async throws {
        try await showTeams()
        server.write = .offline
        try await stage.press("Split MW and GH. GH goes off LC2.")
        let failed = try await waitUntil { !viewModel.failures.isEmpty }
        XCTAssertTrue(failed)
        XCTAssertNotNil(stage.presented)
        guard case .http(let status, let json, _) = server.board else { return XCTFail("unreachable") }
        server.board = .http(status, json
            .replacingOccurrences(of: "," + BoardJSON.team(4, "MW", "GH"), with: "")
            .replacingOccurrences(
                of: Invented.person("GH", "Gideon Harrow", "ON_POSITION", minutes: 25, at: now, on: "LC2"),
                with: Invented.person("GH", "Gideon Harrow", "AVAILABLE", minutes: 0, at: now)
            ))
        await viewModel.refresh()
        XCTAssertEqual(viewModel.failures, [])
        let closed = try await waitUntil { stage.presented == nil }
        XCTAssertTrue(closed)
    }
}
