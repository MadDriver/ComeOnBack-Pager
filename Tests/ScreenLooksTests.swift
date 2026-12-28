//
//  ScreenLooksTests.swift
//  ComeOnBackPagerTests
//
//  What can be measured about the look without a person: the colours' contrast, and words
//  that only a screen puts together.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class ScreenLooksTests: XCTestCase {
    private var server: StubServer!
    private var stage: PictureStage!
    private let now = localTime(10, 5)

    override func setUp() async throws {
        server = StubServer()
        stage = PictureStage(for: self)
    }

    override func tearDown() async throws {
        stage.close()
        UserDefaults.standard.removeObject(forKey: "user_theme")
    }

    private func loaded() async -> PagingViewModel {
        server.board = Invented.main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        return viewModel
    }

    private func session(_ store: TokenStoring = EmptyTokenStore()) -> SessionStore {
        SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: store))
    }

    // MARK: - Words only a screen puts together

    func testMoreFailuresThanFitAreCalledFailures() {
        XCTAssertEqual(ActionBanners.more(1), "1 more failure not shown")
        XCTAssertEqual(ActionBanners.more(2), "2 more failures not shown")
    }

    /// The trainee has no app: the form says who instructs whom, as the board does, and whom to call.
    func testATeamsFormSaysWhoInstructsAndWhomToCall() async throws {
        let viewModel = await loaded()
        let team = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == "WM" })
        try stage.show(NavigationStack { PagingView(target: .team(team)) }.environmentObject(viewModel))
        let text = try await stage.buttons().text
        XCTAssertTrue(text.contains("Page WM instructs HD at 10:20 for LC1"), text)
        XCTAssertTrue(text.contains("No app, call HD."), text)
        XCTAssertFalse(text.contains("WM + HD"), text)
    }

    func testEverySplitButtonSaysWhatHappensToTheTrainee() async throws {
        let viewModel = await loaded()
        let offLC2 = "GH off LC2", cancelled = "cancel HD's page"
        for (instructor, words) in [("WM", cancelled), ("MW", offLC2)] {
            let team = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == instructor })
            try stage.show(NavigationStack { PagingView(target: .team(team)) }.environmentObject(viewModel))
            let text = try await stage.buttons().text.replacingOccurrences(of: "\u{2019}", with: "'")
            XCTAssertTrue(text.contains("Split team"), text)
            XCTAssertTrue(text.contains(words), text)
        }
        try stage.show(PairTeamView().environmentObject(viewModel), on: .largest)
        let text = try await stage.buttons().text.replacingOccurrences(of: "\u{2019}", with: "'")
        XCTAssertTrue(text.contains(offLC2), text)
        XCTAssertTrue(text.contains(cancelled), text)
    }

    /// Another console pages them, and cancels it again, while the form is open.
    func testTheSplitButtonFollowsTheBoardWhileTheFormIsOpen() async throws {
        func board(_ status: String, page: String? = nil, on position: String? = nil) -> StubResponse {
            BoardJSON.board(controllers: ["WM", "HD"].map {
                BoardJSON.controller($0, status, page: page, on: position, rev: "\($0)-\(status)")
            }, teams: [BoardJSON.team(3, "WM", "HD")])
        }
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        server.board = board("AVAILABLE")
        await viewModel.refresh()
        let team = try XCTUnwrap(viewModel.teamUnits.first)
        try stage.show(NavigationStack { PagingView(target: .team(team)) }.environmentObject(viewModel))
        let before = try await stage.buttons().text
        XCTAssertTrue(before.contains("Split team"), before)
        XCTAssertFalse(before.contains("HD's page"), before)

        server.board = board("PAGED_BACK", page: "10:20")
        await viewModel.refresh()
        let paged = try await stage.buttons().text.replacingOccurrences(of: "\u{2019}", with: "'")
        XCTAssertTrue(paged.contains("cancel HD's page"), paged)

        server.board = board("AVAILABLE")
        await viewModel.refresh()
        let after = try await stage.buttons().text.replacingOccurrences(of: "\u{2019}", with: "'")
        XCTAssertTrue(after.contains("Split team"), after)
        XCTAssertFalse(after.contains("HD's page"), after)
    }

    /// The page may have reached them already, so it isn't cancelled before somebody has answered.
    func testCancellingATraineesPageAsksFirst() async throws {
        let viewModel = await loaded()
        let team = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == "WM" })
        var split = 0
        try stage.show(SplitTeamButton(unit: team, asking: true) { _ in split += 1 })
        for _ in 0..<100 where stage.presented == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        let question = try XCTUnwrap(stage.presented, "Nothing asks before a page is cancelled")
        if let alert = question as? UIAlertController {
            XCTAssertEqual(alert.title, "Split WM and HD?")
            XCTAssertEqual(alert.message, "Page for HD is cancelled. HD will be Available.")
            XCTAssertTrue(alert.actions.contains { $0.title == "Split team" && $0.style == .default })
        } else {
            let text = try await stage.buttons().text
            for words in ["Split WM and HD?", "Page for HD is cancelled"] { XCTAssertTrue(text.contains(words), text) }
        }
        XCTAssertEqual(split, 0, "Split before anybody answered")
    }

    func testAssigningAPlanSaysWhomToCall() async throws {
        let viewModel = await loaded()
        let hole = try XCTUnwrap(viewModel.plannedPositions.first { $0.controllerInitials == nil })
        try stage.show(NavigationStack { AssignPlanView(plan: hole, picked: "YZ") }.environmentObject(viewModel))
        let text = try await stage.buttons().text
        XCTAssertTrue(text.contains("Assign and page YZ"), text)
        XCTAssertTrue(text.contains("No app, call YZ."), text)
        XCTAssertTrue(text.contains("WM instructs HD"), text)
        XCTAssertTrue(text.contains("No app: HD"), text)

        try stage.show(NavigationStack { AssignPlanView(plan: hole, picked: "CD") }.environmentObject(viewModel))
        let withApp = try await stage.buttons().text
        XCTAssertTrue(withApp.contains("Assign and page CD"), withApp)
        XCTAssertFalse(withApp.contains("No app, call"), withApp) // the team's chip still names HD
    }

    // MARK: - The clock

    func testTheClockShowsTwentyFourHours() async throws {
        setIPadZone("America/Denver")
        defer { restoreIPadZone() }
        let evening = moment("2026-01-15T21:05:00-07:00")
        let viewModel = PagingViewModel(api: server.makeClient(), now: { evening })
        try stage.show(HeaderView(clock: { evening }).environmentObject(viewModel))
        let text = try await stage.buttons().text
        XCTAssertTrue(text.contains("21:05"), text)
        XCTAssertTrue(text.contains("04:05"), text)
        XCTAssertFalse(text.contains("PM"), text)
    }

    // MARK: - Undo

    private func boardWithUndo(
        _ initials: [String], undoTime: TimeInterval = 600, scheme: ColorScheme = .dark, text: DynamicTypeSize = .large
    ) async throws {
        UserDefaults.standard.set(scheme == .dark ? "Dark" : "Light", forKey: "user_theme")
        let viewModel = try await Invented.takingOff(initials, at: now, undoTime: undoTime, server: server)
        if undoTime == 0 {
            for _ in 0..<200 where !viewModel.undoOffers.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        }
        try stage.show(HomeScreen(viewModel: viewModel).environmentObject(session()), scheme: scheme, text: text)
    }

    /// The same board with the notice and without: every row that can still be seen is where it was.
    func testUndoMovesNothingOnTheBoard() async throws {
        try await boardWithUndo(["OP"], undoTime: 0)
        let without = try await stage.buttons()
        XCTAssertFalse(without.text.contains("Undo"), without.text)
        try await boardWithUndo(["OP"])
        let with = try await stage.buttons()
        for words in ["OP is off LC1", "Undo"] {
            XCTAssertTrue(with.text.contains(words), "no \(words) in: \(with.text)")
        }
        for words in ["ON POSITION", "AVAILABLE", "Rhea Tolland", "Kit Ellery", "Quill Underhay", "Emery Fallon"] {
            let before = try XCTUnwrap(without.box { $0.hasPrefix(words) }, "\(words) in: \(without.text)")
            let after = try XCTUnwrap(with.box { $0.hasPrefix(words) }, "\(words) in: \(with.text)")
            XCTAssertEqual(before.midX, after.midX, accuracy: 3, words)
            XCTAssertEqual(before.midY, after.midY, accuracy: 3, words)
        }
    }

    /// Only once they are back, and only if an older server didn't keep it.
    func testATimeThatStartedAgainIsSaidOnTheBoard() async throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            let viewModel = try await Invented.puttingBackOP(keepingTheTime: false, at: now, server: server)
            try stage.show(HomeScreen(viewModel: viewModel).environmentObject(session()), text: size)
            let text = try await stage.buttons().text
            XCTAssertTrue(text.contains("OP is back on LC1"), "\(size): \(text)")
            XCTAssertTrue(text.contains("started again"), "\(size): \(text)")
            XCTAssertFalse(text.contains("Undo"), "\(size): \(text)")
        }
        let kept = try await Invented.puttingBackOP(keepingTheTime: true, at: now, server: server)
        try stage.show(HomeScreen(viewModel: kept).environmentObject(session()))
        let text = try await stage.buttons().text
        XCTAssertFalse(text.contains("is back on"), text)
        XCTAssertFalse(text.contains("started again"), text)
    }

    func testEachUndoNamesWhomItIsFor() async throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            try await boardWithUndo(["OP", "RT"], text: size)
            let text = try await stage.buttons().text
            for words in ["OP is off LC1", "RT is off GC1", "Undo"] {
                XCTAssertTrue(text.contains(words), "\(size): no \(words) in: \(text)")
            }
        }
    }

    func testUndoCanBeReadInBothThemes() async throws {
        for scheme in [ColorScheme.dark, .light] {
            try await boardWithUndo(["OP"], scheme: scheme)
            let buttons = try await stage.buttons()
            let contrast = try XCTUnwrap(buttons.contrast { $0 == "Undo" }, buttons.text)
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(scheme)")
        }
    }

    /// A tap that misses the button must not reach the row behind the notice.
    func testTheNoticeKeepsTapsFromTheRowsBehindIt() async throws {
        func reachesARow(at point: CGPoint) -> Bool {
            var view = stage.touched(at: point)
            while let current = view {
                if current is UICollectionView { return true }
                view = current.superview
            }
            return false
        }
        func waitForTaps(at point: CGPoint) async throws {
            // Nothing takes taps for the first half second.
            for _ in 0..<60 where !reachesARow(at: point) { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        try await boardWithUndo(["OP"])
        let buttons = try await stage.buttons()
        let title = try XCTUnwrap(buttons.box { $0.hasPrefix("OP is off LC1") }, buttons.text)
        let notice = CGPoint(x: title.midX, y: title.midY)
        let row = try XCTUnwrap(buttons.box { $0.hasPrefix("Rhea Tolland") }, buttons.text)
        try await waitForTaps(at: CGPoint(x: row.midX, y: row.midY))
        XCTAssertTrue(reachesARow(at: CGPoint(x: row.midX, y: row.midY)), "This would not notice a tap on a row")
        XCTAssertFalse(reachesARow(at: notice))

        // The list goes on behind it.
        try await boardWithUndo(["OP"], undoTime: 0)
        try await waitForTaps(at: notice)
        XCTAssertTrue(reachesARow(at: notice), "Nothing lies behind the notice, so this shows nothing")
    }

    // MARK: - Time on break

    func testWhoeverIsAvailableShowsTheirTimeOnBreak() async throws {
        server.board = Invented.quiet(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        for size in [DynamicTypeSize.large, .accessibility5] {
            try stage.show(HomeScreen(viewModel: viewModel).environmentObject(session()), text: size)
            let text = try await stage.buttons().text
            for words in ["On break 55m", "On break 48m"] {
                XCTAssertTrue(text.contains(words), "\(size): no \(words) in: \(text)")
            }
        }
    }

    // MARK: - The 13 inch iPad

    /// Larger while everyone fits; with 13 rows on position and 12 available, the usual
    /// size, and the last of both lists in view.
    func testTheBoardIsLargerOnlyWhileEveryoneFits() async throws {
        func board(_ people: StubResponse) async throws -> PictureButtons {
            server.board = people
            let home = HomeScreen(api: server.makeClient(), now: { [now] in now }).environmentObject(session())
            try stage.show(home, on: .largest)
            var buttons = try await stage.buttons()
            for _ in 0..<20 where !buttons.text.contains("AVAILABLE") { buttons = try await stage.buttons() }
            return buttons
        }
        func title(_ buttons: PictureButtons) throws -> CGFloat {
            try XCTUnwrap(buttons.height(where: { $0.hasPrefix("AVAILABLE") }), buttons.text)
        }
        let few = try await board(Invented.main(at: now))
        let many = try await board(Invented.large(at: now))
        XCTAssertGreaterThan(try title(few), try title(many) * 1.15, "8 positions and 15 people are not shown larger")
        for last in ["Blythe Darrow", "Yara Colfax"] {
            XCTAssertTrue(many.text.contains(last), "\(last) is out of view: \(many.text)")
        }
    }

    // MARK: - Signing the iPad out

    /// It leaves nobody able to page from this iPad, so it asks first and does nothing until answered.
    func testSigningThisIPadOutAsksFirst() async throws {
        server.board = Invented.main(at: now)
        let tokens = CountingTokenStore()
        let home = HomeScreen(api: server.makeClient(), now: { [now] in now }, askingToSignOut: true)
            .environmentObject(session(tokens))
        try stage.show(home)
        for _ in 0..<100 where stage.presented == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        let question = try XCTUnwrap(stage.presented, "Nothing asks before signing the iPad out")

        if let alert = question as? UIAlertController {
            XCTAssertEqual(alert.title, "Sign this iPad out?")
            XCTAssertEqual(alert.actions.first { $0.style == .destructive }?.title, "Sign this iPad out")
            XCTAssertEqual(alert.actions.first { $0.style == .cancel }?.title, "Cancel")
        } else {
            let text = try await stage.buttons().text
            for words in ["Sign this iPad out?", "Cancel"] { XCTAssertTrue(text.contains(words), "no \(words) in: \(text)") }
        }
        XCTAssertEqual(tokens.cleared, 0, "Signed out before anybody answered")
    }

    // MARK: - Colours

    /// Page, Sign in and Enroll, measured in the picture: the words against the button's fill.
    func testTheMainButtonsCanBeReadInBothThemes() async throws {
        let viewModel = await loaded()
        let paged = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        for (scheme, name) in [(ColorScheme.dark, "dark"), (.light, "light")] {
            UserDefaults.standard.set(scheme == .dark ? "Dark" : "Light", forKey: "user_theme")
            let screens: [(String, AnyView, (String) -> Bool)] = [
                ("Page", AnyView(NavigationStack { PagingView(target: .controller(paged)) }.environmentObject(viewModel)),
                 { $0 == "Page" }),
                ("Enroll", AnyView(EnrollmentScreen().environmentObject(session())), { $0 == "Enroll this iPad" }),
                ("Sign in", AnyView(HomeScreen(api: server.makeClient(), now: { [now] in now }).environmentObject(session())),
                 { $0.hasSuffix("Sign in") }), // its picture reads as a letter before the words
            ]
            for (button, screen, matches) in screens {
                try stage.show(screen, scheme: scheme)
                var buttons = try await stage.buttons()
                // The board has to arrive first.
                for _ in 0..<20 where buttons.frame(where: matches) == nil { buttons = try await stage.buttons() }
                let words = buttons.text
                let contrast = try XCTUnwrap(buttons.contrast(where: matches), "\(button), \(name): not in: \(words)")
                XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(button) in \(name)")
            }
        }
    }
    func testAnOldBoardSaysHowOldItIs() {
        let fetched = localTime(10, 5)
        XCTAssertEqual(ActionBanners.age(of: fetched, at: fetched.addingTimeInterval(20)), "This board is not up to date")
        XCTAssertEqual(ActionBanners.age(of: fetched, at: fetched.addingTimeInterval(60)), "This board is 1 min old")
        XCTAssertEqual(ActionBanners.age(of: fetched, at: fetched.addingTimeInterval(5 * 60 + 59)), "This board is 5 min old")
    }

    // MARK: - Colours

    /// Text at 4.5 to 1 or better on the board and on a row, in both themes.
    func testTheRoleColoursCanBeRead() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor"))
        let onAccent = try XCTUnwrap(UIColor(named: "AccentContent"))
        for style in [UIUserInterfaceStyle.dark, .light] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            func rgb(_ color: UIColor) -> [CGFloat] {
                var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
                color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                return [red, green, blue]
            }
            func mix(_ top: [CGFloat], over bottom: [CGFloat], _ opacity: CGFloat) -> [CGFloat] {
                zip(top, bottom).map { $0 * opacity + $1 * (1 - opacity) }
            }
            let background: [CGFloat] = style == .dark ? [0, 0, 0] : [1, 1, 1]
            let primary: [CGFloat] = style == .dark ? [1, 1, 1] : [0, 0, 0]
            let row = mix(primary, over: background, 0.08)
            let pending = rgb(UIColor(Color.pendingOrange))
            let banner = mix(pending, over: background, Color.roleTint)
            let name = style == .dark ? "dark" : "light"

            let text: [(String, [CGFloat])] = [
                ("waiting", pending), ("acknowledged", rgb(UIColor(Color.ackGreen))),
                ("quiet", rgb(UIColor(Color.quiet))), ("danger", rgb(UIColor(Color.danger))), ("accent", rgb(accent)),
            ]
            for (role, color) in text {
                XCTAssertGreaterThanOrEqual(contrast(color, background), 4.5, "\(role) on the \(name) board")
                XCTAssertGreaterThanOrEqual(contrast(color, row), 4.5, "\(role) on a \(name) row")
            }
            XCTAssertGreaterThanOrEqual(contrast(rgb(UIColor(Color.quiet)), banner), 4.5, "quiet on a \(name) banner")
            XCTAssertGreaterThanOrEqual(contrast(primary, banner), 4.5, "text on a \(name) banner")
            XCTAssertGreaterThanOrEqual(contrast(pending, banner), 3, "the mark on a \(name) banner")
            XCTAssertGreaterThanOrEqual(contrast(rgb(UIColor(Color.onPending)), pending), 4.5, "\"New\" in \(name)")
            XCTAssertGreaterThanOrEqual(contrast(rgb(onAccent), rgb(accent)), 4.5, "a chosen chip in \(name)")
        }
    }

    private func contrast(_ first: [CGFloat], _ second: [CGFloat]) -> CGFloat {
        func luminance(_ color: [CGFloat]) -> CGFloat {
            let linear = color.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (lighter, darker) = (max(luminance(first), luminance(second)), min(luminance(first), luminance(second)))
        return (lighter + 0.05) / (darker + 0.05)
    }
}

final class CountingTokenStore: TokenStoring, @unchecked Sendable {
    private(set) var cleared = 0
    func load() throws -> StoredTokens? { nil }
    func save(_ tokens: StoredTokens) throws {}
    func clear() throws { cleared += 1 }
}
