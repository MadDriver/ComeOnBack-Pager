//
//  EarlyTaps.swift
//  ComeOnBack Pager
//
//  A screen that has just appeared, or whose buttons have just moved, ignores taps for half
//  a second: a finger already on its way to something else must not send or cancel a page.
//

import SwiftUI

struct EarlyTaps: Equatable {
    static let delay: TimeInterval = 0.5

    /// When the buttons came to where they are now.
    var shownAt: Date

    func ignores(at date: Date) -> Bool {
        date.timeIntervalSince(shownAt) < Self.delay
    }
}

extension View {
    /// Ignores taps for the first half second, and again each time `trigger` changes.
    func ignoresEarlyTaps<Trigger: Equatable>(restartingOn trigger: Trigger) -> some View {
        modifier(IgnoresEarlyTaps(trigger: trigger))
    }

    func ignoresEarlyTaps() -> some View {
        ignoresEarlyTaps(restartingOn: 0)
    }
}

private struct IgnoresEarlyTaps<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    // Nothing is accepted before the first appearance has been timed.
    @State private var taps = EarlyTaps(shownAt: .distantFuture)
    @State private var now = Date()

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!taps.ignores(at: now))
            .task(id: trigger) {
                taps = EarlyTaps(shownAt: Date())
                now = Date()
                try? await Task.sleep(nanoseconds: UInt64((EarlyTaps.delay + 0.02) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                now = Date()
            }
    }
}
