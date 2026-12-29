//
//  FacilityClockTests.swift
//  ComeOnBackPagerTests
//
//  Times on the facility's clock with the iPad set to another zone: what is picked and sent,
//  what a time on the board means, and that nothing changes without a zone.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class FacilityClockTests: XCTestCase {
    private static let minute: TimeInterval = 60

    private let zones = ["America/Denver", "America/Phoenix", "Asia/Kathmandu"]
    private let quick = [10, 15, 30, 40]
    private let dial = Array(stride(from: 0, to: 60, by: 5))

    /// Every minute from 22:00 to 06:00 or later in Denver, half a minute past.
    private let nights = [
        "clocks go back": minutes(from: "2026-11-01T04:00:00Z"),
        "clocks go forward": minutes(from: "2026-03-08T05:00:00Z"),
        "ordinary": minutes(from: "2026-06-11T04:00:00Z"),
        // Midnight in Kathmandu.
        "Kathmandu": minutes(from: "2026-06-11T15:00:00Z"),
    ]

    override func tearDown() async throws { restoreIPadZone() }

    // MARK: - Picking

    func testWhatIsPickedIsWhatTheServerReads() throws {
        for facility in zones {
            let clock = FacilityClock(zone: facility)
            for (night, moments) in nights {
                let server = Server(facility: facility, around: moments)
                for iPad in zones {
                    setIPadZone(iPad)
                    var wrong: [String] = [], checked = 0
                    func check(_ pick: FacilityClock.Pick, meant: Date, at now: Date) {
                        checked += 1
                        guard pick.at != meant || pick.time.stringValue != wallTime(at: meant, in: facility)
                                || server.reads(pick.time.stringValue, at: now) != meant else { return }
                        wrong.append("\(wallTime(at: now, in: facility)): \(pick.time) not \(wallTime(at: meant, in: facility))")
                    }
                    for now in moments {
                        for minutes in quick {
                            var meant = minuteStart(now).addingTimeInterval(Double(minutes) * Self.minute)
                            while minuteOfHour(meant, in: facility) % 5 != 0 { meant += Self.minute }
                            check(clock.pick(minutesAhead: minutes, now: now), meant: meant, at: now)
                        }
                        // The dial hides a number until two minutes after it.
                        for number in dial where !(0..<2).contains((minuteOfHour(now, in: facility) - number + 60) % 60) {
                            var meant = minuteStart(now)
                            while minuteOfHour(meant, in: facility) != number { meant += Self.minute }
                            check(clock.pick(minute: number, now: now), meant: meant, at: now)
                        }
                    }
                    XCTAssertEqual(wrong, [], "\(night), facility \(facility), iPad \(iPad)")
                    XCTAssertGreaterThan(checked, 12 * moments.count)
                }
            }
        }
    }

    func testPicksByName() throws {
        for (name, now, time, at) in [
            ("the hour that repeats", "2026-11-01T01:50:00-06:00", "01:05", "2026-11-01T01:05:00-07:00"),
            ("its second pass", "2026-11-01T01:50:00-07:00", "02:05", "2026-11-01T02:05:00-07:00"),
            ("the hour that is skipped", "2026-03-08T01:50:00-07:00", "03:05", "2026-03-08T03:05:00-06:00"),
            ("midnight", "2026-06-10T23:50:00-06:00", "00:05", "2026-06-11T00:05:00-06:00"),
        ] {
            let expected = FacilityClock.Pick(time: try BasicTime(time), at: moment(at))
            for iPad in zones {
                setIPadZone(iPad)
                let clock = FacilityClock(zone: "America/Denver")
                XCTAssertEqual(clock.pick(minutesAhead: 15, now: moment(now)), expected, "\(name), \(iPad)")
                XCTAssertEqual(clock.pick(minute: 5, now: moment(now)), expected, "\(name), \(iPad)")
            }
        }
    }

    /// Against an older server, and at the facility: exactly what this app picked before.
    func testWithoutAKnownZonePicksAreAsBefore() {
        for iPad in zones {
            setIPadZone(iPad)
            for zone in [nil, "", "Mars/Olympus", "GMT+99"] {
                let clock = FacilityClock(zone: zone)
                var wrong: [String] = []
                for now in nights.values.joined() {
                    for minutes in quick where clock.pick(minutesAhead: minutes, now: now).time.stringValue
                        != before(minute: beforeRoundedUp(minutes, now), now) {
                        wrong.append("\(now) +\(minutes)")
                    }
                    for number in dial where clock.pick(minute: number, now: now).time.stringValue != before(minute: number, now) {
                        wrong.append("\(now) at \(number)")
                    }
                }
                XCTAssertEqual(wrong, [], "\(zone ?? "no zone") on an iPad in \(iPad)")
            }
        }
    }

    /// The rule this replaced.
    private func before(minute: Int, _ now: Date) -> String {
        let parts = Calendar.current.dateComponents(
            [.hour, .minute], from: Calendar.current.date(bySetting: .minute, value: minute, of: now)!
        )
        return String(format: "%02d:%02d", parts.hour!, parts.minute!)
    }

    private func beforeRoundedUp(_ minutes: Int, _ now: Date) -> Int {
        let calendar = Calendar.current
        let minute = calendar.component(.minute, from: calendar.date(byAdding: .minute, value: minutes, to: now)!)
        guard minute % 5 != 0 else { return minute }
        return calendar.component(.minute, from: calendar.date(byAdding: .minute, value: minutes + 5 - minute % 5, to: now)!)
    }

    // MARK: - Reading

    func testATimeWithoutAMomentIsReadOnTheFacilitysClock() throws {
        for (now, time, expected) in [
            ("2026-06-10T14:15:00-06:00", "14:30", "2026-06-10T14:30:00-06:00"),
            ("2026-06-10T23:50:00-06:00", "00:05", "2026-06-11T00:05:00-06:00"),
            ("2026-06-11T00:05:00-06:00", "23:55", "2026-06-10T23:55:00-06:00"),
            // Clocks go back: the first pass, until that is over.
            ("2026-11-01T00:30:00-06:00", "01:30", "2026-11-01T01:30:00-06:00"),
            ("2026-11-01T01:45:00-06:00", "01:30", "2026-11-01T01:30:00-06:00"),
            ("2026-11-01T01:15:00-07:00", "01:30", "2026-11-01T01:30:00-07:00"),
            ("2026-11-01T01:50:00-06:00", "02:05", "2026-11-01T02:05:00-07:00"),
            // They go forward: a time that is skipped is as long after the change as it says.
            ("2026-03-08T01:50:00-07:00", "02:30", "2026-03-08T03:30:00-06:00"),
            ("2026-03-08T01:50:00-07:00", "03:05", "2026-03-08T03:05:00-06:00"),
        ] {
            for iPad in zones {
                setIPadZone(iPad)
                XCTAssertEqual(
                    FacilityClock(zone: "America/Denver").moment(of: try BasicTime(time), near: moment(now)),
                    moment(expected), "\(time) at \(now), \(iPad)"
                )
            }
        }
    }

    /// Around midnight on the nights the clocks change as well, where counting the minutes on
    /// the clock would be an hour off.
    func testATimeIsReadAsTheServerReadsItAllNight() throws {
        for facility in zones {
            let clock = FacilityClock(zone: facility)
            for (night, moments) in nights {
                let server = Server(facility: facility, around: moments)
                var wrong: [String] = []
                for now in moments.enumerated().filter({ $0.offset % 7 == 0 }).map({ minuteStart($0.element) }) {
                    for minutes in stride(from: -120, through: 480, by: 5) {
                        let time = wallTime(at: now.addingTimeInterval(Double(minutes) * Self.minute), in: facility)
                        let read = clock.moment(of: try BasicTime(time), near: now)
                        // Which of the two passes is the server's rule, tested above.
                        guard let meant = server.reads(time, at: now), abs(read.timeIntervalSince(meant)) != 3600 || !server.repeats(time) else { continue }
                        if read != meant { wrong.append("\(wallTime(at: now, in: facility)): \(time)") }
                    }
                }
                XCTAssertEqual(wrong, [], "\(night), \(facility)")
            }
        }
    }

    func testTheIPadsOwnTimeOnlyWhereItDiffers() {
        let winter = moment("2026-01-15T10:45:00-07:00"), summer = moment("2026-06-10T10:45:00-06:00")
        let denver = FacilityClock(zone: "America/Denver")
        for (iPad, inWinter, inSummer) in [
            ("America/Denver", nil, nil), ("America/Phoenix", nil, "09:45"),
            ("America/Chicago", "11:45", "11:45"), ("Asia/Kathmandu", "23:30", "22:30"),
        ] {
            setIPadZone(iPad)
            XCTAssertEqual(denver.timeOnThisIPad(at: winter)?.stringValue, inWinter, iPad)
            XCTAssertEqual(denver.timeOnThisIPad(at: summer)?.stringValue, inSummer, iPad)
            XCTAssertEqual(denver.time(at: summer).stringValue, "10:45", iPad)
            for unknown in [nil, "Mars/Olympus"] {
                XCTAssertNil(FacilityClock(zone: unknown).timeOnThisIPad(at: summer), iPad)
            }
        }
    }

    // MARK: - The board

    func testTheQueueGoesByTheServersMomentAndTheFacilitysClock() async {
        for iPad in zones {
            setIPadZone(iPad)
            let (server, viewModel) = make(at: "2026-01-15T10:05:00-07:00")
            server.board = BoardJSON.board(
                controllers: [
                    // More than 12 hours ahead, so the time alone would mean last night.
                    BoardJSON.controller("LT", "PAGED_BACK", page: "23:30", dueAt: "2026-01-16T06:30:00Z"),
                    BoardJSON.controller("NX", "PAGED_BACK", page: "10:40", dueAt: "2026-01-15T17:40:00Z"),
                    BoardJSON.controller("ER", "PAGED_BACK", page: "10:10", dueAt: "2026-01-15T17:10:00Z"),
                ],
                plans: [BoardJSON.plan(1, "LC1", "10:30")], timeZone: "America/Denver"
            )
            await viewModel.refresh()
            XCTAssertEqual(viewModel.availableItems.map(\.id), ["single-ER", "hole-1", "single-NX", "single-LT"], iPad)
            XCTAssertEqual(viewModel.pagedBack.map(\.initials), ["ER", "NX", "LT"], iPad)
        }
    }

    func testTheRepeatedHourSortsByMoment() async {
        let (server, viewModel) = make(at: "2026-11-01T01:50:00-06:00")
        server.board = BoardJSON.board(controllers: [
            BoardJSON.controller("SE", "PAGED_BACK", page: "01:05", dueAt: "2026-11-01T08:05:00Z"),
            BoardJSON.controller("FI", "PAGED_BACK", page: "01:55", dueAt: "2026-11-01T07:55:00Z"),
        ], timeZone: "America/Denver")
        await viewModel.refresh()
        XCTAssertEqual(viewModel.pagedBack.map(\.initials), ["FI", "SE"])
    }

    /// An answer that makes no sense costs its field, never the board.
    func testOddFieldsLeaveTheBoardAsItIsToday() async throws {
        let plain = #"{"name":"Test","areas":[{"name":"A","positions":[],"controllers":["#
            + #"{"initials":"LT","status":"PAGED_BACK","beBack":{"time":"10:30","acknowledged":false}},"#
            + #"{"initials":"ER","status":"PAGED_BACK","beBack":{"time":"10:10","acknowledged":false}}]}]}"#
        for iPad in zones {
            setIPadZone(iPad)
            for zone in ["null", "7", "{}", #""""#, #""Mars/Olympus""#, #""America/Denver""#] {
                for due in ["null", "7", "{}", #""""#, #""soon""#, #""2026-13-45T99:00:00Z""#] {
                    let (server, viewModel) = make(at: "2026-01-15T10:05:00-07:00")
                    server.board = .http(200, plain
                        .replacingOccurrences(of: #""name":"Test""#, with: #""name":"Test","timeZone":\#(zone)"#)
                        .replacingOccurrences(of: #""acknowledged""#, with: #""dueAt":\#(due),"acknowledged""#))
                    await viewModel.refresh()
                    XCTAssertEqual(viewModel.pagedBack.map(\.initials), ["ER", "LT"], "\(zone) \(due) \(iPad)")
                    XCTAssertEqual(viewModel.pagedBack.first?.beBack?.stringValue, "10:10")
                    XCTAssertNil(viewModel.pagedBack.first?.beBack?.dueAt)
                    XCTAssertNil(viewModel.errorMessage)
                }
            }
        }
    }

    // MARK: - When a time has passed

    func testAFailedPageIsLateByTheFacilitysClock() async throws {
        for iPad in zones {
            setIPadZone(iPad)
            try await assertRetryUntil("10:10", at: "2026-01-15T10:05:00-07:00", passes: "2026-01-15T10:10:00-07:00")
            // In the hour that repeats, by the pass it was picked for.
            try await assertRetryUntil("01:05", at: "2026-11-01T01:50:00-06:00", passes: "2026-11-01T01:05:00-07:00")
        }
    }

    private func assertRetryUntil(_ time: String, at start: String, passes: String, line: UInt = #line) async throws {
        var now = moment(start)
        let server = StubServer()
        let viewModel = PagingViewModel(api: server.makeClient(), now: { now })
        server.board = BoardJSON.board(controllers: [BoardJSON.controller("AB", "AVAILABLE")], version: 1, timeZone: "America/Denver")
        await viewModel.refresh()
        let ab = PageTarget.controller(try XCTUnwrap(viewModel.getController(withInitials: "AB")))
        let pick = viewModel.clock.pick(minute: try BasicTime(time).minutes, now: now)
        XCTAssertEqual(pick.time.stringValue, time, line: line)
        for action in [
            ConsoleAction.page(ab, BeBack(timeString: time, dueAt: pick.at)),
            .createPlan(position: "LC1", time: time, at: pick.at, existing: nil, overwrite: false, attempt: UUID()),
        ] {
            now = moment(start)
            await viewModel.refresh()
            server.write = .error(500, code: "server", message: "No.")
            await viewModel.perform(action)
            let failure = try XCTUnwrap(viewModel.failure(for: action), line: line)
            XCTAssertEqual(viewModel.advice(for: failure), .retry, action.summary, line: line)
            now = moment(passes).addingTimeInterval(-1)
            XCTAssertEqual(viewModel.advice(for: failure), .retry, action.summary, line: line)
            now = moment(passes)
            XCTAssertEqual(viewModel.advice(for: failure), .timePassed(time), action.summary, line: line)
        }
    }

    // MARK: - Helpers

    private func make(at now: String) -> (StubServer, PagingViewModel) {
        let server = StubServer(), date = moment(now)
        return (server, PagingViewModel(api: server.makeClient(), now: { date }))
    }

    private static func minutes(from start: String) -> [Date] {
        (0..<(8 * 60)).map { moment(start).addingTimeInterval(Double($0) * minute + 30) }
    }
}

// MARK: - The other side, not from the code under test

private func minuteStart(_ date: Date) -> Date {
    Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
}

private let denverSummer = moment("2026-03-08T09:00:00Z")..<moment("2026-11-01T08:00:00Z")

/// From the zones' offsets, and Denver's two changes in 2026.
private func wallMinutes(_ date: Date, in zone: String) -> Int {
    let offset: Int
    switch zone {
    case "America/Denver":
        offset = denverSummer.contains(date) ? -6 * 60 : -7 * 60
    case "America/Phoenix": offset = -7 * 60
    case "Asia/Kathmandu": offset = 5 * 60 + 45
    default: fatalError("No offset for \(zone)")
    }
    return Int((date.timeIntervalSince1970 / 60).rounded(.down)) + offset
}

private func minuteOfHour(_ date: Date, in zone: String) -> Int { wallMinutes(date, in: zone) % 60 }

private func wallTime(at date: Date, in zone: String) -> String {
    let ofDay = wallMinutes(date, in: zone) % 1440
    return String(format: "%02d:%02d", ofDay / 60, ofDay % 60)
}

/// The server's rule for a time that arrives at `now`: the nearest within 12 hours, and of two
/// passes the first, or the second from two minutes after the first.
private struct Server {
    private var shown: [String: [Date]] = [:]

    init(facility: String, around moments: [Date]) {
        var date = minuteStart(moments.first!).addingTimeInterval(-12 * 60 * 60)
        while date < moments.last!.addingTimeInterval(12 * 60 * 60) {
            shown[wallTime(at: date, in: facility), default: []].append(date)
            date += 60
        }
    }

    func repeats(_ time: String) -> Bool {
        let all = shown[time] ?? []
        return zip(all, all.dropFirst()).contains { $1.timeIntervalSince($0) < 12 * 60 * 60 }
    }

    func reads(_ time: String, at now: Date) -> Date? {
        let near = (shown[time] ?? []).filter { abs($0.timeIntervalSince(now)) < 12 * 60 * 60 }
        guard let first = near.first else { return nil }
        return near.count > 1 && now.timeIntervalSince(first) >= 120 ? near[1] : first
    }
}
