//
//  PageSignTests.swift
//  ComeOnBackPagerTests
//
//  A page that wasn't sent, or may not have gone out, says so on its row and whom to call.
//  And of a team, who has acknowledged the time and who the position.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class PageSignTests: XCTestCase {
    private var server: StubServer!
    private var stage: PictureStage!
    private var viewModel: PagingViewModel!
    private let now = localTime(10, 5)
    /// The server's clock is not this iPad's.
    private let sentAt = "2026-01-15T10:00:00+00:00"
    private let after15Seconds = "Thu, 15 Jan 2026 10:00:15 GMT", after16Seconds = "Thu, 15 Jan 2026 10:00:16 GMT"

    override func setUp() async throws {
        server = StubServer()
        stage = PictureStage(for: self)
        viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
    }

    override func tearDown() async throws { stage.close() }

    private func paged(
        _ result: BoardJSON.Sent.Result?, _ initials: String = "AB", time: Bool = false, position: Bool = false, app: Bool = true
    ) -> String {
        let json = BoardJSON.controller(
            initials, "PAGED_BACK", page: "10:20", for: "LC2", timeAcknowledged: time, positionAcknowledged: position,
            sent: result.map { .init(at: sentAt, result: $0) }
        )
        return app ? json : json.replacingOccurrences(of: #""registered":true"#, with: #""registered":false"#)
    }

    private func notices(_ people: String..., serverTime: String?) async -> [String] {
        server.board = BoardJSON.board(controllers: people, serverTime: serverTime)
        await viewModel.refresh()
        return PageNotice.all(for: viewModel.facility?.allControllers ?? [], serverTime: viewModel.serverTime).map(\.text)
    }

    func testWhatIsSaidAboutAPage() async throws {
        let refused = await notices(paged(.refusedAt), serverTime: after15Seconds)
        XCTAssertEqual(refused, ["Not sent. Call AB."])
        let waiting = await notices(paged(.pending), serverTime: after15Seconds)
        XCTAssertEqual(waiting, [], "The result can still come")
        let missing = await notices(paged(.pending), serverTime: after16Seconds)
        XCTAssertEqual(missing, ["May not have gone out. Call AB."])
        let accepted = await notices(paged(.acceptedAt), serverTime: after16Seconds)
        XCTAssertEqual(accepted, [])
        let timeOnly = await notices(paged(.refusedAt, time: true), serverTime: after16Seconds)
        XCTAssertEqual(timeOnly, ["Not sent. Call AB."], "The new position has not reached them")
        let acknowledged = await notices(paged(.refusedAt, time: true, position: true), serverTime: after16Seconds)
        XCTAssertEqual(acknowledged, [], "They know")
        let noApp = await notices(paged(.refusedAt, app: false), serverTime: after16Seconds)
        XCTAssertEqual(noApp, [], "The crossed phone says it already")
        let both = await notices(paged(.refusedAt, "AB"), paged(.refusedAt, "CD"), paged(.pending, "EF"),
                                 serverTime: after16Seconds)
        XCTAssertEqual(both, ["Not sent. Call AB and CD.", "May not have gone out. Call EF."])
    }

    func testAnOlderServerSaysNothingAboutIt() async throws {
        let withoutPage = await notices(paged(nil), serverTime: after16Seconds)
        XCTAssertEqual(withoutPage, [])
        let withoutTime = await notices(paged(.pending), serverTime: nil)
        XCTAssertEqual(withoutTime, [], "This iPad's own clock may be wrong")
        let unreadable = await notices(
            paged(.refusedAt).replacingOccurrences(of: sentAt, with: "yesterday"), serverTime: after16Seconds
        )
        XCTAssertEqual(unreadable, [])
        XCTAssertNotNil(viewModel.getController(withInitials: "AB"), "They stay on the board")
    }

    /// Nothing on the board changes while the result is missing, so the server answers 304.
    func testTheDoubtBeginsWithoutANewBoard() async throws {
        server.board = BoardJSON.board(controllers: [paged(.pending)], version: 1, serverTime: after15Seconds)
        await viewModel.refresh()
        XCTAssertFalse(viewModel.boardOrder.contains("May not have gone out. Call AB."))
        server.board = .http(304, "", headers: ["Date": after16Seconds])
        await viewModel.refresh()
        XCTAssertTrue(viewModel.boardOrder.contains("May not have gone out. Call AB."), "A tap aimed before must not count")
    }

    // MARK: - On the board

    private func showBoard(_ people: [String], teams: [String] = [], text: DynamicTypeSize = .large) async throws {
        server.board = BoardJSON.board(controllers: people, teams: teams, serverTime: after16Seconds)
        await viewModel.refresh()
        try stage.show(HomeScreen(viewModel: self.viewModel).environmentObject(
            SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        ), text: text)
    }

    func testTheRowSaysWhomToCall() async throws {
        let people = [paged(.refusedAt, "AB"), paged(.pending, "CD"), paged(.acceptedAt, "EF"),
                      paged(.refusedAt, "WM"), paged(.acceptedAt, "HD")]
        for (name, text) in [("page-not-sent", DynamicTypeSize.large), ("page-not-sent-largest-text", .accessibility5)] {
            try await showBoard(people, teams: [BoardJSON.team(3, "WM", "HD")], text: text)
            let spoken = try await stage.spoken()
            for line in ["Not sent. Call AB.", "May not have gone out. Call CD.", "Not sent. Call WM."] {
                XCTAssertTrue(spoken.contains { $0.contains(line) }, "\(line) missing: \(spoken)")
            }
            try await stage.keep(name)
        }
    }

    func testATeamSaysWhoHasAcknowledgedWhichHalf() async throws {
        func spoken(_ wm: (Bool, Bool), _ hd: (Bool, Bool), _ name: String) async throws -> String {
            try await showBoard([paged(nil, "WM", time: wm.0, position: wm.1), paged(nil, "HD", time: hd.0, position: hd.1)],
                          teams: [BoardJSON.team(3, "WM", "HD")])
            try await stage.keep(name)
            let spoken = try await stage.spoken().joined(separator: "; ")
            try await showBoard([paged(nil, "WM", time: wm.0, position: wm.1), paged(nil, "HD", time: hd.0, position: hd.1)],
                          teams: [BoardJSON.team(3, "WM", "HD")], text: .accessibility5)
            try await stage.keep(name + "-largest-text")
            return spoken
        }
        let time = "Time acknowledged by WM only", position = "Position acknowledged by WM only"
        let one = try await spoken((true, true), (false, false), "team-one-acknowledged")
        XCTAssertTrue(one.contains(time) && one.contains(position), one)
        let onlyTime = try await spoken((true, false), (false, false), "team-one-acknowledged-the-time")
        XCTAssertTrue(onlyTime.contains(time) && !onlyTime.contains(position), onlyTime)
        let new = try await spoken((true, true), (true, false), "team-new-position-acknowledged-by-one")
        XCTAssertTrue(new.contains(position) && !new.contains(time), new)
        let both = try await spoken((true, true), (true, true), "team-both-acknowledged")
        XCTAssertFalse(both.contains("only"), both)
    }
}
