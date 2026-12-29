//
//  BoardSpeechTests.swift
//  ComeOnBackPagerTests
//
//  The board as VoiceOver reads it: every row says all it shows, in words, and its buttons are
//  the row's actions.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class BoardSpeechTests: XCTestCase {
    private var server: StubServer!
    private var stage: PictureStage!
    private var viewModel: PagingViewModel!

    override func setUp() async throws {
        let now = localTime(10, 5)
        server = StubServer()
        server.board = Invented.main(at: now)
        stage = PictureStage(for: self)
        viewModel = PagingViewModel(api: server.makeClient(), now: { now })
        await viewModel.refresh()
        try stage.show(HomeScreen(viewModel: self.viewModel).environmentObject(
            SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        ))
        _ = try await stage.picture()
    }

    override func tearDown() async throws { stage.close() }

    func testEveryRowSaysAllItShows() async throws {
        let spoken = try await stage.spoken()
        let first = try XCTUnwrap(spoken.firstIndex { $0.hasPrefix("SV") }, "\(spoken)")
        XCTAssertEqual(Array(spoken[first...]), [
            "SV, Soren Vance-Whitlock, on position FD for 2h 10m",
            "OP, Odell Prewitt, on position LC1 for 1h 04m",
            "RT, Rhea Tolland, on position GC1 for 47m",
            "KE, Kit Ellery, on position CD for 31m",
            "MW instructs GH, on position LC2 for 25m",
            "JN, Juno Nettle, on position DR1 for 12m",
            "QU, Quill Underhay, no app, paged for ASAP FD, Not acknowledged",
            "AB, Alexandria Bartholomew-Kensington, paged for 10:00 LC2, Plan LC2, Not acknowledged",
            "EF, Emery Fallon, paged for 10:15 GC1, Acknowledged",
            "IJ, Ines Jarrow, paged for 10:20 DR2, Time acknowledged, position new and not acknowledged",
            "WM instructs HD, no app, paged for 10:20 LC1, Not acknowledged",
            "Plan GC2 for 10:30, nobody assigned",
            "CD, Cass Dorran, on break 20m",
            "YZ, Yael Zeller, no app, on break 6m",
        ])
    }

    private func row(_ initials: String) throws -> NSObject {
        let window = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        )
        return try XCTUnwrap(ScreenReading.elements(in: window).first { $0.accessibilityLabel?.hasPrefix(initials) == true })
    }

    func testTheButtonsOfARowAreItsActions() async throws {
        _ = try await stage.spoken()
        func actions(_ initials: String) throws -> [String] { (try row(initials).accessibilityCustomActions ?? []).map(\.name) }
        XCTAssertEqual(try actions("AB,"), ["Move AB on position"])
        XCTAssertEqual(Set(try actions("QU,")), ["Move QU on position", "Acknowledge for QU, reached by phone"])
        XCTAssertEqual(try actions("WM "), ["Acknowledge for HD, reached by phone"])

        let acknowledge = try XCTUnwrap(try row("WM ").accessibilityCustomActions?.first)
        _ = acknowledge.actionHandler?(acknowledge)
        for _ in 0..<100 where server.writes.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(server.writes.map(\.line), ["POST controllers/HD/beback/acknowledge"])
    }

    func testARowStillOpensItsForm() async throws {
        try await stage.press("CD, Cass Dorran, on break 20m")
        for _ in 0..<100 {
            if try await stage.spoken().contains("Close") { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("No form: \(try await stage.spoken())")
    }
}
