//
//  FacilityClock.swift
//  ComeOnBack Pager
//
//  The clock at the facility. Every time that people read or pick is on it, whatever zone the
//  iPad is set to. Without a zone (an older server), or with one that iPadOS doesn't know, it
//  is the iPad's own clock.
//
//  Worked out from the zone's offsets rather than with `Calendar`, so that the hour that
//  repeats when clocks go back means the same on every iPadOS, and the same as to the server.
//

import Foundation

struct FacilityClock: Equatable {
    /// A time to send, and the moment it means.
    struct Pick: Equatable {
        let time: BasicTime
        let at: Date
    }

    private let zone: TimeZone?

    init(zone name: String? = nil) {
        zone = name.flatMap(TimeZone.init(identifier:))
    }

    /// For a formatter. Asked every time, because the iPad's setting can change.
    var timeZone: TimeZone { zone ?? Self.iPad }
    private static var iPad: TimeZone { NSTimeZone.default }

    // MARK: - Reading

    func time(at date: Date) -> BasicTime { Self.time(at: date, in: timeZone) }

    /// What the iPad's own clock shows then, or nil while that is the same as the facility's.
    func timeOnThisIPad(at date: Date) -> BasicTime? {
        let own = Self.time(at: date, in: Self.iPad)
        return own == time(at: date) ? nil : own
    }

    /// The moment a recall means: what the server says, or else what its time says around
    /// `now`. Nil for ASAP, SOON and unknown values.
    func moment(of time: String?, dueAt: Date? = nil, near now: Date) -> Date? {
        dueAt ?? time.flatMap { try? BasicTime($0) }.map { moment(of: $0, near: now) }
    }

    /// A bare HH:MM has no date, so one more than 12 hours away belongs to the neighbouring
    /// day: at 23:50, 00:05 is 15 minutes ahead; at 00:05, 23:55 is 10 minutes ago.
    func moment(of time: BasicTime, near now: Date) -> Date {
        let minute = Self.minuteStart(of: now)
        let wall = Self.wallClock(at: minute, in: timeZone)
        let midnight = (wall / Self.day).rounded(.down) * Self.day
        let onDay = { (offset: Double) in
            moment(ofWall: midnight + offset * Self.day + Double(time.hours * 60 + time.minutes) * 60, near: minute)
        }
        let today = onDay(0)
        let ahead = today.timeIntervalSince(minute)
        if ahead > Self.day / 2 { return onDay(-1) }
        if ahead < -Self.day / 2 { return onDay(1) }
        return today
    }

    // MARK: - Picking

    /// "15 min", rounded up to the next five.
    func pick(minutesAhead minutes: Int, now: Date) -> Pick {
        let current = time(at: now).minutes
        return pick((current + minutes + 4) / 5 * 5 - current, after: now)
    }

    /// The next time `minute` comes round.
    func pick(minute: Int, now: Date) -> Pick {
        let ahead = minute - time(at: now).minutes
        return pick(ahead < 0 ? ahead + 60 : ahead, after: now)
    }

    /// Minutes that pass, not a number on the clock: at 01:50 on the night the clocks go back,
    /// 15 of them end at 01:05.
    private func pick(_ minutes: Int, after now: Date) -> Pick {
        let at = Self.minuteStart(of: now).addingTimeInterval(Double(minutes) * 60)
        return Pick(time: time(at: at), at: at)
    }

    // MARK: - The zone's offsets

    private static let day: TimeInterval = 24 * 60 * 60

    private static func minuteStart(of date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    /// Seconds since 1970 on the wall clock.
    private static func wallClock(at date: Date, in zone: TimeZone) -> TimeInterval {
        date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))
    }

    private static func time(at date: Date, in zone: TimeZone) -> BasicTime {
        let minutes = Int((wallClock(at: date, in: zone) / 60).rounded(.down))
        let ofDay = (minutes % 1440 + 1440) % 1440
        return BasicTime(hours: ofDay / 60, minutes: ofDay % 60)
    }

    private func moment(ofWall wall: TimeInterval, near now: Date) -> Date {
        let offset = { (date: Date) in timeZone.secondsFromGMT(for: date) }
        // By the clock as it goes the day before and the day after, which differ if it changes.
        let candidates = [-Self.day, Self.day].map {
            Date(timeIntervalSince1970: wall - Double(offset(Date(timeIntervalSince1970: wall + $0))))
        }
        let passes = candidates.filter { Self.wallClock(at: $0, in: timeZone) == wall }
        // An hour that repeats: the first pass, until `now` is in the second. One that is
        // skipped: as long after the change as it says.
        return passes.first { offset($0) == offset(now) } ?? passes.first ?? candidates[0]
    }
}
