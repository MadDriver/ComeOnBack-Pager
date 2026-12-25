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

            ZStack {
                if let beBack = unit.beBack {
                    RecallTimeLabel(time: displayTime(beBack.stringValue), at: pagingVM.moment(of: beBack),
                                    acknowledgedAlone: unit.acknowledgement == .timeOnly)
                }
            }
            .frame(width: BoardColumns.time * scale)

            ZStack {
                if let beBack = unit.beBack {
                    PagePositionLabel(position: beBack.forPosition, isNew: unit.acknowledgement == .timeOnly)
                }
            }
            .frame(width: BoardColumns.position * scale)

            ZStack {
                if let plan { PlanBadge(position: plan.position) }
            }
            .frame(width: BoardColumns.plan * scale, alignment: .leading)

            ZStack {
                if unit.beBack != nil {
                    if let toCall = unit.stillToCall.first {
                        // The page reaches this one only by phone; the button marks them reached.
                        ReachedByPhoneButton(
                            controller: toCall, names: true, other: toCall.initials == unit.ojti.initials ? unit.trainee : unit.ojti
                        )
                    } else {
                        VStack(spacing: 0) {
                            AckMark(acknowledgement: unit.acknowledgement)
                            // One of the two has acknowledged: the team still waits for the other.
                            if unit.onlyAcknowledgedBy != nil {
                                Text("1 of 2").font(.caption2.weight(.semibold)).foregroundColor(.quiet)
                            }
                        }
                        .accessibilityElement(children: .ignore)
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
