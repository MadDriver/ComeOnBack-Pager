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
    @EnvironmentObject var pagingVM: PagingViewModel

    var unit: TeamUnit
    /// The planned position this team's be-back fills, if any.
    var plan: PlannedPosition? = nil

    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            Color.clear.frame(width: BoardColumns.action, height: 1)

            TeamLabel(unit: unit)
                .controllerColumn()

            ZStack {
                if let beBack = unit.beBack {
                    RecallTimeLabel(time: displayTime(beBack.stringValue), at: pagingVM.moment(of: beBack))
                }
            }
            .frame(width: BoardColumns.time)

            ZStack {
                if let forPosition = unit.beBack?.forPosition { Text(forPosition) }
            }
            .font(.body.weight(.semibold))
            .frame(width: BoardColumns.position)

            ZStack {
                if let plan { PlanBadge(position: plan.position) }
            }
            .frame(width: BoardColumns.plan, alignment: .leading)

            ZStack {
                if let beBack = unit.beBack { AckIcon(acknowledged: beBack.acknowledged) }
            }
            .frame(width: BoardColumns.status)

            Spacer(minLength: 0)
        }
        .shrinksToFit()
        .frame(minHeight: BoardColumns.rowHeight)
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
