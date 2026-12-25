//
//  IgnoresEarlyTaps.swift
//  ComeOnBack Pager
//
//  A screen that has just appeared, or whose buttons have just moved, ignores taps for half
//  a second: a finger already on its way to something else must not send or cancel a page.
//  `EarlyTaps` decides; this applies it to a view.
//

import SwiftUI

extension View {
    /// Ignores taps for the first half second, and again each time `trigger` changes: pass
    /// whatever says where the buttons are, such as the order of the rows. `report` is told
    /// each time it stops or starts taking taps.
    func ignoresEarlyTaps<Trigger: Equatable>(
        restartingOn trigger: Trigger, report: ((Bool) -> Void)? = nil
    ) -> some View {
        modifier(IgnoresEarlyTaps(trigger: trigger, report: report))
    }

    func ignoresEarlyTaps() -> some View {
        ignoresEarlyTaps(restartingOn: 0)
    }
}

private struct IgnoresEarlyTaps<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    let report: ((Bool) -> Void)?
    /// Nil until the first appearance has been timed: nothing is accepted before.
    @State private var taps: EarlyTaps?
    @State private var now = Date()

    private var ignoring: Bool { taps?.ignores(at: now) ?? true }

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!ignoring)
            // In the same update that moves the buttons, not a moment later.
            .onChange(of: trigger) { _ in
                let date = Date()
                taps?.moved(at: date)
                now = date
            }
            // Back in view after a form pushed over it: the rows slide in under the finger.
            .onAppear {
                let date = Date()
                taps?.moved(at: date)
                now = date
            }
            .onChange(of: ignoring) { report?($0) }
            // Looks again once the half second is over. A move that `EarlyTaps` does not
            // count leaves `taps` as it is, and with it the waiting already under way.
            .task(id: taps) {
                guard let taps else {
                    let date = Date()
                    self.taps = EarlyTaps(shownAt: date)
                    now = date
                    return
                }
                let wait = taps.shownAt.addingTimeInterval(EarlyTaps.delay + 0.02).timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                guard !Task.isCancelled else { return }
                now = Date()
            }
    }
}

private struct FormClosedKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// For a form pushed over the board to call once it is gone, so that the board waits
    /// its half second from then and not from when the form began to slide away.
    var formClosed: () -> Void {
        get { self[FormClosedKey.self] }
        set { self[FormClosedKey.self] = newValue }
    }
}

extension View {
    /// The height in whole points, for noticing that what lies below has moved. Of all of
    /// it together when this is several views side by side: each alone would report only
    /// itself, and one of them going away would pass unnoticed.
    func reportingHeight(to height: Binding<Int>) -> some View {
        VStack(spacing: 0) { self }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: HeightKey.self, value: Int(proxy.size.height.rounded()))
            })
            .onPreferenceChange(HeightKey.self) { height.wrappedValue = $0 }
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}
