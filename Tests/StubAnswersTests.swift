//
//  StubAnswersTests.swift
//  ComeOnBackPagerTests
//
//  The app skips whatever it can't read, so an answer of the stand-in server could be wrong
//  without any other test noticing. These read them the way the app does and compare every
//  field. They can't tell whether the real server still sends the same.
//

import XCTest
@testable import ComeOnBack_Pager

final class StubAnswersTests: XCTestCase {
    func testTheAppReadsEveryFieldOfTheBoard() throws {
        let board = BoardJSON.board(
            controllers: [
                BoardJSON.controller("AB", "AVAILABLE", name: "Avery Bell"),
                BoardJSON.controller("CD", "PAGED_BACK", page: "ASAP", name: "Chris Dunn"),
                BoardJSON.controller("EF", "PAGED_BACK", page: "10:10", for: "LC1", acknowledged: true),
                BoardJSON.controller("GH", "ON_POSITION", on: "LC2"),
                BoardJSON.controller("JK", "NOT_SIGNED_IN"),
            ],
            teams: [BoardJSON.team(3, "AB", "CD")],
            plans: [BoardJSON.plan(7, "LC2", "10:30"), BoardJSON.plan(8, "LC1", "10:10", controller: "EF")],
            version: 1
        )
        guard case .http(200, let text, let headers) = board else { return XCTFail("Not a board") }
        XCTAssertEqual(headers, ["Etag": "\"1\""])
        let data = Data(text.utf8)
        let read = try JSONDecoder().decode(Facility.self, from: data)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        try assertKnown(sent, Facility.CodingKeys.self)
        XCTAssertEqual(read.name, sent["name"] as? String)
        let areas = try list(sent, "areas")
        XCTAssertEqual(read.areas.count, areas.count)
        for (area, sentArea) in zip(read.areas, areas) {
            try assertKnown(sentArea, Area.CodingKeys.self)
            XCTAssertEqual(area.name, sentArea["name"] as? String)
            XCTAssertEqual(area.facility, sentArea["facility"] as? String)
            XCTAssertEqual(area.positions, sentArea["positions"] as? [String?])
            let people = try list(sentArea, "controllers")
            XCTAssertEqual(area.controllers.count, people.count)
            for (person, sentPerson) in zip(area.controllers, people) { try assertSame(person, sentPerson) }
        }

        let teams = try list(sent, "trainingTeams"), plans = try list(sent, "plannedPositions")
        XCTAssertEqual(teams.count, 1)
        XCTAssertEqual(read.trainingTeams.map(\.id), teams.map { $0["id"] as? Int })
        XCTAssertEqual(read.trainingTeams.map(\.ojti), teams.map { $0["ojti"] as? String })
        XCTAssertEqual(read.trainingTeams.map(\.trainee), teams.map { $0["trainee"] as? String })
        XCTAssertEqual(plans.count, 2)
        XCTAssertEqual(read.plannedPositions.map(\.id), plans.map { $0["id"] as? Int })
        XCTAssertEqual(read.plannedPositions.map(\.position), plans.map { $0["position"] as? String })
        XCTAssertEqual(read.plannedPositions.map(\.time), plans.map { $0["time"] as? String })
        XCTAssertEqual(read.plannedPositions.map(\.status), plans.map { $0["status"] as? String })
        XCTAssertEqual(read.plannedPositions.map(\.controllerInitials), plans.map { $0["controllerInitials"] as? String })
        XCTAssertEqual(read.plannedPositions.map(\.teamId), plans.map { $0["teamId"] as? Int })
    }

    private func assertSame(_ person: Controller, _ sent: [String: Any]) throws {
        // The app takes the facility from its own sign-in instead.
        try assertKnown(sent.filter { $0.key != "facility" }, Controller.CodingKeys.self)
        XCTAssertEqual(person.initials, sent["initials"] as? String)
        XCTAssertEqual(person.status.rawValue, sent["status"] as? String)
        XCTAssertEqual(person.registered, sent["registered"] as? Bool)
        XCTAssertEqual(person.isDev, sent["isDev"] as? Bool)
        XCTAssertEqual(person.areaString, sent["area"] as? String)
        XCTAssertEqual(person.name, sent["name"] as? String)
        XCTAssertEqual(person.position, sent["position"] as? String)
        XCTAssertEqual(person.atTime == nil, sent["atTime"] as? String == nil)
        XCTAssertEqual(person.signInTime == nil, sent["signInTime"] as? String == nil)

        let page = sent["beBack"] as? [String: Any]
        XCTAssertEqual(person.beBack == nil, page == nil)
        guard let page, let read = person.beBack else { return }
        try assertKnown(page, BeBack.CodingKeys.self)
        XCTAssertEqual(read.stringValue, page["time"] as? String)
        XCTAssertEqual(read.forPosition, page["forPosition"] as? String)
        XCTAssertEqual(read.acknowledged, page["acknowledged"] as? Bool)
    }

    private func list(_ object: [String: Any], _ key: String) throws -> [[String: Any]] {
        try XCTUnwrap(object[key] as? [[String: Any]], key)
    }

    private func assertKnown<Key: CodingKey>(_ object: [String: Any], _: Key.Type, line: UInt = #line) throws {
        for key in object.keys {
            XCTAssertNotNil(Key(stringValue: key), "The app does not know \"\(key)\"", line: line)
        }
    }
}
