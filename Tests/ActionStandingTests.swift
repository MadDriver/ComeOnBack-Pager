//
//  ActionStandingTests.swift
//  ComeOnBackPagerTests
//
//  For every write: the board that shows it as done, and one where sending it late would
//  undo or repeat something.
//

import XCTest
@testable import ComeOnBack_Pager

final class ActionStandingTests: XCTestCase {
    private func board(_ controllers: [String], teams: [String] = [], plans: [String] = []) throws -> Facility {
        guard case .http(_, let json, _) = BoardJSON.board(controllers: controllers, teams: teams, plans: plans) else {
            throw XCTSkip("unreachable")
        }
        return try JSONDecoder().decode(Facility.self, from: Data(json.utf8))
    }

    private func check(
        _ action: ConsoleAction, askedOn asked: Facility, doneOn done: Facility?, changedOn changed: Facility...,
        line: UInt = #line
    ) {
        XCTAssertEqual(action.standing(on: asked), .unchanged, line: line)
        if let done { XCTAssertEqual(action.standing(on: done), .done, line: line) }
        for board in changed { XCTAssertEqual(action.standing(on: board), .changed, line: line) }
    }

    private let available = BoardJSON.controller("AB", "AVAILABLE")
    private let paged = BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2")
    private let pagedLater = BoardJSON.controller("AB", "PAGED_BACK", page: "10:30", for: "LC2")
    private let onPosition = BoardJSON.controller("AB", "ON_POSITION", on: "LC2", minute: 20)
    private let signedOut = BoardJSON.controller("AB", "NOT_SIGNED_IN")

    func testPage() throws {
        let asked = try board([available])
        check(.page(.controller(asked.allControllers[0]), BeBack(timeString: "10:10", forPosition: "LC2")),
              askedOn: asked, doneOn: try board([paged]),
              changedOn: try board([pagedLater]), try board([onPosition]), try board([signedOut]), try board([]))
    }

    func testRepeatingTheSamePageCannotBeConfirmedByTheBoard() throws {
        let asked = try board([paged])
        let action = ConsoleAction.page(
            .controller(asked.allControllers[0]), BeBack(timeString: "10:10", forPosition: "LC2")
        )
        XCTAssertEqual(action.standing(on: asked), .unchanged)
    }

    func testCancelPageNeverHitsANewerPage() throws {
        let asked = try board([paged])
        check(.cancelPage(.controller(asked.allControllers[0])), askedOn: asked,
              doneOn: try board([available]), changedOn: try board([pagedLater]))
    }

    /// A server that begins to say when a page is due has not changed the page.
    func testThePageIsTheSameOnceTheServerSaysWhenItIsDue() throws {
        let asked = try board([paged])
        let withDue = try board([
            BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", dueAt: "2026-01-15T17:10:00Z", for: "LC2"),
        ])
        let ab = asked.allControllers[0]
        XCTAssertEqual(ConsoleAction.cancelPage(.controller(ab)).standing(on: withDue), .unchanged)
        XCTAssertEqual(ConsoleAction.acknowledge(ab).standing(on: withDue), .unchanged)
    }

    func testAcknowledgeNeverHitsATimeNobodyWasTold() throws {
        let asked = try board([paged])
        let acknowledged = BoardJSON.controller("AB", "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: true)
        let laterAcknowledged = BoardJSON.controller("AB", "PAGED_BACK", page: "10:30", for: "LC2", acknowledged: true)
        check(.acknowledge(asked.allControllers[0]), askedOn: asked, doneOn: try board([acknowledged]),
              changedOn: try board([pagedLater]), try board([laterAcknowledged]), try board([available]))
    }

    func testMoves() throws {
        let off = try board([available]), on = try board([onPosition])
        let elsewhere = try board([BoardJSON.controller("AB", "ON_POSITION", on: "LC1", minute: 20)])
        check(.moveOnPosition(.controller(off.allControllers[0]), position: "LC2"), askedOn: off, doneOn: on,
              changedOn: elsewhere, try board([paged]))
        let backOn = try board([BoardJSON.controller("AB", "ON_POSITION", on: "LC2", minute: 50)])
        check(.moveOffPosition(.controller(on.allControllers[0])), askedOn: on, doneOn: off, changedOn: backOn)
    }

    func testSignInAndOut() throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE")
        let asked = try board([available, cd])
        let signOut = ConsoleAction.signOut(asked.allControllers, attempt: UUID())
        let cdOut = BoardJSON.controller("CD", "NOT_SIGNED_IN")
        let cameBack = BoardJSON.controller("AB", "AVAILABLE", minute: 40, signedIn: 40)
        check(signOut, askedOn: asked, doneOn: try board([signedOut, cdOut]), changedOn: try board([cameBack, cdOut]))
        XCTAssertEqual(signOut.standing(on: try board([available, cdOut])), .unchanged, "A half-done batch can resume")

        let out = try board([signedOut, cdOut])
        check(.signIn(out.allControllers, attempt: UUID()), askedOn: out, doneOn: asked)
    }

    func testTeams() throws {
        let cd = BoardJSON.controller("CD", "AVAILABLE")
        let apart = try board([available, cd])
        let team = BoardJSON.team(3, "AB", "CD")
        let together = try board([available, cd], teams: [team])
        check(.pairTeam(ojti: apart.allControllers[0], trainee: apart.allControllers[1]), askedOn: apart,
              doneOn: together, changedOn: try board([available, cd], teams: [BoardJSON.team(4, "AB", "EF")]))

        let unit = TeamUnit(team: together.trainingTeams[0], ojti: together.allControllers[0], trainee: together.allControllers[1])
        check(.splitTeam(unit), askedOn: together, doneOn: apart, changedOn: try board([onPosition, cd], teams: [team]))

        // The trainee is moved as well, so the end of the team alone doesn't show it as done.
        func trainee(_ status: String, page: String? = nil, on position: String? = nil) -> String {
            BoardJSON.controller("CD", status, page: page, on: position, rev: "cd")
        }
        for (before, later) in [
            (trainee("ON_POSITION", on: "LC2"), trainee("PAGED_BACK", page: "SOON")), (trainee("PAGED_BACK", page: "SOON"), trainee("ON_POSITION", on: "LC2")),
        ] {
            let asked = try board([available, before], teams: [team])
            let unit = TeamUnit(team: asked.trainingTeams[0], ojti: asked.allControllers[0], trainee: asked.allControllers[1])
            check(.splitTeam(unit), askedOn: asked, doneOn: try board([available, trainee("AVAILABLE")]),
                  changedOn: try board([available, before]), try board([available, later], teams: [team]), try board([available]))
            XCTAssertEqual(ConsoleAction.splitTeam(unit).standing(on: try board([available, later])), .done, "Moved again since")
        }

        let page = BeBack(timeString: "SOON")
        let abSoon = BoardJSON.controller("AB", "PAGED_BACK", page: "SOON")
        let cdSoon = BoardJSON.controller("CD", "PAGED_BACK", page: "SOON")
        check(.page(.team(unit), page), askedOn: together, doneOn: try board([abSoon, cdSoon], teams: [team]),
              changedOn: try board([abSoon, cd], teams: [team]), apart)
    }

    func testPlans() throws {
        let plan = BoardJSON.plan(7, "LC2", "10:10")
        let toAB = BoardJSON.plan(7, "LC2", "10:10", controller: "AB")
        let toCD = BoardJSON.plan(7, "LC2", "10:10", controller: "CD")
        let asked = try board([available], plans: [plan])
        let ab = asked.allControllers[0], planned = asked.plannedPositions[0]
        check(.assignPlan(planned, to: .controller(ab)), askedOn: asked, doneOn: try board([paged], plans: [toAB]),
              changedOn: try board([available], plans: [toCD]), try board([pagedLater], plans: [plan]), try board([available]))
        check(.cancelPlan(planned), askedOn: asked, doneOn: try board([available]),
              changedOn: try board([paged], plans: [toAB]))
        check(.adoptPlan(planned, by: ab, page: BeBack(timeString: "10:10", forPosition: "LC2")),
              askedOn: try board([paged], plans: [plan]), doneOn: try board([paged], plans: [toAB]),
              changedOn: try board([pagedLater], plans: [plan]), try board([paged], plans: [toCD]))

        let empty = try board([available])
        let remade = try board([available], plans: [BoardJSON.plan(8, "LC2", "10:20")])
        check(.createPlan(position: "LC2", time: "10:20", existing: nil, overwrite: false, attempt: UUID()),
              askedOn: empty, doneOn: remade, changedOn: asked)
        check(.createPlan(position: "LC2", time: "10:20", existing: planned, overwrite: true, attempt: UUID()),
              askedOn: asked, doneOn: remade, changedOn: try board([paged], plans: [toAB]), empty)
    }
}
