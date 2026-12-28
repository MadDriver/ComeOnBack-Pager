//
//  ScreenPictureTests.swift
//  ComeOnBackPagerTests
//
//  A picture of every screen and state, with invented people: both themes, the smallest and
//  the largest iPad, the largest text, a facility of 8 positions and 15 people and one of 15
//  and 25, nobody there, loading, no connection and an old board. CI uploads them.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class ScreenPictureTests: XCTestCase {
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

    // MARK: - The board

    func testBoardOfEightPositionsAndFifteenPeople() async throws {
        server.board = Invented.main(at: now)
        try await board("board-main-dark-1024")
        try await board("board-main-light-1024", scheme: .light)
        try await board("board-main-dark-1194", on: .elevenInch)
        try await board("board-main-dark-1376", on: .largest)
        try await board("board-main-light-1376", on: .largest, scheme: .light)
        try await board("board-main-dark-1024-largest-text", text: .accessibility5)
        try await board("board-main-light-1024-largest-text", scheme: .light, text: .accessibility5)
        try await board("board-main-dark-1376-largest-text", on: .largest, text: .accessibility5)
    }

    func testBoardOfFifteenPositionsAndTwentyFivePeople() async throws {
        server.board = Invented.large(at: now)
        try await board("board-large-dark-1024")
        try await board("board-large-light-1024", scheme: .light)
        try await board("board-large-dark-1376", on: .largest)
        try await board("board-large-dark-1024-largest-text", text: .accessibility5)
    }

    func testBoardWithNothingToDoAndWithNobody() async throws {
        server.board = Invented.quiet(at: now)
        try await board("board-quiet-dark-1024")
        try await board("board-quiet-light-1024", scheme: .light)
        server.board = Invented.nobody()
        try await board("board-empty-dark-1024")
        try await board("board-empty-light-1024", scheme: .light)
    }

    func testBoardLoadingWithoutConnectionAndOld() async throws {
        let gate = DispatchSemaphore(value: 0)
        server.board = Invented.main(at: now)
        server.boardGate = gate
        try await board("board-loading-dark-1024", waitsForBoard: false)
        try await board("board-loading-light-1024", scheme: .light, waitsForBoard: false)
        server.boardGate = nil
        for _ in 0..<8 { gate.signal() }

        server.board = .offline
        try await board("board-no-connection-dark-1024")
        try await board("board-no-connection-light-1024", scheme: .light)

        for scheme in [ColorScheme.dark, .light] {
            let clock = MovableClock(now)
            server.board = Invented.main(at: now)
            try showBoard(clock: clock, scheme: scheme)
            try await waitForBoard()
            server.board = .offline
            clock.now = now.addingTimeInterval(5 * 60)
            // The poll comes every four seconds; the banner looks at the clock every second.
            try await Task.sleep(nanoseconds: 5_500_000_000)
            try await stage.keep("board-old-\(scheme == .dark ? "dark" : "light")-1024")
        }
    }

    /// Nobody, one and two people just taken off position.
    func testBoardWithUndo() async throws {
        func show(_ initials: [String], _ name: String, on screen: ScreenSize = .smallest, scheme: ColorScheme = .dark,
                  text: DynamicTypeSize = .large) async throws {
            UserDefaults.standard.set(scheme == .dark ? "Dark" : "Light", forKey: "user_theme")
            let viewModel = try await Invented.takingOff(initials, at: now, server: server)
            let home = HomeScreen(viewModel: viewModel)
                .environmentObject(SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore())))
            try stage.show(home, on: screen, scheme: scheme, text: text)
            try await stage.keep(name)
        }
        try await show(["OP"], "board-undo-dark-1024")
        for scheme in [ColorScheme.dark, .light] {
            UserDefaults.standard.set(scheme == .dark ? "Dark" : "Light", forKey: "user_theme")
            let viewModel = try await Invented.puttingBackOP(keepingTheTime: false, at: now, server: server)
            let home = HomeScreen(viewModel: viewModel)
                .environmentObject(SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore())))
            try stage.show(home, on: .smallest, scheme: scheme)
            try await stage.keep("board-undo-time-\(scheme == .dark ? "dark" : "light")-1024")
        }
        try await show(["OP"], "board-undo-light-1024", scheme: .light)
        let split = try await Invented.splittingOnLC2(at: now, server: server)
        UserDefaults.standard.set("Dark", forKey: "user_theme")
        try stage.show(HomeScreen(viewModel: split)
            .environmentObject(SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))))
        try await stage.keep("board-undo-split-dark-1024")
        try await show(["OP", "RT"], "board-undo-two-dark-1024")
        try await show(["OP", "RT"], "board-undo-two-light-1024", scheme: .light)
        try await show(["OP"], "board-undo-dark-1376", on: .largest)
        try await show(["OP", "RT"], "board-undo-two-dark-1024-largest-text", text: .accessibility5)
        try await show(["OP"], "board-undo-light-1024-largest-text", scheme: .light, text: .accessibility5)
    }

    // MARK: - What a write reports

    func testBannersInBothThemes() async throws {
        server.board = Invented.main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now }, noticeDelay: 0)
        await viewModel.refresh()
        let cd = try XCTUnwrap(viewModel.getController(withInitials: "CD"))
        let ab = try XCTUnwrap(viewModel.getController(withInitials: "AB"))
        let yz = try XCTUnwrap(viewModel.getController(withInitials: "YZ"))
        server.write = .offline
        await viewModel.perform(.page(.controller(cd), BeBack(timeString: "SOON", forPosition: "GC2")))
        server.write = .error(409, code: "not_signed_in", message: "AB is not signed in.")
        await viewModel.perform(.cancelPage(.controller(ab)))
        server.write = .ok
        server.board = .offline
        await viewModel.perform(.page(.controller(yz), BeBack(timeString: "ASAP", forPosition: "DR2")))
        for _ in 0..<200 where viewModel.notYetOnBoard.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }

        let banners = VStack { ActionBanners(showsPlanPrompts: true); Spacer() }.environmentObject(viewModel)
        try await keep(banners, "banners")
        try stage.show(banners, text: .accessibility5)
        try await stage.keep("banners-dark-1024-largest-text")
    }

    // MARK: - Forms

    func testPageForms() async throws {
        server.board = Invented.main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        func form(_ initials: String) throws -> some View {
            let person = try XCTUnwrap(viewModel.getController(withInitials: initials))
            return NavigationStack { PagingView(target: .controller(person)) }.environmentObject(viewModel)
        }
        try await keep(try form("CD"), "form-on-break")
        try await keep(try form("AB"), "form-paged")
        try await keep(try form("QU"), "form-no-app")
        try stage.show(try form("AB"), text: .accessibility5)
        try await stage.keep("form-paged-dark-1024-largest-text")
        try stage.show(try form("AB"), on: .largest)
        try await stage.keep("form-paged-dark-1376")

        let paged = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == "WM" })
        let onPosition = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == "MW" })
        try await keep(NavigationStack { PagingView(target: .team(paged)) }.environmentObject(viewModel), "form-team-paged")
        try await keep(
            NavigationStack { PagingView(target: .team(onPosition)) }.environmentObject(viewModel), "form-team-on-position"
        )
        for (team, name) in [(paged, "form-team-paged"), (onPosition, "form-team-on-position")] {
            try stage.show(NavigationStack { PagingView(target: .team(team)) }.environmentObject(viewModel), text: .accessibility5)
            try await stage.keep("\(name)-dark-1024-largest-text")
        }
    }

    func testPlanForms() async throws {
        server.board = Invented.main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        try await keep(PlanView().environmentObject(viewModel), "plan-new")
        try stage.show(PlanView().environmentObject(viewModel), text: .accessibility5)
        try await stage.keep("plan-new-dark-1024-largest-text")

        let hole = try XCTUnwrap(viewModel.plannedPositions.first { $0.controllerInitials == nil })
        let assign = NavigationStack { AssignPlanView(plan: hole) }.environmentObject(viewModel)
        try await keep(assign, "plan-assign")
        try await keep(
            NavigationStack { AssignPlanView(plan: hole, picked: "YZ") }.environmentObject(viewModel), "plan-assign-no-app"
        )
        try stage.show(assign, text: .accessibility5)
        try await stage.keep("plan-assign-dark-1024-largest-text")
    }

    /// Five columns with holes, an area without a layout, and more rows than the form has room for.
    func testPositionGrids() async throws {
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        func pictures(_ view: some View, _ name: String) async throws {
            try await keep(view.environmentObject(viewModel), name)
            try stage.show(view.environmentObject(viewModel), on: .largest)
            try await stage.keep("\(name)-dark-1376")
            try stage.show(view.environmentObject(viewModel), text: .accessibility5)
            try await stage.keep("\(name)-dark-1024-largest-text")
        }
        func form(_ initials: String) throws -> some View {
            let person = try XCTUnwrap(viewModel.getController(withInitials: initials))
            return NavigationStack { PagingView(target: .controller(person)) }
        }
        func teamForm() throws -> some View {
            let team = try XCTUnwrap(viewModel.teamUnits.first)
            return NavigationStack { PagingView(target: .team(team)) }
        }
        server.board = Invented.laidOut(at: now)
        await viewModel.refresh()
        try await pictures(try form("AB"), "grid-form-five-columns")
        try await pictures(try form("CD"), "grid-form-no-layout")
        try await pictures(PlanView(), "grid-plan-two-areas")
        server.board = Invented.sevenRows(at: now)
        await viewModel.refresh()
        try await pictures(try teamForm(), "grid-form-seven-rows")
        try await pictures(PlanView(), "grid-plan-seven-rows")
    }

    func testTeamsAndMessages() async throws {
        server.board = Invented.main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        try await keep(PairTeamView().environmentObject(viewModel), "teams")
        // The teams are below the chips there, and off the picture.
        try stage.show(PairTeamView().environmentObject(viewModel), on: .largest)
        try await stage.keep("teams-dark-1376")
        let paged = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == "WM" })
        try await keep(SplitTeamButton(unit: paged, asking: true) { _ in }, "split-question")

        server.write = .http(200, """
            [{"id":1,"text":"Call the desk","phoneNumber":"555-0100","sortOrder":1},
             {"id":2,"text":"Briefing in the break room in ten minutes","phoneNumber":null,"sortOrder":2},
             {"id":3,"text":"Overtime is available tonight","phoneNumber":null,"sortOrder":3}]
            """)
        try await keep(MessagesView().environmentObject(viewModel), "messages", settling: 0.6)
        server.write = .http(200, "[]")
        try await keep(MessagesView().environmentObject(viewModel), "messages-none", settling: 0.6)
        server.write = .offline
        try await keep(MessagesView().environmentObject(viewModel), "messages-no-connection", settling: 0.6)
        server.write = .ok
    }

    func testSigningPeopleInAndOut() async throws {
        server.board = Invented.main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { [now] in now })
        await viewModel.refresh()
        try await keep(SignInScreen().environmentObject(viewModel), "sign-in", settling: 0.6)
        try await keep(SignOutScreen().environmentObject(viewModel), "sign-out")
        try stage.show(SignOutScreen().environmentObject(viewModel), text: .accessibility5)
        try await stage.keep("sign-out-dark-1024-largest-text")

        server.board = Invented.large(at: now)
        await viewModel.refresh()
        try await keep(SignInScreen().environmentObject(viewModel), "sign-in-large", settling: 0.6)
        try await keep(SignOutScreen().environmentObject(viewModel), "sign-out-large")
    }

    func testEnrollingUpdatingAndAppearance() async throws {
        let session = SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore()))
        try await keep(EnrollmentScreen().environmentObject(session), "enroll")
        session.loginError = "Enrollment was interrupted. Please try again."
        try await keep(EnrollmentScreen().environmentObject(session), "enroll-error")
        try stage.show(EnrollmentScreen().environmentObject(session), text: .accessibility5)
        try await stage.keep("enroll-error-dark-1024-largest-text")
        try await keep(UpgradeRequiredScreen(), "update-required")
        try await keep(ThemeChangerScreen(screenBrightness: .constant(1)), "appearance")
    }

    // MARK: - Helpers

    private func showBoard(
        clock: MovableClock, on screen: ScreenSize = .smallest, scheme: ColorScheme = .dark,
        text: DynamicTypeSize = .large
    ) throws {
        // The board picks its own theme from this setting.
        UserDefaults.standard.set(scheme == .dark ? "Dark" : "Light", forKey: "user_theme")
        let home = HomeScreen(api: server.makeClient(), now: { clock.now })
            .environmentObject(SessionStore(auth: AuthManager(oauth: UnusedOAuth(), store: EmptyTokenStore())))
        try stage.show(home, on: screen, scheme: scheme, text: text)
    }

    private func waitForBoard() async throws {
        let before = server.boardFetches.count
        for _ in 0..<600 where server.boardFetches.count == before { try await Task.sleep(nanoseconds: 5_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
    }

    private func board(
        _ name: String, on screen: ScreenSize = .smallest, scheme: ColorScheme = .dark,
        text: DynamicTypeSize = .large, waitsForBoard: Bool = true
    ) async throws {
        try showBoard(clock: MovableClock(now), on: screen, scheme: scheme, text: text)
        if waitsForBoard { try await waitForBoard() }
        try await stage.keep(name)
    }

    /// Dark and light on the smallest iPad.
    private func keep(_ view: some View, _ name: String, settling: TimeInterval = 0) async throws {
        for (scheme, word) in [(ColorScheme.dark, "dark"), (.light, "light")] {
            try stage.show(view, scheme: scheme)
            if settling > 0 { try await Task.sleep(nanoseconds: UInt64(settling * 1_000_000_000)) }
            try await stage.keep("\(name)-\(word)-1024")
        }
    }
}

// MARK: - Invented facilities

/// Nobody here exists. Initials and names are made up.
enum Invented {
    enum Acknowledged { case nothing, time, all }

    static func person(
        _ initials: String, _ name: String, _ status: String, minutes: Int = 30, at now: Date,
        page: String? = nil, for position: String? = nil, acknowledged: Acknowledged = .nothing,
        on at: String? = nil, app: Bool = true, area: String = "A"
    ) -> String {
        var fields = [
            #""initials":"\#(initials)","name":"\#(name)","status":"\#(status)","registered":\#(app),"area":"\#(area)""#,
            #""rev":"\#(initials)-\#(status)""#,
        ]
        if status != "NOT_SIGNED_IN" {
            fields.append(#""atTime":"\#(stamp(now.addingTimeInterval(Double(-minutes * 60))))""#)
            fields.append(#""signInTime":"\#(stamp(now.addingTimeInterval(Double(-(minutes + 95) * 60))))""#)
        }
        if let page {
            let forPosition = position.map { #","forPosition":"\#($0)""# } ?? ""
            fields.append(
                #""beBack":{"time":"\#(page)","acknowledged":\#(acknowledged == .all),"#
                    + #""timeAcknowledged":\#(acknowledged != .nothing),"#
                    + #""positionAcknowledged":\#(acknowledged == .all)\#(forPosition)}"#
            )
        }
        if let at { fields.append(#""position":"\#(at)""#) }
        return "{\(fields.joined(separator: ","))}"
    }

    private static func stamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    private static func facility(
        _ name: String, areas: [(name: String, positions: [String], people: [String])], teams: [String] = [],
        plans: [String] = [], layouts: [String: [[String?]]] = [:]
    ) -> StubResponse {
        let areasJSON = areas.map { area in
            let layout = layouts[area.name].map { #""layout":\#(String(decoding: try! JSONEncoder().encode($0), as: UTF8.self)),"# } ?? ""
            let positions = area.positions.map { "\"\($0)\"" }.joined(separator: ",")
            return #"{"name":"\#(area.name)","positions":[\#(positions)],\#(layout)"controllers":[\#(area.people.joined(separator: ","))]}"#
        }
        return .http(200, """
            {"name":"\(name)","areas":[\(areasJSON.joined(separator: ","))],
            "trainingTeams":[\(teams.joined(separator: ","))],
            "plannedPositions":[\(plans.joined(separator: ","))]}
            """)
    }

    static let offDuty = [
        ("BX", "Bryn Oxley"), ("DV", "Dale Verrin"), ("FY", "Fern Yarrow"), ("HK", "Hollis Kemble"),
        ("LQ", "Lane Quimby"), ("NU", "Nico Umber"), ("PZ", "Perrin Zade"), ("TC", "Tamsin Corrie"),
    ]

    /// 8 positions, 15 people signed in: one page late and unanswered, one acknowledged, one
    /// with a new position after the time was acknowledged, people without the app, a team
    /// paged whose trainee has none, a team on position, a plan nobody is assigned to.
    static func main(at now: Date) -> StubResponse {
        func p(
            _ initials: String, _ name: String, _ status: String, _ minutes: Int, page: String? = nil,
            for position: String? = nil, acknowledged: Acknowledged = .nothing, on at: String? = nil, app: Bool = true
        ) -> String {
            person(initials, name, status, minutes: minutes, at: now, page: page, for: position,
                   acknowledged: acknowledged, on: at, app: app)
        }
        return facility(
            "Testfield",
            areas: [(
                "A", ["LC1", "LC2", "GC1", "GC2", "CD", "FD", "DR1", "DR2"],
                [
                    p("OP", "Odell Prewitt", "ON_POSITION", 64, on: "LC1"),
                    p("MW", "Mara Wexley", "ON_POSITION", 25, on: "LC2"),
                    p("GH", "Gideon Harrow", "ON_POSITION", 25, on: "LC2"),
                    p("RT", "Rhea Tolland", "ON_POSITION", 47, on: "GC1"),
                    p("SV", "Soren Vance-Whitlock", "ON_POSITION", 130, on: "FD"),
                    p("JN", "Juno Nettle", "ON_POSITION", 12, on: "DR1"),
                    p("KE", "Kit Ellery", "ON_POSITION", 31, on: "CD"),
                    p("AB", "Alexandria Bartholomew-Kensington", "PAGED_BACK", 55, page: "10:00", for: "LC2"),
                    p("EF", "Emery Fallon", "PAGED_BACK", 48, page: "10:15", for: "GC1", acknowledged: .all),
                    p("IJ", "Ines Jarrow", "PAGED_BACK", 41, page: "10:20", for: "DR2", acknowledged: .time),
                    p("QU", "Quill Underhay", "PAGED_BACK", 38, page: "ASAP", for: "FD", app: false),
                    p("WM", "Wren Marlow", "PAGED_BACK", 33, page: "10:20", for: "LC1"),
                    p("HD", "Hale Dunmore", "PAGED_BACK", 33, page: "10:20", for: "LC1", app: false),
                    p("CD", "Cass Dorran", "AVAILABLE", 20),
                    p("YZ", "Yael Zeller", "AVAILABLE", 6, app: false),
                ] + offDuty.map { person($0.0, $0.1, "NOT_SIGNED_IN", at: now) }
            )],
            teams: [BoardJSON.team(3, "WM", "HD"), BoardJSON.team(4, "MW", "GH")],
            plans: [BoardJSON.plan(7, "GC2", "10:30"), BoardJSON.plan(8, "LC2", "10:00", controller: "AB")]
        )
    }

    /// `main` after these people were taken off position, one after the other. Their Undo is
    /// still offered, for `undoTime`.
    @MainActor
    static func takingOff(
        _ initials: [String], at now: Date, undoTime: TimeInterval = 600, server: StubServer
    ) async throws -> PagingViewModel {
        let names = ["OP": ("Odell Prewitt", 64, "LC1"), "RT": ("Rhea Tolland", 47, "GC1")]
        server.board = main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { now }, undoTime: undoTime)
        await viewModel.refresh()
        for who in initials {
            let (name, minutes, position) = try XCTUnwrap(names[who])
            guard case .http(let status, let json, _) = server.board else { throw XCTSkip("unreachable") }
            let after = json.replacingOccurrences(
                of: person(who, name, "ON_POSITION", minutes: minutes, at: now, on: position),
                with: person(who, name, "AVAILABLE", minutes: 0, at: now)
            )
            XCTAssertNotEqual(after, json)
            server.onWrite = { [server] in server.board = .http(status, after) }
            await viewModel.perform(.moveOffPosition(.controller(try XCTUnwrap(viewModel.getController(withInitials: who)))))
            await viewModel.refresh()
            server.onWrite = nil
        }
        return viewModel
    }

    /// `main` after MW and GH were split, which took GH off LC2.
    @MainActor
    static func splittingOnLC2(at now: Date, server: StubServer) async throws -> PagingViewModel {
        server.board = main(at: now)
        let viewModel = PagingViewModel(api: server.makeClient(), now: { now }, undoTime: 600)
        await viewModel.refresh()
        guard case .http(let status, let json, _) = server.board else { throw XCTSkip("unreachable") }
        let after = json
            .replacingOccurrences(
                of: person("GH", "Gideon Harrow", "ON_POSITION", minutes: 25, at: now, on: "LC2"),
                with: person("GH", "Gideon Harrow", "AVAILABLE", minutes: 0, at: now)
            )
            .replacingOccurrences(of: "," + BoardJSON.team(4, "MW", "GH"), with: "")
        server.write = .http(200, #"{"seen":{"people":{"MW":"MW-ON_POSITION","GH":"GH-AVAILABLE"}}}"#)
        server.onWrite = { [server] in server.board = .http(status, after) }
        await viewModel.perform(.splitTeam(try XCTUnwrap(viewModel.teamUnits.first { $0.id == 4 })))
        await viewModel.refresh()
        server.onWrite = nil
        server.write = .ok
        XCTAssertEqual(viewModel.undoOffers.map(\.off.title), ["GH is off LC2"])
        return viewModel
    }

    /// `main` after OP was taken off LC1 and put back with Undo.
    @MainActor
    static func puttingBackOP(keepingTheTime: Bool, at now: Date, server: StubServer) async throws -> PagingViewModel {
        let viewModel = try await takingOff(["OP"], at: now, server: server)
        guard case .http(let status, let json, _) = main(at: now) else { throw XCTSkip("unreachable") }
        let on = person("OP", "Odell Prewitt", "ON_POSITION", minutes: 64, at: now, on: "LC1")
        let again = person("OP", "Odell Prewitt", "ON_POSITION", minutes: 0, at: now, on: "LC1")
        let back = keepingTheTime ? json : json.replacingOccurrences(of: on, with: again)
        XCTAssertEqual(back == json, keepingTheTime)
        server.onWrite = { [server] in server.board = .http(status, back) }
        await viewModel.undo(try XCTUnwrap(viewModel.undoOffers.first))
        await viewModel.refresh()
        server.onWrite = nil
        return viewModel
    }

    /// 15 positions in two areas, 25 people signed in.
    static func large(at now: Date) -> StubResponse {
        let north = ["LC1", "LC2", "LC3", "GC1", "GC2", "GC3", "CD", "FD"]
        let south = ["DR1", "DR2", "DR3", "AR1", "AR2", "TMU", "SUP"]
        let names = [
            ("AC", "Arlo Caine"), ("BD", "Blythe Darrow"), ("CE", "Corin Eastlake"), ("DF", "Delia Farrow"),
            ("EG", "Ellis Garrick"), ("FH", "Flora Hensley"), ("GI", "Gray Ingram"), ("HJ", "Hesper Jolley"),
            ("IK", "Ira Kestrel"), ("JL", "Joss Lindqvist"), ("KM", "Keir Mallory"), ("LN", "Lark Nyland"),
            ("MO", "Milo Orrin"), ("NP", "Nell Pascoe"), ("OQ", "Orla Quennell"), ("PR", "Pax Rennick"),
            ("QS", "Quinn Sorrel"), ("RU", "Rue Underwood"), ("SW", "Shay Winterbourne-Castellanos"),
            ("TX", "Tobin Xavier"), ("UY", "Una Yardley"), ("VZ", "Vale Zimmer"), ("WA", "Wilder Ashby"),
            ("XB", "Xan Brightwater"), ("YC", "Yara Colfax"),
        ]
        var northPeople: [String] = [], southPeople: [String] = []
        for (index, (initials, name)) in names.enumerated() {
            let area = index % 2 == 0 ? "North" : "South"
            let positions = index % 2 == 0 ? north : south
            let json: String
            switch index {
            case 0..<14:
                json = person(initials, name, "ON_POSITION", minutes: 8 + index * 11, at: now,
                              on: positions[(index / 2) % positions.count], area: area)
            case 14:
                json = person(initials, name, "PAGED_BACK", minutes: 70, at: now, page: "09:58", for: "LC3", area: area)
            case 15:
                json = person(initials, name, "PAGED_BACK", minutes: 66, at: now, page: "10:02", for: "DR3",
                              acknowledged: .all, area: area)
            case 16:
                json = person(initials, name, "PAGED_BACK", minutes: 61, at: now, page: "ASAP", for: "GC3", area: area)
            case 17:
                json = person(initials, name, "PAGED_BACK", minutes: 58, at: now, page: "SOON", app: false, area: area)
            case 18:
                json = person(initials, name, "PAGED_BACK", minutes: 52, at: now, page: "10:15", for: "LC1",
                              acknowledged: .time, area: area)
            case 19:
                json = person(initials, name, "PAGED_BACK", minutes: 50, at: now, page: "10:15", for: "AR1",
                              acknowledged: .all, app: false, area: area)
            case 20, 21:
                json = person(initials, name, "PAGED_BACK", minutes: 44, at: now, page: "10:25", for: "GC1",
                              acknowledged: index == 20 ? .all : .nothing, area: "North")
            default:
                json = person(initials, name, "AVAILABLE", minutes: 40 - index, at: now, app: index != 23, area: area)
            }
            if json.contains(#""area":"North""#) { northPeople.append(json) } else { southPeople.append(json) }
        }
        northPeople += offDuty.prefix(4).map { person($0.0, $0.1, "NOT_SIGNED_IN", at: now, area: "North") }
        southPeople += offDuty.suffix(4).map { person($0.0, $0.1, "NOT_SIGNED_IN", at: now, area: "South") }
        return facility(
            "Testfield",
            areas: [("North", north, northPeople), ("South", south, southPeople)],
            teams: [BoardJSON.team(5, "UY", "VZ"), BoardJSON.team(6, "AC", "CE")],
            plans: [
                BoardJSON.plan(11, "TMU", "10:40"), BoardJSON.plan(12, "LC2", "ASAP"),
                BoardJSON.plan(13, "LC3", "09:58", controller: "OQ"),
            ]
        )
    }

    /// An area with a grid five wide with holes, and one without a grid. Two are paged, and a team.
    static func laidOut(at now: Date) -> StubResponse {
        let layout: [[String?]] = [
            ["LC1", "LC2", "LC3"], ["GC1", "GC2", nil, nil, "TMU/CI"], [nil, "CD", "FD/CD"], ["SUP"],
        ]
        return facility("Testfield", areas: [
            ("North", layout.joined().compactMap { $0 }, [
                person("AB", "Alexandria Bartholomew-Kensington", "PAGED_BACK", minutes: 55, at: now, page: "10:20", for: "TMU/CI",
                       area: "North"),
            ] + team(at: now, for: "LC3", area: "North")),
            ("South", ["DR1", "DR2", "DR3", "AR1", "AR2", "AR3"], [
                person("CD", "Cass Dorran", "PAGED_BACK", minutes: 20, at: now, page: "10:20", for: "AR2", area: "South"),
            ]),
        ], teams: [BoardJSON.team(3, "WM", "HD")], layouts: ["North": layout])
    }

    /// 20 positions in seven rows.
    static func sevenRows(at now: Date) -> StubResponse {
        let layout: [[String?]] = [
            ["LC1", "LC2", "LC3", nil, "SUP"], ["GC1", "GC2", "GC3"], ["CD", "FD", nil, "TMU"], ["DR1", "DR2", "DR3"],
            [nil, "DR4", "DR5"], ["AR1", "AR2"], ["AR3", "AR4", "AR5"],
        ]
        return facility("Testfield", areas: [(
            "A", layout.joined().compactMap { $0 }, team(at: now, for: "LC1", area: "A")
        )], teams: [BoardJSON.team(3, "WM", "HD")], layouts: ["A": layout])
    }

    /// WM instructs HD, who has no app.
    private static func team(at now: Date, for position: String, area: String) -> [String] {
        [("WM", "Wren Marlow", true), ("HD", "Hale Dunmore", false)].map { initials, name, app in
            person(initials, name, "PAGED_BACK", minutes: 33, at: now, page: "10:20", for: position, app: app, area: area)
        }
    }

    /// Nobody is paged and nothing is planned.
    static func quiet(at now: Date) -> StubResponse {
        facility("Testfield", areas: [(
            "A", ["LC1", "LC2", "GC1", "GC2", "CD", "FD", "DR1", "DR2"],
            [
                person("OP", "Odell Prewitt", "ON_POSITION", minutes: 64, at: now, on: "LC1"),
                person("RT", "Rhea Tolland", "ON_POSITION", minutes: 47, at: now, on: "GC1"),
                person("SV", "Soren Vance-Whitlock", "ON_POSITION", minutes: 130, at: now, on: "FD"),
                person("JN", "Juno Nettle", "ON_POSITION", minutes: 12, at: now, on: "DR1"),
                person("KE", "Kit Ellery", "ON_POSITION", minutes: 31, at: now, on: "CD"),
                person("AB", "Alexandria Bartholomew-Kensington", "AVAILABLE", minutes: 55, at: now),
                person("EF", "Emery Fallon", "AVAILABLE", minutes: 48, at: now),
                person("CD", "Cass Dorran", "AVAILABLE", minutes: 20, at: now),
                person("YZ", "Yael Zeller", "AVAILABLE", minutes: 6, at: now, app: false),
            ]
        )])
    }

    /// Nobody has signed in yet.
    static func nobody() -> StubResponse {
        facility("Testfield", areas: [(
            "A", ["LC1", "LC2", "GC1", "GC2", "CD", "FD", "DR1", "DR2"],
            offDuty.map { person($0.0, $0.1, "NOT_SIGNED_IN", at: Date()) }
        )])
    }
}
