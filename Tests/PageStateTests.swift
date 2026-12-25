//
//  PageStateTests.swift
//  ComeOnBackPagerTests
//
//  What the board knows about a page: which half is acknowledged, by which of a team's two
//  people, and the words and colours that say so.
//

import SwiftUI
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

    func testAnOldBoardSaysHowOldItIs() {
        let fetched = localTime(10, 5)
        XCTAssertEqual(ActionBanners.age(of: fetched, at: fetched.addingTimeInterval(20)), "This board is not up to date")
        XCTAssertEqual(ActionBanners.age(of: fetched, at: fetched.addingTimeInterval(60)), "This board is 1 min old")
        XCTAssertEqual(ActionBanners.age(of: fetched, at: fetched.addingTimeInterval(5 * 60 + 59)), "This board is 5 min old")
    }

    // MARK: - Taps that come too early

    func testAScreenIgnoresTapsInItsFirstHalfSecond() {
        let shown = localTime(10, 5)
        let taps = EarlyTaps(shownAt: shown)
        XCTAssertTrue(taps.ignores(at: shown))
        XCTAssertTrue(taps.ignores(at: shown.addingTimeInterval(0.49)))
        XCTAssertFalse(taps.ignores(at: shown.addingTimeInterval(0.5)))
        XCTAssertTrue(EarlyTaps(shownAt: .distantFuture).ignores(at: shown), "Not before it has appeared")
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
