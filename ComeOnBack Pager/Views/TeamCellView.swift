//
//  TeamCellView.swift
//  ComeOnBack Pager
//
//  A training-team row on the AVAILABLE (right) side: the paired OJTI + trainee shown
//  as one unit, with the shared be-back (time / for-position / acknowledged) and any
//  planned position it fills. Tapping the row (via its NavigationLink) opens the team
//  page modal. Mirrors the web console's team row in `BoardRow.svelte`.
//

import SwiftUI

struct TeamCellView: View {
    @Environment(\.boardScale) private var scale
    @EnvironmentObject var pagingVM: PagingViewModel

    var unit: TeamUnit
    /// The planned position this team's be-back fills, if any.
    var plan: PlannedPosition? = nil

    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            Color.clear.frame(width: BoardColumns.action * scale, height: 1)

            TeamLabel(unit: unit)
                .controllerColumn()

            if let beBack = unit.beBack {
                VStack(spacing: 0) {
                    HStack(spacing: BoardColumns.spacing) {
                        RecallTimeLabel(time: displayTime(beBack.stringValue), at: pagingVM.moment(of: beBack),
                                        acknowledgedAlone: unit.acknowledgement == .timeOnly,
                                        team: TeamHalfMarks.areNeeded(for: unit, .time) ? unit : nil)
                            .frame(width: BoardColumns.time * scale)

                        PagePositionLabel(
                            position: beBack.forPosition, isNew: unit.acknowledgement == .timeOnly,
                            team: TeamHalfMarks.areNeeded(for: unit, .position) ? unit : nil
                        )
                            .frame(width: BoardColumns.position * scale)

                        ZStack {
                            if let plan { PlanBadge(position: plan.position) }
                        }
                        .frame(width: BoardColumns.plan * scale, alignment: .leading)
                    }
                    PageNoticeLines(people: [unit.ojti, unit.trainee])
                }
            } else {
                TimeOnBreak(controller: unit.ojti)
            }

            ZStack {
                if unit.beBack != nil {
                    if let toCall = unit.stillToCall.first {
                        // The page reaches this one only by phone; the button marks them reached.
                        ReachedByPhoneButton(
                            controller: toCall, names: true, other: toCall.initials == unit.ojti.initials ? unit.trainee : unit.ojti
                        )
                    } else {
                        // While only one has acknowledged, the time and the position say who.
                        AckMark(acknowledgement: unit.acknowledgement)
                            .accessibilityLabel(
                                unit.onlyAcknowledgedBy.map { "Acknowledged by \($0) only" } ?? unit.acknowledgement.spoken
                            )
                    }
                }
            }
            .frame(width: BoardColumns.status * scale)

            Spacer(minLength: 0)
        }
        .shrinksToFit()
        .frame(minHeight: BoardColumns.rowHeight * scale)
        .spokenAsOne(spoken)
        .reachedByPhoneAction(unit.beBack == nil ? nil : unit.stillToCall.first) { toCall in
            Task { await pagingVM.perform(.acknowledge(toCall)) }
        }
    }

    private var spoken: [String?] {
        let who = [TeamLabel(unit: unit).spoken]
        guard let beBack = unit.beBack else {
            return who + [unit.ojti.atTime.map { "on break \($0.relative(to: pagingVM.now()))" }]
        }
        let own = pagingVM.moment(of: beBack).flatMap(pagingVM.clock.timeOnThisIPad)
        return who + RowSpeech.page(beBack, onThisIPad: own, plan: plan) + RowSpeech.acknowledged(by: unit)
            + PageNotice.all(for: [unit.ojti, unit.trainee], serverTime: pagingVM.serverTime).map(\.text)
    }
}

#if DEBUG
struct TeamCellView_Previews: PreviewProvider {
    static var previews: some View {
        List {
            TeamCellView(unit: TeamUnit(
                team: TrainingTeam(id: 1, ojti: "AA", trainee: "BB"),
                ojti: Controller.mock_data[0],
                trainee: Controller.mock_data[1]
            ))
        }
        .environmentObject(PagingViewModel.preview)
    }
}
#endif
