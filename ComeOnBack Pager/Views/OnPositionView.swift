//
//  OnPositionView.swift
//  ComeOnBack
//
//  Created by user on 7/4/23.
//
//  The ON POSITION (left) side: current reality only. Lone controllers tap straight
//  to "move off"; a team plugged in together (both members ON_POSITION) collapses to
//  one row that opens the team modal (move off / split).
//

import SwiftUI

struct OnPositionView: View {
    var items: [OnPositionRow]
    var body: some View {
        VStack(spacing: Spacing.sm) {
            BoardSectionTitle(title: "On position", count: items.count)

            if items.isEmpty {
                EmptyControllerView(message: "Nobody on position")
            } else {
                List {
                    ForEach(items) { item in
                        Group {
                            switch item {
                            case .single(let controller):
                                OnPositionCellView(controller: controller)
                            case .team(let unit):
                                NavigationLink {
                                    PagingView(target: .team(unit))
                                } label: {
                                    OnPositionTeamCellView(unit: unit)
                                }
                            }
                        }
                        .boardRowCard()
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// A team plugged in together, shown as one on-position row: the pair leading, time on
/// position under it, and the move-off affordance trailing — the same shape as a lone
/// controller's row.
struct OnPositionTeamCellView: View {
    @Environment(\.boardScale) private var scale
    @EnvironmentObject var pagingVM: PagingViewModel

    var unit: TeamUnit
    var body: some View {
        HStack(spacing: Spacing.md) {
            TeamLabel(unit: unit)

            Spacer(minLength: Spacing.xs)

            // Position over time on position, as in a lone controller's row. The list adds
            // the arrow that says this row opens something.
            VStack(alignment: .trailing, spacing: 0) {
                if let position = unit.ojti.position, !position.isEmpty {
                    Text(position).font(.title3.weight(.semibold))
                }
                Text(unit.ojti.atTime?.relative(to: pagingVM.now()) ?? "")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.quiet)
            }
            .shrinksToFit()
        }
        .padding(.leading, Spacing.md)
        .frame(minHeight: BoardColumns.rowHeight * scale)
        .spokenAsOne([
            TeamLabel(unit: unit).spoken,
            "on position \(unit.ojti.position ?? "not named")"
                + (unit.ojti.atTime.map { " for \($0.relative(to: pagingVM.now()))" } ?? ""),
        ])
    }
}

#if DEBUG
struct OnPositionView_Previews: PreviewProvider {
    static var previews: some View {
        OnPositionView(items: Controller.mock_data.map { .single($0) })
            .environmentObject(PagingViewModel.preview)
    }
}
#endif
