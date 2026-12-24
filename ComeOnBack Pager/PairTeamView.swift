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

    private let columns = [GridItem(.adaptive(minimum: 90))]

    /// Signed-in controllers not already on a team — the only valid pairing candidates.
    private var unteamed: [Controller] {
        pagingVM.signedIn
            .filter { pagingVM.team(forInitials: $0.initials) == nil }
            .sorted { $0.initials < $1.initials }
    }

    private var pairAction: ConsoleAction? {
        guard let ojti = ojti.flatMap(pagingVM.getController(withInitials:)),
              let trainee = trainee.flatMap(pagingVM.getController(withInitials:)) else { return nil }
        return .pairTeam(ojti: ojti, trainee: trainee)
    }
    private var pairing: Bool { pairAction.map(pagingVM.isRunning) ?? false }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if unteamed.count < 2 {
                        ContentUnavailableFallback(text: "Need at least two signed-in, un-teamed controllers to pair a team.")
                    } else {
                        section(title: "OJTI", pool: unteamed, selection: $ojti, exclude: trainee)
                        section(title: "TRAINEE", pool: unteamed, selection: $trainee, exclude: ojti)

                        Button(action: pair) {
                            HStack {
                                if pairing { ProgressView().tint(.white) }
                                Text("Pair \(ojti ?? "—") + \(trainee ?? "—")")
                            }
                            .frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(pairing || pairAction == nil)
                        .padding(.horizontal)
                    }

                    if !pagingVM.teamUnits.isEmpty {
                        Divider().padding(.vertical)
                        SectionHeader("Current teams").padding(.horizontal)
                        ForEach(pagingVM.teamUnits) { unit in
                            HStack {
                                Text(unit.label).bold()
                                Spacer()
                                Button(role: .destructive) {
                                    Task { await pagingVM.perform(.splitTeam(unit)) }
                                } label: {
                                    Label("Split", systemImage: "person.2.slash")
                                }
                                .disabled(pagingVM.isRunning(.splitTeam(unit)))
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                .padding(.top)
            }
            .actionBanners(ownActions: [pairAction].compactMap { $0 }) { dismiss() }
            .navigationTitle("Training Teams")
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
            if await pagingVM.perform(pairAction) { dismiss() }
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
