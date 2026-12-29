//
//  TimeOnThisIPad.swift
//  ComeOnBack Pager
//
//  The small line under a time of the facility: the same moment on this iPad's own clock.
//  Nothing at all while both clocks show the same, as they do at the facility.
//

import SwiftUI

struct TimeOnThisIPad: View {
    @EnvironmentObject var pagingVM: PagingViewModel
    var at: Date?

    var body: some View {
        if let time = at.flatMap(pagingVM.clock.timeOnThisIPad) {
            Text("\(time.stringValue) on this iPad")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.quiet)
        }
    }
}

/// A time in the be-back column of a board row.
struct RecallTimeLabel: View {
    @Environment(\.boardScale) private var scale
    let time: String
    let at: Date?
    /// The time is acknowledged while the position is not, so the row as a whole still waits.
    var acknowledgedAlone = false
    /// A team in which only one has acknowledged the time.
    var team: TeamUnit?

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 0) {
            // Beside the time, or under it when the text is too large for both in one line.
            if textSize.isAccessibilitySize {
                Text(time).font(.title3.weight(.semibold).monospacedDigit())
                check
            } else {
                HStack(spacing: 2) {
                    Text(time).font(.title3.weight(.semibold).monospacedDigit())
                    check
                }
            }
            if let team { TeamHalfMarks(unit: team, half: .time) }
            TimeOnThisIPad(at: at)
                // Wider than the column, or it would shrink: the gaps beside it are free.
                .frame(width: BoardColumns.time * scale + BoardColumns.spacing * 2)
                .padding(.horizontal, -BoardColumns.spacing)
        }
    }
}

extension RecallTimeLabel {
    @ViewBuilder
    private var check: some View {
        if acknowledgedAlone {
            Image(systemName: "checkmark")
                .font(.footnote.weight(.bold))
                .foregroundColor(.ackGreen)
                .accessibilityLabel("acknowledged")
        }
    }
}

/// The same line in a form. It keeps its place while nothing is picked, so that a tap on the
/// dial doesn't move the dial.
struct PickedTimeOnThisIPad: View {
    @EnvironmentObject var pagingVM: PagingViewModel
    /// The facility's time, where the form doesn't show it anyway.
    var time: String?
    var at: Date?
    var maxWidth: CGFloat?

    var body: some View {
        if pagingVM.clock.timeOnThisIPad(at: at ?? pagingVM.now()) != nil {
            VStack(spacing: 0) {
                if let time {
                    Text(time).font(.title3.weight(.semibold).monospacedDigit())
                }
                ZStack {
                    TimeOnThisIPad(at: at)
                    if at == nil { Text(" ").font(.caption) }
                }
            }
            .shrinksToFit()
            .frame(maxWidth: maxWidth)
        }
    }
}
