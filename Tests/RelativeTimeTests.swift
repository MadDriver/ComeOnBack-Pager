//
//  RelativeTimeTests.swift
//  ComeOnBackPagerTests
//
//  The "time on position" on the board and the time since sign-in on the sign-out screen.
//

import XCTest
@testable import ComeOnBack_Pager

final class RelativeTimeTests: XCTestCase {
    func testDaysStartAtTwentyFourHoursAndLeaveTheRemainingHours() {
        let start = localTime(10, 0)
        for (hours, minutes, expected) in [
            (0, 0, "<1m"), (0, 59, "59m"), (1, 0, "1h 00m"),
            (11, 59, "11h 59m"), (12, 0, "12h 00m"), (23, 59, "23h 59m"),
            (24, 0, "1d 0h"), (14 * 24, 0, "14d 0h"), (14 * 24 + 5, 30, "14d 5h"),
        ] {
            let now = start.addingTimeInterval(Double(hours * 3600 + minutes * 60))
            XCTAssertEqual(start.relative(to: now), expected, "after \(hours):\(minutes)")
        }
    }
}
