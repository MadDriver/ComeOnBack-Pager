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
    /// Every screen's clock. Before the paged times, so none has passed, and equal to none of
    /// them, so the clock in the picture can't stand in for a missing one.
    private let now = localTime(10, 5)

    private let boardText = [
        "10:05", "10:10", "10:20", "10:30", "WM", "HD", "MW", "GH", "Alexandria", "Kensington", "Messages", "Teams", "Sign out",
    ]

    override func setUp() async throws {
        server = StubServer()
        server.board = BoardJSON.board(
            controllers: [
                BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2", name: "Alexandria Bartholomew-Kensington"),
                BoardJSON.controller("CD", "AVAILABLE", name: "Chris Dunn"),
                BoardJSON.controller("WM", "PAGED_BACK", page: "10:20", for: "LC1", rev: "wm"),
                BoardJSON.controller("HD", "PAGED_BACK", page: "10:20", for: "LC1", rev: "hd"),
                BoardJSON.controller("OP", "ON_POSITION", on: "LC1", name: "Olivia Parker"),
                BoardJSON.controller("MW", "ON_POSITION", on: "LC2"),
                BoardJSON.controller("GH", "ON_POSITION", on: "LC2"),
            ],
            teams: [BoardJSON.team(3, "WM", "HD"), BoardJSON.team(4, "MW", "GH")],
            plans: [BoardJSON.plan(7, "LC2", "10:30")]
        )
    }

    override func tearDown() async throws {
        restoreIPadZone()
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

    /// At 1024 points the controller column has less room than it wants, at 1194 it has all.
    func testColumnTitlesStandOverTheirData() async throws {
        for width: CGFloat in [1024, 1194] {
            try await show(board(), width: width)
            let (image, _) = try await read(until: ["10:10", "Alexandria", "BE-BACK", "CONTROLLER"])
            attach(image, "columns-\(Int(width))")
            let words = try PictureButtons(XCTUnwrap(image.cgImage), size: image.size)
            func box(_ word: String) throws -> CGRect {
                try XCTUnwrap(words.box { $0.hasPrefix(word) }, "\(width): no \(word) in: \(words.text)")
            }
            XCTAssertEqual(try box("CONTROLLER").minX, try box("Alexandria").minX, accuracy: 3, "\(width)")
            XCTAssertEqual(try box("BE-BACK").midX, try box("10:10").midX, accuracy: 3, "\(width)")
        }
    }

    func testBannersOnTheBoardAndInAScreen() async throws {
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now }, noticeDelay: 0)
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
        try await assertReadable(banners, "banners-default", at: .large, contains: [
            "May not have gone out: page CD", "Send again", "Is this the plan for LC2 at 10:30", "not on the board yet",
        ])
        try await assertReadable(banners, "banners-accessibility1", at: .accessibility1, contains: ["May not have gone out: page CD", "Send again"])

        let paging = NavigationStack { PagingView(target: .controller(cd)) }.environmentObject(viewModel)
        try await assertReadable(paging, "paging-after-failure", at: .large, contains: ["May not have gone out: page CD"], hasDial: true)
        let signOut = SignOutScreen().environmentObject(viewModel)
        try await assertReadable(signOut, "sign-out", at: .large, contains: ["Sign out", "May not have gone out: page CD"])
    }

    func testAnOldBoardSaysSoOverAForm() async throws {
        var clock = now
        let viewModel = PagingViewModel(api: server.makeClient(), now: { clock })
        await viewModel.refresh()
        clock = localTime(10, 6)
        let signOut = SignOutScreen().environmentObject(viewModel)
        try await assertReadable(signOut, "old-board", at: .large, contains: [
            "This board is 1 min old", "Last update 10:05", "Paged 10:10 LC2", "On position LC1",
        ])
    }

    // MARK: - An iPad in another time zone

    /// 10:05 in Denver, 11:05 in Chicago.
    private let inDenver = moment("2026-01-15T10:05:00-07:00")

    private func boardInDenver(withFields: Bool = true) -> StubResponse {
        func due(_ minute: Int) -> String? { withFields ? "2026-01-15T17:\(minute):00Z" : nil }
        return BoardJSON.board(
            controllers: [
                BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", dueAt: due(10), for: "LC2", name: "Alexandria Bartholomew-Kensington"),
                BoardJSON.controller("CD", "AVAILABLE", name: "Chris Dunn"),
                BoardJSON.controller("WM", "PAGED_BACK", page: "10:20", dueAt: due(20), for: "LC1"),
                BoardJSON.controller("HD", "PAGED_BACK", page: "10:20", dueAt: due(20), for: "LC1"),
                BoardJSON.controller("OP", "ON_POSITION", on: "LC1", name: "Olivia Parker"),
            ],
            teams: [BoardJSON.team(3, "WM", "HD")], plans: [BoardJSON.plan(7, "LC2", "10:30")],
            timeZone: withFields ? "America/Denver" : nil
        )
    }

    func testTheFacilitysTimeIsLargeAndTheIPadsOwnSmallBelow() async throws {
        setIPadZone("America/Chicago")
        server.board = boardInDenver()
        let both = ["10:05", "11:05", "10:10", "11:10", "10:20", "11:20", "10:30", "11:30", "on this iPad", "Sign out"]
        try await assertReadable(board(at: inDenver), "zone-board", at: .large, contains: both)
        try await assertReadable(board(at: inDenver), "zone-board-accessibility5", at: .accessibility5,
                                 contains: ["10:05", "11:05", "10:10", "11:10"])

        var clock = inDenver
        let viewModel = PagingViewModel(api: server.makeClient(), now: { clock })
        await viewModel.refresh()
        let ab = PageTarget.controller(try XCTUnwrap(viewModel.getController(withInitials: "AB")))
        try await show(NavigationStack { PagingView(target: ab) }.environmentObject(viewModel))
        try await assertShown("zone-form", contains: ["Page AB at 10:10 for LC2", "11:10 on this iPad"], hasDial: true)

        server.write = .error(409, code: "not_signed_in", message: "AB is not signed in.")
        await viewModel.perform(.cancelPage(ab))
        clock += 60
        let signOut = SignOutScreen().environmentObject(viewModel)
        try await assertReadable(signOut, "zone-banners", at: .large, contains: [
            "Last update 10:05", "11:05 on this iPad", "10:05 (11:05 on this iPad)",
        ])
    }

    /// Its hand, and the numbers it hides because they are too close to now.
    func testTheDialIsTheFacilitysAlsoWhereMinutesDiffer() async throws {
        func dial(_ clock: FacilityClock) async throws -> Data {
            try await show(ClockView(now: { [inDenver] in inDenver }, clock: clock).frame(width: 360, height: 360))
            return pixels(of: try await settledPicture())
        }
        setIPadZone("America/Denver")
        let atHome = try await dial(FacilityClock(zone: "America/Denver"))
        setIPadZone("Asia/Kathmandu") // 22:50 there
        let abroad = try await dial(FacilityClock(zone: "America/Denver")), itsOwn = try await dial(FacilityClock())
        XCTAssertTrue(abroad == atHome)
        XCTAssertFalse(itsOwn == atHome, "This would not show a wrong clock")

        server.board = boardInDenver()
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [inDenver] in inDenver })
        await viewModel.refresh()
        try await show(PlanView().environmentObject(viewModel))
        attach(try await settledPicture(), "zone-plan")
    }

    func testAtTheFacilityNothingLooksDifferent() async throws {
        // Phoenix has the same time in winter.
        for iPad in ["America/Denver", "America/Phoenix"] {
            setIPadZone(iPad)
            for size in [DynamicTypeSize.large, .accessibility5] {
                var pictures: [Data] = []
                for withFields in [false, true] {
                    server.board = boardInDenver(withFields: withFields)
                    try await show(board(at: inDenver), at: size)
                    let onBoard = try await read(until: ["10:10", "10:05"])
                    XCTAssertFalse(onBoard.text.contains("on this"), onBoard.text)

                    let viewModel = PagingViewModel(api: server.makeClient(), now: { [inDenver] in inDenver })
                    await viewModel.refresh()
                    let ab = PageTarget.controller(try XCTUnwrap(viewModel.getController(withInitials: "AB")))
                    try await show(NavigationStack { PagingView(target: ab) }.environmentObject(viewModel), at: size)
                    let form = try await settledPicture()
                    try await show(PlanView().environmentObject(viewModel), at: size)
                    pictures += [pixels(of: onBoard.image), pixels(of: form), pixels(of: try await settledPicture())]
                }
                XCTAssertTrue(Array(pictures[0..<3]) == Array(pictures[3..<6]), "\(iPad), \(size)")
            }
        }
    }

    // MARK: - How the state of a page is told

    func testATimeAcknowledgedWithANewPositionLooksLikeNeitherOfTheOthers() async throws {
        func row(time: Bool, position: Bool) async throws -> (image: UIImage, text: String) {
            server.board = BoardJSON.board(controllers: [
                BoardJSON.controller(
                    "AB", "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: time && position,
                    timeAcknowledged: time, positionAcknowledged: position
                ),
            ])
            try await show(board())
            return try await read(until: ["10:10", "LC2"])
        }
        let nothing = try await row(time: false, position: false)
        let half = try await row(time: true, position: false)
        let all = try await row(time: true, position: true)
        attach(nothing.image, "page-not-acknowledged")
        attach(half.image, "page-position-new")
        attach(all.image, "page-acknowledged")
        XCTAssertFalse(pixels(of: half.image) == pixels(of: nothing.image), "As if nothing were acknowledged")
        XCTAssertFalse(pixels(of: half.image) == pixels(of: all.image), "As if the new position were acknowledged")
        XCTAssertTrue(half.text.contains("New"), half.text)
        XCTAssertFalse(nothing.text.contains("New"), nothing.text)
        XCTAssertFalse(all.text.contains("New"), all.text)
    }

    /// For someone without the app the console acknowledges. Whether it has must show in the
    /// shape of the mark, not only in its colour.
    func testWithoutTheAppAcknowledgedDiffersInShape() async throws {
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        func shape(acknowledged: Bool) async throws -> [Bool] {
            let person = Controller(
                initials: "QU", status: .PAGED_BACK,
                beBack: BeBack(timeString: "10:20", forPosition: "LC1", acknowledged: acknowledged),
                atTime: now, signInTime: now, registered: false, areaString: "A"
            )
            try await show(AvailableCellView(controller: person).padding().environmentObject(viewModel), width: 640)
            let image = try await settledPicture()
            attach(image, "no-app-\(acknowledged ? "acknowledged" : "not-acknowledged")")
            return silhouette(of: image)
        }
        let waiting = try await shape(acknowledged: false), done = try await shape(acknowledged: true)
        let differing = zip(waiting, done).filter { $0 != $1 }.count
        // Two colours of one shape differ only where an edge fades out.
        XCTAssertGreaterThan(differing, 150, "Only the colour tells them apart")
    }

    func testABoardStillLoadingDoesNotSayThatNobodyIsThere() async throws {
        let gate = DispatchSemaphore(value: 0)
        server.boardGate = gate
        try await show(board())
        let loading = try await settledPicture()
        attach(loading, "board-loading")
        let text = try recognizedText(in: loading)
        server.boardGate = nil
        for _ in 0..<4 { gate.signal() }
        XCTAssertFalse(text.contains("No one") || text.contains("Nobody"), text)
    }

    // MARK: - The board changing under a screen

    func testAnOpenFormSaysWhatChangedMeanwhile() async throws {
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        let ab = PageTarget.controller(try XCTUnwrap(viewModel.getController(withInitials: "AB")))
        try await show(NavigationStack { PagingView(target: ab) }.environmentObject(viewModel))
        _ = try await settledPicture()
        server.board = BoardJSON.board(controllers: [BoardJSON.controller("AB", "PAGED_BACK", page: "10:20", for: "LC1")])
        await viewModel.refresh()

        await viewModel.perform(.page(ab, BeBack(timeString: "10:10", forPosition: "LC2")))

        XCTAssertTrue(server.writes.isEmpty)
        // The heading is what was entered, not what the board has now.
        try await assertShown(
            "form-board-changed", contains: ["AB has since been paged for 10:20 LC1", "Page AB at 10:10 for LC2"],
            hasDial: true
        )
    }

    // MARK: - The page form's buttons

    func testCancelPageIsClearOfTheOtherButtonsAndPageStaysInPlace() async throws {
        let paged = server.board
        let notPaged = BoardJSON.board(
            controllers: ["AB", "WM", "HD"].map { BoardJSON.controller($0, "AVAILABLE") }, teams: [BoardJSON.team(3, "WM", "HD")]
        )
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        let team = try XCTUnwrap(viewModel.teamUnits.first { $0.id == 3 })
        for (who, target) in [("one", PageTarget.controller(ab)), ("team", .team(team))] {
            for (how, width, size) in [
                ("default", 1024, DynamicTypeSize.large), ("largest-text", 1024, .accessibility5),
                ("half-width", 512, .large), ("half-width-largest-text", 512, .accessibility5),
            ] {
                let name = "form-\(who)-\(how)"
                server.board = paged
                await viewModel.refresh()
                try await show(LiveForm(opened: target).environmentObject(viewModel), at: size, width: CGFloat(width))
                let image = try await settledPicture()
                attach(image, name)
                let buttons = try PictureButtons(try XCTUnwrap(image.cgImage), size: window.bounds.size)
                guard let page = buttons.frame(where: { $0 == "Page" }),
                      let cancel = buttons.frame(where: { $0.contains("Cancel page") })
                else {
                    XCTFail("\(name): not both buttons in: \(buttons.text)")
                    continue
                }
                let others = ["Page": page].merging(
                    ["Move on position", "Split team"].compactMap { words in
                        buttons.frame(where: { $0.contains(words) }).map { (words, $0) }
                    }, uniquingKeysWith: { first, _ in first }
                )
                // At half the width the largest text does not leave room for a team's words.
                if who == "team", how != "half-width-largest-text" { XCTAssertEqual(others.count, 3, "\(name): \(buttons.text)") }
                for (words, other) in others {
                    let gap = max(
                        other.minX - cancel.maxX, cancel.minX - other.maxX, other.minY - cancel.maxY, cancel.minY - other.maxY
                    )
                    XCTAssertGreaterThanOrEqual(gap, 32, "\(name): \(words) \(other), Cancel page \(cancel)")
                    XCTAssertGreaterThanOrEqual(other.height, 44, "\(name): \(words) is not a whole button")
                }
                XCTAssertGreaterThanOrEqual(page.height, 56, "\(name): Page is not the whole button")
                XCTAssertGreaterThanOrEqual(cancel.height, 44, "\(name): too low to tap safely")

                // Another console's change, in the order that leaves a time chosen and "Page" enabled.
                server.board = notPaged
                await viewModel.refresh()
                let without = try await settledPicture()
                attach(without, "\(name)-no-page")
                let left = try PictureButtons(try XCTUnwrap(without.cgImage), size: window.bounds.size)
                XCTAssertFalse(left.text.contains("Cancel"), "\(name): nothing to cancel in: \(left.text)")
                XCTAssertEqual(left.frame(where: { $0 == "Page" }), page, "\(name): Page moved")
            }
        }
    }

    func testComingBackToTheFrontRefreshesAtOnce() async throws {
        try await show(board())
        for _ in 0..<400 where server.boardFetches.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        let first = Date()
        let before = server.boardFetches.count
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        for _ in 0..<400 where server.boardFetches.count == before { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertGreaterThan(server.boardFetches.count, before)
        XCTAssertLessThan(Date().timeIntervalSince(first), APIConfig.pollInterval - 0.5, "That was the poll")
    }

    // MARK: - When a picture is taken, and what fails

    func testAPictureWaitsForAnAnimationToEnd() async throws {
        let mover = Mover()
        try await show(MovingWord(mover: mover))
        let start = pixels(of: try await settledPicture())
        let started = Date()
        withAnimation(.linear(duration: 1)) { mover.arrived = true }
        let picture = pixels(of: try await settledPicture())
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 1)
        XCTAssertFalse(picture == start, "Nothing moved")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(pixels(of: draw()) == picture, "Taken before the end")
    }

    func testAPictureWaitsForTheBoardToArrive() async throws {
        let gate = DispatchSemaphore(value: 0)
        server.boardGate = gate
        try await show(board())
        let loading = try await settledPicture()
        XCTAssertFalse(try recognizedText(in: loading).contains("10:10"))
        Task {
            try await Task.sleep(nanoseconds: 500_000_000)
            server.boardGate = nil
            gate.signal()
        }
        check(try await read(until: boardText).text, "late-board", contains: boardText)
    }

    func testAWrongTimeOnTheBoardFails() async throws {
        server.board = BoardJSON.board(
            controllers: [
                BoardJSON.controller("AB", "PAGED_BACK", page: "10:50", for: "LC2", name: "Alexandria Bartholomew-Kensington"),
            ]
        )
        try await show(board())
        let text = try await read(until: ["10:50", "Alexandria"]).text
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("no 10:10 in") }
        XCTExpectFailure("The board says 10:50", options: options) {
            check(text, "wrong-time", contains: ["10:10", "Alexandria"])
        }
    }

    // MARK: - Helpers

    private func board(at date: Date? = nil) -> some View {
        HomeScreen(api: server.makeClient(), now: { [now = date ?? now] in now })
            .environmentObject(SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore())))
    }

    private func assertReadable(
        _ view: some View, _ name: String, at size: DynamicTypeSize, contains expected: [String], hasDial: Bool = false,
        line: UInt = #line
    ) async throws {
        try await show(view, at: size)
        try await assertShown(name, contains: expected, hasDial: hasDial, line: line)
    }

    private func show(_ view: some View, at size: DynamicTypeSize = .large, width: CGFloat = 1024) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window?.isHidden = true
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 768)
        window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(size).preferredColorScheme(.dark))
        window.makeKeyAndVisible()
    }

    private func assertShown(
        _ name: String, contains expected: [String], hasDial: Bool = false, line: UInt = #line
    ) async throws {
        let (image, text) = try await read(until: expected)
        attach(image, name)
        check(text, name, contains: expected, hasDial: hasDial, line: line)
    }

    private func attach(_ image: UIImage, _ name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func check(
        _ text: String, _ name: String, contains expected: [String], hasDial: Bool = false, line: UInt = #line
    ) {
        for string in expected {
            XCTAssertTrue(text.contains(string), "\(name): no \(string) in: \(text)", line: line)
        }
        guard !hasDial else { return } // its ticks read as dots
        // Attached to a word: the menu button is itself three dots.
        XCTAssertNil(text.range(of: #"\w(…|\.\.)"#, options: .regularExpression), "\(name): cut off in: \(text)", line: line)
    }

    /// A board still loading looks settled too, so look again until the words are there, or
    /// for ten seconds.
    private func read(until expected: [String]) async throws -> (image: UIImage, text: String) {
        let deadline = Date().addingTimeInterval(10)
        var image = try await settledPicture()
        var text = try recognizedText(in: image)
        while !expected.allSatisfy(text.contains), Date() < deadline {
            let next = try await settledPicture()
            guard pixels(of: next) != pixels(of: image) else { continue } // reading is the slow part
            image = next
            text = try recognizedText(in: image)
        }
        return (image, text)
    }

    /// The window once it has looked the same three times in a row, 0.1 seconds apart. One
    /// that never does fails the test: something on it is still moving or loading.
    private func settledPicture() async throws -> UIImage {
        let deadline = Date().addingTimeInterval(10)
        var picture = draw(), unchanged = 0
        while unchanged < 2 {
            guard Date() < deadline else {
                XCTFail("The screen was still changing after ten seconds")
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
            let next = draw()
            unchanged = pixels(of: next) == pixels(of: picture) ? unchanged + 1 : 0
            picture = next
        }
        return picture
    }

    private func draw() -> UIImage {
        UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// Copied into a bitmap of our own, because the picture's own rows may end in unused bytes.
    private func pixels(of picture: UIImage) -> Data {
        let image = picture.cgImage!, bytesPerRow = image.width * 4
        var data = Data(count: bytesPerRow * image.height)
        data.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data
    }

    /// Every point that is not background, whatever its colour.
    private func silhouette(of picture: UIImage) -> [Bool] {
        let data = pixels(of: picture)
        let background = [data[0], data[1], data[2]].map(Int.init)
        return stride(from: 0, to: data.count, by: 4).map { offset in
            (0..<3).contains { abs(Int(data[offset + $0]) - background[$0]) > 12 }
        }
    }

    private func recognizedText(in image: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
    }
}

/// The page form as the board shows it: every refresh hands it the person or team as they are now.
private struct LiveForm: View {
    @EnvironmentObject private var viewModel: PagingViewModel
    let opened: PageTarget

    var body: some View {
        NavigationStack { PagingView(target: viewModel.facility?.current(opened) ?? opened) }
    }
}

private final class Mover: ObservableObject {
    @Published var arrived = false
}

private struct MovingWord: View {
    @ObservedObject var mover: Mover

    var body: some View {
        Text("Moving").font(.largeTitle).offset(x: mover.arrived ? 300 : -300)
    }
}
