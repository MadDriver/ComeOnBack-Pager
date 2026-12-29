//
//  PairTeamView.swift
//  ComeOnBack Pager
//
//  Pair an OJTI with a trainee into a training team, and split existing teams. Both
//  members must be signed in and un-teamed (the server 409s otherwise; the pickers
//  pre-filter). Mirrors the web console's `PairTeamModal.svelte`.
//

import SwiftUI

struct PairTeamView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var pagingVM: PagingViewModel

    @State private var ojti: String?
    @State private var trainee: String?
    /// The board when this opened: the people are sent as it had them, so that what another
    /// console did meanwhile is noticed.
    @State private var openedOn: Facility?
    /// The splits tried here: one that turns out to have worked closes the screen as well.
    @State private var splits: [ConsoleAction] = []

    private let columns = [GridItem(.adaptive(minimum: 90))]

    private var unteamed: [Controller] { pagingVM.unteamed }

    private var pairAction: ConsoleAction? {
        guard let ojti = ojti.flatMap(asOpened), let trainee = trainee.flatMap(asOpened) else { return nil }
        return .pairTeam(ojti: ojti, trainee: trainee)
    }
    /// Somebody who has signed in since is as the board has them: they were not to be picked before.
    private func asOpened(_ initials: String) -> Controller? {
        guard let now = pagingVM.getController(withInitials: initials) else { return nil }
        return openedOn?.current(now).flatMap { $0.status == .NOT_SIGNED_IN ? nil : $0 } ?? now
    }
    private var pairing: Bool { pairAction.map(pagingVM.isRunning) ?? false }
    private var pairTitle: String {
        guard let ojti, let trainee else { return "Pick an instructor and a trainee" }
        return "Pair: \(ojti) instructs \(trainee)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if unteamed.count < 2 {
                        ContentUnavailableFallback(text: "A team needs two people who are signed in and not in a team yet.")
                    } else {
                        section(title: "Instructor (OJTI)", pool: unteamed, selection: $ojti, exclude: trainee)
                        section(title: "Trainee", pool: unteamed, selection: $trainee, exclude: ojti)

                        Button(action: pair) {
                            HStack {
                                if pairing { ProgressView() }
                                Text(pairTitle)
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.main)
                        .controlSize(.large)
                        .disabled(pairing || pairAction == nil)
                        .padding(.horizontal)
                    }

                    if !pagingVM.teamUnits.isEmpty {
                        Divider().padding(.vertical)
                        SectionHeader("Current teams").padding(.horizontal)
                        ForEach(pagingVM.teamUnits) { unit in
                            HStack {
                                TeamLabel(unit: unit)
                                Spacer()
                                SplitTeamButton(unit: unit, split: split)
                                    .disabled(pagingVM.isRunning(.splitTeam(unit)))
                            }
                            .padding(.horizontal)
                            .padding(.vertical, Spacing.xs)
                        }
                        // A pick leaves the other list, which can move the rows as well.
                        .ignoresEarlyTaps(restartingOn: pagingVM.teamsOrder + ["picked", ojti ?? "", trainee ?? ""])
                    }
                }
                .padding(.top)
            }
            .actionBanners(ownActions: [pairAction].compactMap { $0 } + splits) { dismiss() }
            .onAppear { openedOn = openedOn ?? pagingVM.facility }
            .navigationTitle("Teams")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func section(title: String, pool: [Controller], selection: Binding<String?>, exclude: String?) -> some View {
        SectionHeader(title).padding(.horizontal)
        LazyVGrid(columns: columns, spacing: Spacing.md) {
            ForEach(pool.filter { $0.initials != exclude }) { controller in
                let selected = selection.wrappedValue == controller.initials
                Button {
                    selection.wrappedValue = selected ? nil : controller.initials
                } label: {
                    SelectableChip(label: controller.initials, selected: selected)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    private func pair() {
        guard let pairAction else { return }
        Task {
            if await pagingVM.perform(pairAction, openedOn: openedOn) { dismiss() } else { openedOn = pagingVM.facility }
        }
    }

    /// Closes, because Undo is offered on the board underneath, and only for a few seconds.
    private func split(_ unit: TeamUnit) {
        let action = ConsoleAction.splitTeam(unit)
        splits = splits.filter { $0.id != action.id } + [action]
        Task {
            if await pagingVM.perform(action) { dismiss() }
        }
    }
}

#if DEBUG
struct PairTeamView_Previews: PreviewProvider {
    static var previews: some View {
        PairTeamView().environmentObject(PagingViewModel.preview)
    }
}
#endif
