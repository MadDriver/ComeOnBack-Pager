//
//  PositionGridTests.swift
//  ComeOnBackPagerTests
//
//  The rules of an area's `layout`, the default without one, and that the picker draws the
//  same rows, columns and holes at every size.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class PositionGridTests: XCTestCase {
    private let positions = ["DR1", "DR2", "DR3", "FD/CD", "R18", "R19"]
    private let positionsJSON = #"["DR1","DR2","DR3","FD/CD","R18","R19"]"#
    private let authored: [[String?]] = [["DR1", "DR2", "DR3"], ["FD/CD", nil, nil, nil, "R18"], [nil, "R19"]]
    private let authoredJSON = #"[["DR1","DR2","DR3"],["FD/CD",null,null,null,"R18"],[null,"R19"]]"#
    private let inFours: [[String?]] = [["DR1", "DR2", "DR3", "FD/CD"], ["R18", "R19"]]

    private var stage: PictureStage!

    override func setUp() async throws { stage = PictureStage(for: self) }
    override func tearDown() async throws { stage.close() }

    /// The rows of an area on a board from the server, which has a person and a second area too.
    private func rows(positions: String, layout: String?, line: UInt = #line) throws -> [[String?]] {
        let layout = layout.map { #","layout":\#($0)"# } ?? ""
        let json = """
            {"name":"Test","areas":[
             {"name":"A","positions":\(positions)\(layout),"controllers":[\(BoardJSON.controller("AB", "AVAILABLE"))]},
             {"name":"B","positions":["LC1"],"controllers":[]}]}
            """
        let facility = try JSONDecoder().decode(Facility.self, from: Data(json.utf8))
        XCTAssertEqual(facility.areas.map(\.name), ["A", "B"], line: line)
        XCTAssertEqual(facility.allControllers.map(\.initials), ["AB"], line: line)
        return try XCTUnwrap(facility.areas.first, line: line).grid.rows
    }

    // MARK: - The rules

    func testALayoutIsTakenAsItIs() throws {
        XCTAssertEqual(try rows(positions: positionsJSON, layout: authoredJSON), authored)
        XCTAssertTrue(PositionGrid.isValid([], for: []))
    }

    func testNoLayoutAndABrokenOneGiveRowsOfFour() throws {
        let first = #"["DR1","DR2","DR3","FD/CD","R18"]"#
        let broken: [(String, String?)] = [
            ("no field", nil), ("null", "null"), ("not a list", "7"), ("an object", #"{"rows":[]}"#), ("no rows", "[]"),
            ("a missing name", #"[["DR1","DR2","DR3"],["FD/CD","R18"]]"#),
            ("a name twice", #"[["DR1","DR2","DR3","DR1"],["FD/CD","R18","R19"]]"#),
            ("an unknown name", #"[\#(first),["R19","XX"]]"#),
            ("a row of six", "[\(positionsJSON)]"),
            ("a row of holes", #"[\#(first),[null,null],["R19"]]"#),
            ("a hole at the end of a row", #"[\#(first),["R19",null]]"#),
            ("an empty row", #"[\#(first),[],["R19"]]"#),
            ("a blank name", #"[\#(first),["","R19"]]"#),
            ("a number", #"[\#(first),[7,"R19"]]"#),
            ("a flat list", positionsJSON),
            ("another order", #"[["DR2","DR1","DR3","FD/CD","R18"],["R19"]]"#),
        ]
        for (what, layout) in broken {
            XCTAssertEqual(try rows(positions: positionsJSON, layout: layout), inFours, what)
        }
    }

    func testALayoutThatNoLongerFitsThePositionsIsNotUsed() throws {
        let more = #"["DR1","DR2","DR3","FD/CD","R18","R19","NEW"]"#
        XCTAssertEqual(try rows(positions: more, layout: authoredJSON), [inFours[0], ["R18", "R19", "NEW"]])
        XCTAssertFalse(PositionGrid.isValid([["DR1", "DR2"]], for: ["DR1", "DR2", "DR1"]))
        XCTAssertFalse(PositionGrid.isValid([["DR1"]], for: []))
    }

    func testBlanksInTheListAreNotNames() throws {
        XCTAssertEqual(try rows(positions: #"["DR1",""," ",null,"DR2"]"#, layout: #"[["DR1","DR2"]]"#), [["DR1", "DR2"]])
    }

    // MARK: - The default

    func testBlanksInTheListAreHolesWithoutALayout() throws {
        XCTAssertEqual(try rows(positions: #"["MO3",""," ",null,"FD/CD"]"#, layout: nil), [["MO3"], ["FD/CD"]])
        XCTAssertEqual(
            PositionGrid(positions: ["DR1", "", "DR2", "DR3", "SR1", "", "", ""]).rows, [["DR1", nil, "DR2", "DR3"], ["SR1"]]
        )
        XCTAssertEqual(
            PositionGrid(positions: ["A", "B", "C", "D", "", "", "", "", "E"]).rows, [["A", "B", "C", "D"], ["E"]]
        )
    }

    func testAnAreaWithoutPositionsHasNoGrid() throws {
        for json in ["[]", "null", "7"] {
            XCTAssertEqual(try rows(positions: json, layout: nil), [], json)
        }
        XCTAssertEqual(PositionGrid(positions: []).columns, 0)
        XCTAssertEqual(PositionGrid(positions: []).filledRows, [])
    }

    func testTheDefaultPassesTheRules() {
        for list in [positions, ["A"], ["A", "", "", "", "", "B", ""], []] {
            XCTAssertTrue(PositionGrid.isValid(PositionGrid(positions: list).rows, for: list), "\(list)")
        }
    }

    func testShortRowsAreFilledWithHoles() {
        let grid = PositionGrid(positions: positions, layout: authored)
        XCTAssertEqual(grid.columns, 5)
        XCTAssertEqual(grid.filledRows, [
            ["DR1", "DR2", "DR3", nil, nil], ["FD/CD", nil, nil, nil, "R18"], [nil, "R19", nil, nil, nil],
        ])
    }

    // MARK: - On screen

    /// Every cell where it belongs, all the same size and high enough for a finger; nothing
    /// where a hole is; and the picked position in its own cell.
    func testThePickerDrawsTheGridAtEverySize() async throws {
        let edge: CGFloat = 20, gap: CGFloat = 8
        let grids = [
            PositionGrid(positions: positions, layout: authored),
            PositionGrid(positions: ["DR1", "", "DR2", "DR3", "CD", "TMU/CI"]),
        ]
        // Half of the smallest and of the largest iPad, and much narrower than either.
        for (width, size) in [(484, DynamicTypeSize.large), (484, .accessibility5), (660, .large), (300, .accessibility5)] {
            for grid in grids {
                let picker = PositionPicker(grid: grid, selection: .constant(grid.filledRows[1][0]))
                    .frame(width: CGFloat(width))
                    .padding(edge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .ignoresSafeArea()
                try stage.show(picker, text: size)
                let picture = try await stage.buttons()
                let background = picture.color(at: CGPoint(x: 2, y: 2))
                let columns = CGFloat(grid.columns)
                let cell = CGSize(width: (CGFloat(width) - gap * (columns - 1)) / columns, height: 50)
                for (row, cells) in grid.filledRows.enumerated() {
                    for (column, position) in cells.enumerated() {
                        let name = "\(width), \(size), row \(row), column \(column), \(position ?? "hole")"
                        let expected = CGRect(origin: CGPoint(
                            x: edge + CGFloat(column) * (cell.width + gap), y: edge + CGFloat(row) * (cell.height + gap)
                        ), size: cell)
                        guard position != nil else {
                            for y in [expected.minY + 3, expected.midY] {
                                let color = picture.color(at: CGPoint(x: expected.midX, y: y))
                                XCTAssertEqual(color, background, "\(name): something is drawn there")
                            }
                            continue
                        }
                        let shape = try XCTUnwrap(picture.shape(at: CGPoint(x: expected.midX, y: expected.minY + 3)), name)
                        XCTAssertEqual(shape.minX, expected.minX, accuracy: 2, name)
                        XCTAssertEqual(shape.maxX, expected.maxX, accuracy: 2, name)
                        XCTAssertEqual(shape.minY, expected.minY, accuracy: 2, name)
                        XCTAssertEqual(shape.maxY, expected.maxY, accuracy: 2, name)
                    }
                }
                let picked = picture.color(at: CGPoint(x: edge + cell.width / 2, y: edge + cell.height + gap + 3))
                let other = picture.color(at: CGPoint(x: edge + cell.width / 2, y: edge + 3))
                XCTAssertNotEqual(picked, other, "\(width), \(size): the picked position looks like the others")
            }
        }
    }

    func testAPositionIsPickedAndLetGoAndVoiceOverSkipsTheHoles() async throws {
        var picked: String?
        let picker = PositionPicker(
            grid: PositionGrid(positions: positions, layout: authored),
            selection: Binding { picked } set: { picked = $0 }
        )
        try stage.show(picker)
        let spoken = try await stage.spoken()
        XCTAssertEqual(spoken, positions)
        try await stage.press("R18")
        XCTAssertEqual(picked, "R18")
        try await stage.press("DR2")
        XCTAssertEqual(picked, "DR2")
        try await stage.press("DR2")
        XCTAssertNil(picked)
    }

    /// Seven rows at the largest text are more than a team's form has room for.
    func testMoreRowsThanFitScrollAndTheButtonsStay() async throws {
        let server = StubServer(), now = localTime(10, 5)
        func form(_ board: StubResponse) async throws -> PictureButtons {
            server.board = board
            let viewModel = PagingViewModel(api: server.makeClient(), now: { now })
            await viewModel.refresh()
            let team = try XCTUnwrap(viewModel.teamUnits.first { $0.ojti.initials == "WM" })
            try stage.show(NavigationStack { PagingView(target: .team(team)) }.environmentObject(viewModel), text: .accessibility5)
            return try await stage.buttons()
        }
        let few = try await form(Invented.main(at: now))
        XCTAssertFalse(stage.hasSomethingToScroll, "This would not notice that everything fits")
        let many = try await form(Invented.sevenRows(at: now))
        XCTAssertTrue(stage.hasSomethingToScroll)
        for words in ["Page", "Cancel page", "Move on position"] {
            let before = try XCTUnwrap(few.frame { $0.hasSuffix(words) }, "\(words) in: \(few.text)")
            let after = try XCTUnwrap(many.frame { $0.hasSuffix(words) }, "\(words) in: \(many.text)")
            XCTAssertGreaterThanOrEqual(before.height, 44, "\(words) is not a whole button")
            XCTAssertEqual(before, after, words)
        }
    }
}
