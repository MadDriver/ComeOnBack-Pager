//
//  HoleCellView.swift
//  ComeOnBack Pager
//
//  An unassigned planned-position "hole" on the AVAILABLE (right) side —
//  "LC2 @ 09:40 — unassigned". Tapping (via its NavigationLink) opens the assign
//  modal. Mirrors the dashed warning row in the web console's `BoardRow.svelte`.
//

import SwiftUI

struct HoleCellView: View {
    @Environment(\.boardScale) private var scale
    @EnvironmentObject var pagingVM: PagingViewModel

    var plan: PlannedPosition

    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            Image(systemName: "calendar.badge.clock")
                .foregroundColor(.pendingOrange)
                .accessibilityLabel("Plan")
                .frame(width: BoardColumns.action * scale)

            Text(plan.position)
                .font(.title3).bold()
                .controllerColumn()

            RecallTimeLabel(time: displayTime(plan.time), at: pagingVM.moment(of: plan))
                .frame(width: BoardColumns.time * scale)

            Text("Nobody assigned")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.pendingOrange)
                .padding(.horizontal, Spacing.sm).padding(.vertical, 3)
                .overlay(Capsule().stroke(Color.pendingOrange, lineWidth: 1.5))
                .frame(width: BoardColumns.position * scale + BoardColumns.plan * scale + BoardColumns.status * scale + BoardColumns.spacing * 2,
                       alignment: .leading)

            Spacer(minLength: 0)
        }
        .shrinksToFit()
        .frame(minHeight: BoardColumns.rowHeight * scale)
        .spokenAsOne([
            "Plan \(plan.position) for \(displayTime(plan.time))",
            pagingVM.moment(of: plan).flatMap(pagingVM.clock.timeOnThisIPad).map { "\($0.stringValue) on this iPad" },
            "nobody assigned",
        ])
    }
}

#if DEBUG
struct HoleCellView_Previews: PreviewProvider {
    static var previews: some View {
        List {
            HoleCellView(plan: PlannedPosition(
                id: 1, position: "LC2", time: "09:40",
                status: "planned", controllerInitials: nil, teamId: nil
            ))
        }
        .environmentObject(PagingViewModel.preview)
    }
}
#endif
