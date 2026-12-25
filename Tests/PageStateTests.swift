//
//  PageStateTests.swift
//  ComeOnBackPagerTests
//
//  What the board knows about a page: which half is acknowledged, by which of a team's two
//  people, and the words and colours that say so.
//

import XCTest
@testable import ComeOnBack_Pager

final class PageStateTests: XCTestCase {
    private func board(_ controllers: [String], teams: [String] = []) throws -> Facility {
        guard case .http(_, let json, _) = BoardJSON.board(controllers: controllers, teams: teams) else {
            throw XCTSkip("unreachable")
        }
        return try JSONDecoder().decode(Facility.self, from: Data(json.utf8))
    }

    private func paged(
        _ initials: String = "AB", acknowledged: Bool = false, time: Bool? = nil, position: Bool? = nil
    ) -> String {
        BoardJSON.controller(
            initials, "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: acknowledged,
            timeAcknowledged: time, positionAcknowledged: position
        )
    }

    // MARK: - The positions to choose from

    func testBlankPositionsAreNotOffered() throws {
        let json = #"{"name":"Test","areas":[{"name":"A","positions":["MO3",""," ",null,"FD/CD"],"controllers":[]}]}"#
        let facility = try JSONDecoder().decode(Facility.self, from: Data(json.utf8))
        XCTAssertEqual(facility.areas.first?.positions, ["MO3", "FD/CD"])
    }

    // MARK: - The two halves

    func testTheTimeCanBeAcknowledgedWithoutThePosition() throws {
        let page = try XCTUnwrap(try board([paged(time: true, position: false)]).allControllers[0].beBack)
        XCTAssertEqual(page.acknowledgement, .timeOnly)
        XCTAssertFalse(page.acknowledged)
        XCTAssertEqual(page.acknowledgement.spoken, "Time acknowledged, position new and not acknowledged")
    }

    func testBothHalvesAndNeither() throws {
        let all = try XCTUnwrap(try board([paged(acknowledged: true, time: true, position: true)]).allControllers[0].beBack)
        XCTAssertEqual(all.acknowledgement, .all)
        XCTAssertTrue(all.acknowledged)
        let nothing = try XCTUnwrap(try board([paged(time: false, position: false)]).allControllers[0].beBack)
        XCTAssertEqual(nothing.acknowledgement, .nothing)
        // The position cannot be acknowledged for a time that is not.
        let odd = try XCTUnwrap(try board([paged(time: false, position: true)]).allControllers[0].beBack)
        XCTAssertEqual(odd.acknowledgement, .nothing)
    }

    func testAnOlderServerAcknowledgesBothAtOnce() throws {
        let yes = try XCTUnwrap(try board([paged(acknowledged: true)]).allControllers[0].beBack)
        XCTAssertEqual(yes.acknowledgement, .all)
        let no = try XCTUnwrap(try board([paged()]).allControllers[0].beBack)
        XCTAssertEqual(no.acknowledgement, .nothing)
    }

    func testAnAcknowledgedHalfIsNoChangeToThePage() throws {
        let asked = try board([paged()])
        let half = try board([paged(time: true, position: false)])
        XCTAssertEqual(ConsoleAction.cancelPage(.controller(asked.allControllers[0])).standing(on: half), .unchanged)
    }

    // MARK: - A team

    func testATeamHasAcknowledgedWhatBothHave() throws {
        func unit(_ first: String, _ second: String) throws -> TeamUnit {
            let facility = try board([first, second], teams: [BoardJSON.team(3, "WM", "HD")])
            return TeamUnit(
                team: facility.trainingTeams[0], ojti: facility.allControllers[0], trainee: facility.allControllers[1]
            )
        }
        let one = try unit(paged("WM", acknowledged: true), paged("HD"))
        XCTAssertEqual(one.acknowledgement, .nothing)
        XCTAssertEqual(one.onlyAcknowledgedBy, "WM")

        let other = try unit(paged("WM"), paged("HD", acknowledged: true))
        XCTAssertEqual(other.acknowledgement, .nothing, "The trainee's answer is not the team's")
        XCTAssertEqual(other.onlyAcknowledgedBy, "HD")

        let both = try unit(paged("WM", acknowledged: true), paged("HD", acknowledged: true))
        XCTAssertEqual(both.acknowledgement, .all)
        XCTAssertNil(both.onlyAcknowledgedBy)

        let neither = try unit(paged("WM"), paged("HD"))
        XCTAssertNil(neither.onlyAcknowledgedBy)
    }

    // MARK: - Words

    func testWhatWasNotSentSaysWhetherItMayHaveGoneOut() throws {
        let ab = try board([paged()]).allControllers[0]
        let page = ConsoleAction.page(.controller(ab), BeBack(timeString: "10:10", forPosition: "LC2"))
        XCTAssertEqual(page.failureTitle(outcomeUnknown: false), "Not sent: page AB at 10:10 for LC2")
        XCTAssertEqual(page.failureTitle(outcomeUnknown: true), "May not have gone out: page AB at 10:10 for LC2")
        let cancel = ConsoleAction.cancelPage(.controller(ab))
        XCTAssertEqual(cancel.failureTitle(outcomeUnknown: false), "Not done: cancel the page to AB")
        XCTAssertEqual(cancel.failureTitle(outcomeUnknown: true), "May not be done: cancel the page to AB")
        XCTAssertEqual(page.summary, "Page AB at 10:10 for LC2")
    }

    // MARK: - A team member without the app

    func testATeamSaysWhoHasNoAppAndWhoStillHasToBeCalled() throws {
        func unit(_ first: String, _ second: String) throws -> TeamUnit {
            let facility = try board([first, second], teams: [BoardJSON.team(3, "WM", "HD")])
            return TeamUnit(
                team: facility.trainingTeams[0], ojti: facility.allControllers[0], trainee: facility.allControllers[1]
            )
        }
        func trainee(acknowledged: Bool) -> String {
            BoardJSON.controller("HD", "PAGED_BACK", page: "10:10", for: "LC2", acknowledged: acknowledged, hasApp: false)
        }
        let waiting = try unit(paged("WM", acknowledged: true), trainee(acknowledged: false))
        XCTAssertEqual(waiting.withoutApp.map(\.initials), ["HD"])
        XCTAssertEqual(waiting.stillToCall.map(\.initials), ["HD"])
        XCTAssertEqual(waiting.acknowledgement, .nothing, "The instructor's answer is not the trainee's")
        XCTAssertEqual(PageTarget.team(waiting).withoutApp, ["HD"])
        XCTAssertEqual(PageTarget.team(waiting).phrase, "WM instructs HD")

        // The console marks that half as reached by phone, as for someone on their own.
        XCTAssertEqual(ConsoleAction.acknowledge(waiting.trainee).summary, "Acknowledge for HD")
        let reached = try unit(paged("WM", acknowledged: true), trainee(acknowledged: true))
        XCTAssertEqual(reached.stillToCall, [])
        XCTAssertEqual(reached.acknowledgement, .all)

        let notPaged = try unit(BoardJSON.controller("WM", "AVAILABLE"), BoardJSON.controller("HD", "AVAILABLE", hasApp: false))
        XCTAssertEqual(notPaged.withoutApp.map(\.initials), ["HD"])
        XCTAssertEqual(notPaged.stillToCall, [], "Nobody to call before a page")

        let withApps = try unit(paged("WM"), paged("HD"))
        XCTAssertEqual(withApps.withoutApp, [])
        XCTAssertEqual(PageTarget.controller(withApps.ojti).withoutApp, [])
    }
}
