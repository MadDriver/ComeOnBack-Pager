//
//  BoardRenderingTests.swift
//  ComeOnBackPagerTests
//
//  Draws real screens on the smallest supported iPad (1024×768 points) and reads the
//  initials and times back out of the picture. The pictures are attached to the test
//  result, and CI uploads them, so a layout can be looked at without a device.
//

import SwiftUI
import Vision
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class BoardRenderingTests: XCTestCase {
    private var server: StubServer!
    private var window: UIWindow!

    private let boardText = [
        "10:10", "10:20", "10:30", "WM", "HD", "MW", "GH", "Alexandria", "Kensington", "Messages", "Teams", "Sign out",
    ]

    override func setUp() async throws {
        server = StubServer()
        server.board = BoardJSON.board(
            controllers: [
                BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2", name: "Alexandria Bartholomew-Kensington"),
                BoardJSON.controller("CD", "AVAILABLE", name: "Chris Dunn"),
                BoardJSON.controller("WM", "PAGED_BACK", page: "10:20", for: "LC1"),
                BoardJSON.controller("HD", "PAGED_BACK", page: "10:20", for: "LC1"),
                BoardJSON.controller("OP", "ON_POSITION", on: "LC1", name: "Olivia Parker"),
                BoardJSON.controller("MW", "ON_POSITION", on: "LC2"),
                BoardJSON.controller("GH", "ON_POSITION", on: "LC2"),
            ],
            teams: [BoardJSON.team(3, "WM", "HD"), BoardJSON.team(4, "MW", "GH")],
            plans: [BoardJSON.plan(7, "LC2", "10:30")]
        )
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    func testBoardAtTheDefaultTextSize() async throws {
        try await assertReadable(board(), "board-default", at: .large, contains: boardText)
    }

    func testBoardAtTheLargestTextSizes() async throws {
        try await assertReadable(board(), "board-xxxLarge", at: .xxxLarge, contains: boardText)
        try await assertReadable(board(), "board-accessibility5", at: .accessibility5, contains: boardText)
    }

    func testBannersOnTheBoardAndInAScreen() async throws {
        let viewModel = PagingViewModel(api: server.makeClient(), noticeDelay: 0)
        await viewModel.refresh()
        let cd = try XCTUnwrap(viewModel.getController(withInitials: "CD"))
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        server.write = .offline
        await viewModel.perform(.page(.controller(cd), BeBack(timeString: "SOON", forPosition: "LC2")))
        server.write = .error(409, code: "not_signed_in", message: "AB is not signed in.")
        await viewModel.perform(.cancelPage(.controller(ab)))
        server.write = .ok
        server.board = .offline
        await viewModel.perform(.page(.controller(ab), BeBack(timeString: "ASAP", forPosition: "LC2")))
        for _ in 0..<200 where viewModel.notYetOnBoard.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }

        let banners = VStack { ActionBanners(showsPlanPrompts: true); Spacer() }.environmentObject(viewModel)
        try await assertReadable(banners, "banners-default", at: .large, contains: ["Page failed: CD", "Retry", "Plan exists", "not on the board yet"])
        try await assertReadable(banners, "banners-accessibility1", at: .accessibility1, contains: ["Page failed: CD", "Retry"])

        let paging = NavigationStack { PagingView(target: .controller(cd)) }.environmentObject(viewModel)
        try await assertReadable(paging, "paging-after-failure", at: .large, contains: ["Page failed: CD"])
        let signOut = SignOutScreen().environmentObject(viewModel)
        try await assertReadable(signOut, "sign-out", at: .large, contains: ["Sign out", "Page failed: CD"])
    }

    func testAnOldBoardSaysSoOverAForm() async throws {
        var clock = localTime(10, 5)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { clock })
        await viewModel.refresh()
        clock = localTime(10, 6)
        let signOut = SignOutScreen().environmentObject(viewModel)
        try await assertReadable(signOut, "old-board", at: .large, contains: ["Board last updated 10:05"])
    }

    // MARK: - Helpers

    private func board() -> some View {
        HomeScreen(api: server.makeClient())
            .environmentObject(SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore())))
    }

    private func assertReadable(
        _ view: some View, _ name: String, at size: DynamicTypeSize, contains expected: [String], line: UInt = #line
    ) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window?.isHidden = true
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(size).preferredColorScheme(.dark))
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: 1_500_000_000)

        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
        for string in expected {
            XCTAssertTrue(text.contains(string), "\(name): no \(string) in: \(text)", line: line)
        }
        // Attached to a word: the menu button is itself three dots.
        XCTAssertNil(text.range(of: #"\w(…|\.\.)"#, options: .regularExpression), "\(name): cut off in: \(text)", line: line)
    }
}
