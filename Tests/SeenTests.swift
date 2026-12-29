//
//  SeenTests.swift
//  ComeOnBackPagerTests
//
//  Every write says what was on screen when it was decided (`seen`), so that the server can
//  refuse it if a colleague was faster, and never does the same thing twice.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class SeenTests: XCTestCase {
    private var server: StubServer!
    private var viewModel: PagingViewModel!
    private var clock: Date!

    override func setUp() async throws {
        server = StubServer()
        clock = localTime(10, 0)
        viewModel = PagingViewModel(api: server.makeClient(), now: { [unowned self] in clock }, noticeDelay: 0.05)
    }

    private func person(_ initials: String) throws -> Controller {
        try XCTUnwrap(viewModel.getController(withInitials: initials))
    }

    private func team(_ id: Int) throws -> TeamUnit {
        try XCTUnwrap(viewModel.teamUnits.first { $0.id == id })
    }

    private func plan(_ id: Int) throws -> PlannedPosition {
        try XCTUnwrap(viewModel.plannedPositions.first { $0.id == id })
    }

    /// AB fills plan 7, team 3 fills plan 8, and nobody plan 9.
    private func everything(withRevs: Bool = true) -> StubResponse {
        func rev(_ text: String) -> String? { withRevs ? text : nil }
        func one(_ initials: String, _ status: String, page: String? = nil, for position: String? = nil, on at: String? = nil) -> String {
            BoardJSON.controller(initials, status, page: page, for: position, on: at, rev: rev(initials.lowercased()))
        }
        return BoardJSON.board(
            controllers: [
                one("AB", "PAGED_BACK", page: "10:10", for: "LC2"), one("CD", "AVAILABLE"), one("EF", "AVAILABLE"),
                one("OP", "ON_POSITION", on: "LC1"), one("ZZ", "NOT_SIGNED_IN"),
                one("WM", "PAGED_BACK", page: "10:20", for: "LC1"), one("HD", "PAGED_BACK", page: "10:20", for: "LC1"),
            ],
            teams: [BoardJSON.team(3, "WM", "HD")],
            plans: [
                BoardJSON.plan(7, "LC2", "10:10", controller: "AB", rev: rev("p7")),
                BoardJSON.plan(8, "LC1", "10:20", team: 3, rev: rev("p8")), BoardJSON.plan(9, "GC1", "10:30", rev: rev("p9")),
            ],
            plansRev: rev("9")
        )
    }

    /// Every write there is, with everybody and every plan it touches.
    private func writes() throws -> [(ConsoleAction, people: [String], plans: [Int], plansRev: Bool)] {
        let ab = PageTarget.controller(try person("AB")), cd = PageTarget.controller(try person("CD"))
        let wmHD = PageTarget.team(try team(3))
        let later = BeBack(timeString: "10:40", forPosition: "GC2")
        return [
            (.page(ab, later), ["AB"], [7], false),
            (.page(cd, later), ["CD"], [], false),
            (.page(wmHD, later), ["WM", "HD"], [8], false),
            (.cancelPage(ab), ["AB"], [7], false),
            (.cancelPage(wmHD), ["WM", "HD"], [8], false),
            (.acknowledge(try person("AB")), ["AB"], [], false),
            (.moveOnPosition(ab, position: "LC2"), ["AB"], [7], false),
            (.moveOnPosition(wmHD, position: nil), ["WM", "HD"], [8], false),
            (.moveOffPosition(.controller(try person("OP"))), ["OP"], [], false),
            (.signIn([try person("ZZ")], attempt: UUID()), ["ZZ"], [], false),
            (.signOut([try person("AB"), try person("CD")], attempt: UUID()), ["AB", "CD"], [7], false),
            // The partner is still there afterwards, but no longer in a team.
            (.signOut([try person("WM")], attempt: UUID()), ["WM", "HD"], [8], false),
            (.pairTeam(ojti: try person("CD"), trainee: try person("EF")), ["CD", "EF"], [], false),
            (.splitTeam(try team(3)), ["WM", "HD"], [8], false),
            (.createPlan(position: "DR1", time: "10:50", existing: nil, overwrite: false, attempt: UUID()), [], [], true),
            (.createPlan(position: "LC1", time: "10:50", existing: try plan(8), overwrite: true, attempt: UUID()),
             ["WM", "HD"], [8], true),
            (.assignPlan(try plan(9), to: cd), ["CD"], [9], false),
            (.assignPlan(try plan(9), to: ab), ["AB"], [7, 9], false),
            (.assignPlan(try plan(9), to: wmHD), ["WM", "HD"], [8, 9], false),
            // Filled already: the server wants to know by whom.
            (.assignPlan(try plan(7), to: cd), ["AB", "CD"], [7], false),
            (.adoptPlan(try plan(9), by: try person("AB"), page: BeBack(timeString: "10:10", forPosition: "LC2")),
             ["AB"], [7, 9], false),
            (.cancelPlan(try plan(9)), [], [9], false),
            (.cancelPlan(try plan(8)), ["WM", "HD"], [8], false),
        ]
    }

    func testEveryWriteListsEverybodyAndEveryPlanItTouches() async throws {
        server.board = everything()
        await viewModel.refresh()
        let count = try writes().count
        for index in 0..<count {
            try await setUp()
            server.board = everything()
            await viewModel.refresh()
            let (action, people, plans, plansRev) = try writes()[index]
            await viewModel.perform(action)
            var expected: [String: Any] = ["people": Dictionary(uniqueKeysWithValues: people.map { ($0, $0.lowercased()) })]
            if !plans.isEmpty { expected["plans"] = Dictionary(uniqueKeysWithValues: plans.map { ("\($0)", "p\($0)") }) }
            if plansRev { expected["plansRev"] = "9" }
            XCTAssertEqual(server.writes.first?.body["seen"] as? NSDictionary, expected as NSDictionary, action.summary)
        }
    }

    /// As in production before the server compares anything.
    func testAnOlderServerGetsWhatItAlwaysGot() async throws {
        server.board = everything(withRevs: false)
        await viewModel.refresh()
        let count = try writes().count
        for index in 0..<count {
            try await setUp()
            server.board = everything(withRevs: false)
            await viewModel.refresh()
            let action = try writes()[index].0
            let done = await viewModel.perform(action)
            XCTAssertTrue(done, action.summary)
            XCTAssertEqual(server.writes.count, 1, action.summary)
            XCTAssertNil(server.writes.first?.body["seen"], action.summary)
        }
    }

    // MARK: - The next tap

    private func board(_ controllers: String..., plans: [String] = [], version: Int? = nil) -> StubResponse {
        BoardJSON.board(controllers: controllers, plans: plans, version: version, plansRev: "9")
    }

    private let free = BoardJSON.controller("AB", "AVAILABLE", rev: "r1")

    func testTheNextTapNeedNotWaitForABoard() async throws {
        server.board = board(free)
        await viewModel.refresh()
        let ab = try person("AB")
        server.board = .offline
        server.write = .http(201, #"{"seen":{"people":{"AB":"r2"},"plans":{},"plansRev":"9"}}"#)
        await viewModel.perform(.page(.controller(ab), BeBack(timeString: "SOON")))
        server.write = .http(200, #"{"seen":{"people":{"AB":"r3"}}}"#)
        await viewModel.perform(.moveOnPosition(.controller(ab), position: "LC2"))
        await viewModel.perform(.signOut([ab], attempt: UUID()))
        XCTAssertEqual(server.writes.map { $0.body["seen"] as? NSDictionary }, [
            ["people": ["AB": "r1"]], ["people": ["AB": "r2"]], ["people": ["AB": "r3"]],
        ])
    }

    /// The server leaves out whoever had changed already: that has not been on this screen.
    func testNobodyIsTakenForSeenWhoWasLeftOutOfTheAnswer() async throws {
        server.board = board(free)
        await viewModel.refresh()
        let ab = try person("AB")
        server.board = .offline
        server.write = .http(201, #"{"seen":{"people":{}}}"#)
        await viewModel.perform(.page(.controller(ab), BeBack(timeString: "SOON")))
        await viewModel.perform(.moveOnPosition(.controller(ab), position: "LC2"))
        XCTAssertEqual(server.writes.last?.body["seen"] as? NSDictionary, ["people": ["AB": "r1"]])
    }

    // MARK: - A colleague was faster

    private func changed(_ controllers: String..., plans: [String] = []) -> StubResponse {
        .http(409, """
            {"error":{"code":"changed","message":"Changed since your board was last updated: AB. Nothing was done.",
            "current":{"controllers":[\(controllers.joined(separator: ","))],"trainingTeams":[],
            "plannedPositions":[\(plans.joined(separator: ","))]}}}
            """)
    }

    private func explanation(line: UInt = #line) throws -> String {
        let failure = try XCTUnwrap(viewModel.failures.first, line: line)
        return failure.explanation(viewModel.advice(for: failure))
    }

    func testARefusalSaysWhatChangedAlsoWithoutANewBoard() async throws {
        let paged = BoardJSON.controller("AB", "PAGED_BACK", page: "10:20", for: "LC1", rev: "r2")
        for boardAnswers in [true, false] {
            try await setUp()
            server.board = board(free)
            await viewModel.refresh()
            let ab = PageTarget.controller(try person("AB"))
            server.board = boardAnswers ? board(paged) : .offline
            server.write = changed(paged)

            let sent = await viewModel.perform(.page(ab, BeBack(timeString: "10:10", forPosition: "LC2")))

            XCTAssertFalse(sent)
            XCTAssertEqual(server.writes.count, 1, "Never repeated by itself")
            XCTAssertEqual(viewModel.failures.map(\.title), ["Not sent: page AB at 10:10 for LC2"])
            XCTAssertEqual(
                try explanation(), "Nothing was sent. AB has since been paged for 10:20 LC1. Check before doing anything more."
            )
            XCTAssertEqual(viewModel.advice(for: try XCTUnwrap(viewModel.failures.first)), .boardChanged)
            XCTAssertEqual(try person("AB").beBack?.stringValue, "10:20", "On screen at once")
        }
        // Then it is the supervisor's decision.
        server.write = .ok
        server.board = board(paged)
        let onPurpose = await viewModel.perform(
            .page(.controller(try person("AB")), BeBack(timeString: "10:10", forPosition: "LC2"))
        )
        XCTAssertTrue(onPurpose)
        XCTAssertEqual(server.writes.last?.body["seen"] as? NSDictionary, ["people": ["AB": "r2"]])
        XCTAssertTrue(viewModel.failures.isEmpty)
    }

    func testARefusalForSomethingThatLooksTheSameIsSaidToo() async throws {
        server.board = board(free)
        await viewModel.refresh()
        let same = BoardJSON.controller("AB", "AVAILABLE", rev: "r3")
        server.board = board(same)
        server.write = changed(same)
        await viewModel.perform(.moveOnPosition(.controller(try person("AB")), position: "LC2"))
        XCTAssertEqual(try explanation(), "Nothing was sent. AB has changed since. Check before doing anything more.")
        XCTAssertEqual(viewModel.advice(for: try XCTUnwrap(viewModel.failures.first)), .boardChanged)
    }

    func testARefusalAboutAPlanSaysWhatBecameOfIt() async throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE", rev: "cd")
        let cases: [([String], String)] = [
            ([], "The LC2 plan is gone"),
            ([BoardJSON.plan(7, "LC2", "10:30", controller: "CD", rev: "p7b")], "The LC2 plan has since been given to CD"),
            ([BoardJSON.plan(7, "LC2", "10:40", rev: "p7b")], "The LC2 plan is now for 10:40"),
            ([BoardJSON.plan(7, "LC2", "10:30", rev: "p7b")], "The LC2 plan has changed since"),
            ([BoardJSON.plan(8, "LC2", "10:30", rev: "p8")], "LC2 has another plan now"),
        ]
        for (plans, change) in cases {
            try await setUp()
            server.board = board(free, cd, plans: [BoardJSON.plan(7, "LC2", "10:30", rev: "p7")])
            await viewModel.refresh()
            server.board = board(free, cd, plans: plans)
            server.write = changed(free, plans: plans)
            await viewModel.perform(.assignPlan(try plan(7), to: .controller(try person("AB"))))
            XCTAssertEqual(try explanation(), "Nothing was sent. \(change). Check before doing anything more.")
        }
    }

    func testSomebodyWhoLeftTheRosterGoesFromTheBoardAtOnce() async throws {
        server.board = board(free, BoardJSON.controller("CD", "AVAILABLE", rev: "cd"))
        await viewModel.refresh()
        server.board = .offline
        server.write = changed()
        await viewModel.perform(.moveOnPosition(.controller(try person("AB")), position: "LC2"))
        XCTAssertNil(viewModel.getController(withInitials: "AB"))
        XCTAssertNotNil(viewModel.getController(withInitials: "CD"))
        XCTAssertEqual(viewModel.failures.first?.change, "AB is no longer on the board")
    }

    func testAPlanMadeMeanwhileIsSaidAndThenAskedAbout() async throws {
        server.board = board(free)
        await viewModel.refresh()
        let action = ConsoleAction.createPlan(
            position: "LC2", time: "10:50", existing: nil, overwrite: false, attempt: UUID()
        )
        server.board = board(free, plans: [BoardJSON.plan(7, "LC2", "10:30", rev: "p7")])
        server.write = changed()
        await viewModel.perform(action)
        XCTAssertEqual(try explanation(), "Nothing was sent. There is now a plan for LC2 at 10:30. Check before doing anything more.")
    }

    func testATeamMadeOrSplitMeanwhileIsNamed() async throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE", rev: "cd")
        let team = BoardJSON.team(3, "AB", "CD")
        server.board = board(free, cd)
        await viewModel.refresh()
        let pair = ConsoleAction.pairTeam(ojti: try person("CD"), trainee: try person("AB"))
        server.board = BoardJSON.board(controllers: [free, cd], teams: [team])
        server.write = changed(free, cd)
        await viewModel.perform(pair)
        XCTAssertEqual(viewModel.failures.first?.change, "AB and CD are now a team")

        let page = ConsoleAction.page(.team(try self.team(3)), BeBack(timeString: "SOON"))
        server.board = board(free, cd)
        await viewModel.perform(page)
        XCTAssertEqual(viewModel.failure(for: page)?.change, "AB and CD are no longer a team")
    }

    // MARK: - A lost answer

    /// Pages AB as the server does: never on an old `rev`, and never twice for one request.
    private final class OnePerson: @unchecked Sendable {
        private let lock = NSLock()
        private var rev = 1, page: String?, wasPaged = 0
        var pagesSent: Int { lock.withLock { wasPaged } }

        var board: String {
            lock.withLock { page.map { BoardJSON.controller("AB", "PAGED_BACK", page: $0, for: "LC2", minute: rev, rev: "r\(rev)") }
                ?? BoardJSON.controller("AB", "AVAILABLE", rev: "r\(rev)") }
        }
        func page(_ request: RecordedRequest) -> StubResponse {
            lock.withLock {
                let time = request.body["time"] as? String
                let seen = ((request.body["seen"] as? NSDictionary)?["people"] as? NSDictionary)?["AB"] as? String
                if seen == "r\(rev)" {
                    (rev, page, wasPaged) = (rev + 1, time, wasPaged + 1)
                    return .http(201, #"{"seen":{"people":{"AB":"r\#(rev)"}}}"#)
                }
                if page == time { return .http(201, #"{"seen":{"people":{}}}"#) }
                return .error(409, code: "changed", message: "Changed since. Nothing was done.")
            }
        }
        func cancel() { lock.withLock { (rev, page) = (rev + 1, nil) } }
    }

    func testTryingAgainMinutesLaterNeverPagesTwice() async throws {
        enum Fate: CaseIterable { case neverArrived, arrived, arrivedAndCancelled }
        for fate in Fate.allCases {
            for boardIsBack in [true, false] {
                try await setUp()
                let api = OnePerson()
                server.board = BoardJSON.board(controllers: [api.board], version: 1)
                await viewModel.refresh()
                let action = ConsoleAction.page(.controller(try person("AB")), BeBack(timeString: "ASAP", forPosition: "LC2"))
                server.board = .offline
                server.answerWrite = { request in
                    if fate != .neverArrived { _ = api.page(request) }
                    return .offline
                }
                await viewModel.perform(action)
                XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page AB ASAP for LC2"])
                if fate == .arrivedAndCancelled { api.cancel() }

                clock.addTimeInterval(5 * 60)
                server.answerWrite = { api.page($0) }
                // Others have been busy meanwhile, so the board as a whole is another one.
                server.board = BoardJSON.board(controllers: [api.board], version: 7)
                if boardIsBack { await viewModel.refresh() }
                if let failure = viewModel.failures.first { await viewModel.retry(failure) }

                let name = "\(fate), board back first: \(boardIsBack)"
                XCTAssertEqual(api.pagesSent, 1, name)
                let bodies = server.writes.map(\.body)
                XCTAssertTrue(bodies.allSatisfy { $0 == bodies[0] }, "\(name): another request than the first")
                if fate == .arrivedAndCancelled {
                    XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page AB ASAP for LC2"], name)
                } else {
                    XCTAssertEqual(viewModel.failures, [], name)
                }
            }
        }
    }

    /// The board can't show it: it was asked for just before.
    func testARetryRefusedByTheServerKeepsTheDoubt() async throws {
        server.board = board(free, version: 1)
        await viewModel.refresh()
        server.write = .offline
        await viewModel.perform(.page(.controller(try person("AB")), BeBack(timeString: "ASAP", forPosition: "LC2")))
        let later = BoardJSON.controller("AB", "PAGED_BACK", page: "10:30", rev: "r3")
        server.write = changed(later)
        server.onWrite = { [server, later] in server!.board = BoardJSON.board(controllers: [later], version: 3) }
        await viewModel.retry(try XCTUnwrap(viewModel.failures.first))
        XCTAssertEqual(server.writes.count, 2)
        XCTAssertEqual(viewModel.failures.map(\.title), ["May not have gone out: page AB ASAP for LC2"])
        XCTAssertEqual(
            try explanation(), "Nothing was sent now. The first try may have gone through before this changed. "
                + "AB has since been paged for 10:30. Check before doing anything more."
        )
    }

    /// Another write from here must not turn the old request into a new one.
    func testARetrySendsWhatWasSeenThenNotWhatIsKnownSince() async throws {
        server.board = board(free, version: 1)
        await viewModel.refresh()
        let ab = PageTarget.controller(try person("AB"))
        server.write = .offline
        server.board = .offline
        await viewModel.perform(.page(ab, BeBack(timeString: "ASAP", forPosition: "LC2")))
        server.write = .http(200, #"{"seen":{"people":{"AB":"r2"}}}"#)
        await viewModel.perform(.signOut([try person("AB")], attempt: UUID()))
        server.board = board(free, version: 1)
        await viewModel.retry(try XCTUnwrap(viewModel.failures.first))
        XCTAssertEqual(server.writes.map { $0.body["seen"] as? NSDictionary }, Array(repeating: ["people": ["AB": "r1"]], count: 3))
    }

    /// The same page once more, on purpose: the board shows it by when it was sent.
    func testAPageRepeatedOnPurposeShowsOnTheBoard() async throws {
        func paged(at sent: String, rev: String) -> String {
            BoardJSON.controller("AB", "PAGED_BACK", page: "ASAP", for: "LC2", rev: rev, sent: .init(at: sent))
        }
        server.board = board(paged(at: "2026-01-15T10:00:00+00:00", rev: "r1"), version: 1)
        await viewModel.refresh()
        server.write = .offline
        let after = board(paged(at: "2026-01-15T10:01:00+00:00", rev: "r2"), version: 2)
        server.onWrite = { [server] in server!.board = after }
        let sent = await viewModel.perform(.page(.controller(try person("AB")), BeBack(timeString: "ASAP", forPosition: "LC2")))
        XCTAssertTrue(sent)
        XCTAssertEqual(viewModel.failures, [])
    }

    /// The prompt after a page that only the board confirmed: AB has another `rev` by then.
    func testLinkingAfterAPageSendsThePersonAsPaged() async throws {
        let hole = BoardJSON.plan(7, "LC2", "ASAP", rev: "p7")
        server.board = board(free, plans: [hole])
        await viewModel.refresh()
        server.write = .offline
        let paged = board(BoardJSON.controller("AB", "PAGED_BACK", page: "ASAP", for: "LC2", rev: "r2"), plans: [hole])
        server.onWrite = { [server] in server!.board = paged }
        await viewModel.perform(.page(.controller(try person("AB")), BeBack(timeString: "ASAP", forPosition: "LC2")))
        let prompt = try XCTUnwrap(viewModel.planPrompts.first)
        guard case .controller(let controller) = prompt.target else { return XCTFail("Expected a controller") }
        server.write = .ok
        await viewModel.resolve(prompt, with: .adoptPlan(prompt.plan, by: controller, page: prompt.page))
        XCTAssertEqual(server.writes.last?.body["seen"] as? NSDictionary, ["people": ["AB": "r2"], "plans": ["7": "p7"]])
    }

    // MARK: - Answers that arrive late

    /// AB's page is refused, a colleague cancels theirs, and this board has that before the refusal.
    func testARefusalThatArrivesLateDoesNotBringBackAnOlderBoard() async throws {
        func ab(_ status: String, page: String? = nil, rev: String) -> String { BoardJSON.controller("AB", status, page: page, rev: rev) }
        server.board = board(free, version: 1)
        await viewModel.refresh()
        let gate = DispatchSemaphore(value: 0)
        server.writeGate = gate
        server.write = changed(ab("PAGED_BACK", page: "10:20", rev: "r2"))
        let target = PageTarget.controller(try person("AB"))
        let page = Task { await viewModel.perform(.page(target, BeBack(timeString: "10:10"))) }
        while server.writes.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        server.board = board(ab("AVAILABLE", rev: "r3"), version: 3)
        await viewModel.refresh()
        server.board = .offline // so that nothing repairs it at once
        gate.signal()
        _ = await page.value

        XCTAssertEqual(try person("AB").rev, "r3")
        XCTAssertEqual(try person("AB").status, .AVAILABLE)
    }

    /// The part of the board in a refusal has no version, so the next fetch must bring it whole.
    func testTheBoardAfterARefusalIsFetchedWhole() async throws {
        server.board = board(free, version: 1)
        await viewModel.refresh()
        server.board = .offline
        server.write = changed(BoardJSON.controller("AB", "PAGED_BACK", page: "10:20", rev: "r2"))
        await viewModel.perform(.page(.controller(try person("AB")), BeBack(timeString: "10:10")))
        XCTAssertEqual(try person("AB").beBack?.stringValue, "10:20")
        server.board = board(free, version: 1)
        await viewModel.refresh()
        XCTAssertNil(try XCTUnwrap(server.boardFetches.last).ifNoneMatch)
    }

    /// Two fetches at once: the one asked for later was answered from the older board.
    func testAFetchAnsweredFromAnOlderBoardIsNotShown() async throws {
        func timed(_ rev: String, _ version: Int, _ second: String) -> StubResponse {
            BoardJSON.board(controllers: [BoardJSON.controller("AB", "AVAILABLE", rev: rev)], version: version,
                            serverTime: "Thu, 15 Jan 2026 10:00:\(second) GMT")
        }
        let firstGate = DispatchSemaphore(value: 0), secondGate = DispatchSemaphore(value: 0)
        (server.board, server.boardGate) = (timed("newer", 2, "09"), firstGate)
        let first = Task { await viewModel.refresh() }
        while server.boardFetches.count < 1 { try await Task.sleep(nanoseconds: 1_000_000) }
        (server.board, server.boardGate) = (timed("older", 1, "05"), secondGate)
        let second = Task { await viewModel.refresh() }
        while server.boardFetches.count < 2 { try await Task.sleep(nanoseconds: 1_000_000) }
        firstGate.signal()
        _ = await first.value
        secondGate.signal()
        _ = await second.value
        XCTAssertEqual(try person("AB").rev, "newer")
    }

    /// An accepted page, and a colleague's change that this board shows before the answer.
    func testAnAcceptedAnswerThatArrivesLateLeavesTheNewerBoard() async throws {
        server.board = board(free, version: 1)
        await viewModel.refresh()
        let gate = DispatchSemaphore(value: 0)
        server.writeGate = gate
        server.write = .http(201, #"{"seen":{"people":{"AB":"r2"},"plans":{}}}"#)
        let target = PageTarget.controller(try person("AB"))
        let page = Task { await viewModel.perform(.page(target, BeBack(timeString: "10:10"))) }
        while server.writes.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        server.board = board(BoardJSON.controller("AB", "AVAILABLE", rev: "r3"), version: 3)
        await viewModel.refresh()
        server.board = .offline
        gate.signal()
        _ = await page.value
        XCTAssertEqual(try person("AB").rev, "r3")
        server.writeGate = nil
        server.board = board(BoardJSON.controller("AB", "AVAILABLE", rev: "r3"), version: 3)
        await viewModel.perform(.moveOnPosition(.controller(try person("AB")), position: "LC2"))
        XCTAssertEqual(server.writes.last?.body["seen"] as? NSDictionary, ["people": ["AB": "r3"]])
    }

    // MARK: - Another choice after a lost answer

    func testAnotherPersonForAPlanIsSentWithWhatIsSeenOfThem() async throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE", rev: "cd")
        let hole = BoardJSON.plan(7, "LC2", "10:30", rev: "p7")
        for offlineBetween in [true, false] {
            for arrived in [true, false] {
                try await setUp()
                server.board = board(free, cd, plans: [hole], version: 1)
                await viewModel.refresh()
                let plan = try plan(7), ab = try person("AB"), other = try person("CD")
                server.write = .offline
                server.board = .offline
                await viewModel.perform(.assignPlan(plan, to: .controller(ab)))
                let toCD = ConsoleAction.assignPlan(plan, to: .controller(other))
                if offlineBetween { await viewModel.perform(toCD) }
                XCTAssertEqual(server.writes.count, 1)

                server.write = .ok
                server.board = arrived
                    ? board(BoardJSON.controller("AB", "PAGED_BACK", page: "10:30", for: "LC2", rev: "r2"), cd,
                            plans: [BoardJSON.plan(7, "LC2", "10:30", controller: "AB", rev: "p7b")], version: 2)
                    : board(free, cd, plans: [hole], version: 1)
                if offlineBetween {
                    await viewModel.retry(try XCTUnwrap(viewModel.failures.first))
                } else {
                    await viewModel.perform(toCD)
                }
                let name = "offline between: \(offlineBetween), arrived: \(arrived)"
                if arrived {
                    XCTAssertEqual(server.writes.count, 1, "\(name): assigned twice")
                    XCTAssertEqual(viewModel.failures.first?.change, "The LC2 plan has since been given to AB", name)
                } else {
                    XCTAssertEqual(server.writes.count, 2, name)
                    XCTAssertEqual(server.writes.last?.body["controllerInitials"] as? String, "CD", name)
                    XCTAssertEqual(
                        server.writes.last?.body["seen"] as? NSDictionary, ["people": ["CD": "cd"], "plans": ["7": "p7"]], name
                    )
                }
            }
        }
    }

    func testSomebodyAddedToASignOutIsSeenToo() async throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE", rev: "cd")
        server.board = board(free, cd, version: 1)
        await viewModel.refresh()
        let ab = try person("AB"), other = try person("CD"), attempt = UUID()
        server.write = .offline
        server.board = .offline
        await viewModel.perform(.signOut([ab], attempt: attempt))
        await viewModel.perform(.signOut([ab, other], attempt: attempt))
        server.write = .ok
        server.board = board(free, cd, version: 1)
        await viewModel.retry(try XCTUnwrap(viewModel.failures.first))
        XCTAssertEqual(server.writes.map { $0.body["seen"] as? NSDictionary }, [
            ["people": ["AB": "r1"]], ["people": ["AB": "r1", "CD": "cd"]],
        ])
    }

    /// The first page may have arrived. Another time must not become a second page unseen.
    func testAnotherTimeAfterALostPageNeverPagesTwiceUnseen() async throws {
        server.board = board(free, version: 1)
        await viewModel.refresh()
        let ab = PageTarget.controller(try person("AB"))
        server.write = .offline
        server.board = .offline
        await viewModel.perform(.page(ab, BeBack(timeString: "10:10", forPosition: "LC2")))
        await viewModel.perform(.page(ab, BeBack(timeString: "10:20", forPosition: "LC2")))
        server.write = .ok
        server.board = board(BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2", rev: "r2"), version: 2)
        if let failure = viewModel.failures.first { await viewModel.retry(failure) }
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertEqual(viewModel.failures.first?.change, "AB has since been paged for 10:10 LC2")
    }

    // MARK: - A plan that is gone

    func testAfterCancellingAPlanItsPersonCanBePagedAtOnce() async throws {
        server.board = board(
            BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2", rev: "r1"),
            plans: [BoardJSON.plan(7, "LC2", "10:10", controller: "AB", rev: "p7")]
        )
        await viewModel.refresh()
        let ab = PageTarget.controller(try person("AB"))
        server.board = .offline
        server.write = .http(200, #"{"seen":{"people":{"AB":"r2"},"plans":{}}}"#)
        await viewModel.perform(.cancelPlan(try plan(7)))
        await viewModel.perform(.page(ab, BeBack(timeString: "10:30", forPosition: "LC1")))
        XCTAssertEqual(server.writes.last?.body["seen"] as? NSDictionary, ["people": ["AB": "r2"]])
    }
}
