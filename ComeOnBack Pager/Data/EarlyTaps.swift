//
//  EarlyTaps.swift
//  ComeOnBack Pager
//
//  When a screen takes taps again after its buttons have appeared or moved: half a second
//  later, so that a finger already on its way to something else does not send or cancel a
//  page. What counts as "moved" is the order of what lies under the finger, not a refresh
//  that leaves everything in place.
//

import Foundation

struct EarlyTaps: Equatable {
    static let delay: TimeInterval = 0.5
    /// However often things move, the screen takes taps again after this long: a board that
    /// changes several times a second must not be dead for as long as it does.
    static let longestDead: TimeInterval = 2

    /// When the buttons came to where they are now.
    private(set) var shownAt: Date
    /// When the present stretch without taps began.
    private(set) var deadSince: Date

    init(shownAt: Date) {
        self.shownAt = shownAt
        deadSince = shownAt
    }

    func ignores(at date: Date) -> Bool {
        date.timeIntervalSince(shownAt) < Self.delay
    }

    /// The buttons have moved. Starts the half second again, unless taps have been ignored
    /// for `longestDead` already.
    mutating func moved(at date: Date) {
        if ignores(at: date) {
            guard date.timeIntervalSince(deadSince) < Self.longestDead - Self.delay else { return }
        } else {
            deadSince = date
        }
        shownAt = date
    }
}
