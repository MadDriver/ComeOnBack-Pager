//
//  AssignPlanView.swift
//  ComeOnBack Pager
//
//  Fill an unassigned planned position: pick a controller or a team — one action, the
//  assignment pages them for the plan's position/time. Also offers cancelling the
//  plan. Teamed controllers are paged through their team, so they're kept out of the
//  single list. Mirrors the web console's `AssignPlanModal.svelte`.
//

import SwiftUI

struct AssignPlanView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.formClosed) private var formClosed
    @EnvironmentObject var pagingVM: PagingViewModel

    var plan: PlannedPosition

    /// `picked` opens with these initials chosen.
    init(plan: PlannedPosition, picked: String? = nil) {
        self.plan = plan
        _pickedController = State(initialValue: picked)
    }

    @State private var pickedController: String?
    @State private var pickedTeam: Int?
    /// The board when this opened, or when an attempt was last answered. What is sent carries
    /// the people as they were then, so a change made meanwhile is noticed.
    @State private var openedOn: Facility?

    private let columns = [GridItem(.adaptive(minimum: 90))]

    private var singles: [Controller] {
        pagingVM.signedIn
            .filter { pagingVM.team(forInitials: $0.initials) == nil }
            .sorted { $0.initials < $1.initials }
    }

    private var assignee: PageTarget? {
        if let controller = singles.first(where: { $0.initials == pickedController }) {
            return .controller(controller)
        }
        return pagingVM.teamUnits.first { $0.id == pickedTeam }.map { .team($0) }
    }

    /// "at 09:40", but plain "ASAP".
    private var when: String {
        (try? BasicTime(plan.time)) != nil ? "at \(displayTime(plan.time))" : plan.time
    }

    private var planAsOpened: PlannedPosition { openedOn?.current(plan) ?? plan }

    private var working: Bool { pagingVM.isRunning(.cancelPlan(plan)) }
    private var canAssign: Bool { !working && assignee != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Whoever is assigned is paged for \(plan.position) \(when).")
                    .foregroundColor(.quiet)

                if !pagingVM.teamUnits.isEmpty {
                    SectionHeader("Teams")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: Spacing.md) {
                        ForEach(pagingVM.teamUnits) { unit in
                            Button {
                                pickedTeam = (pickedTeam == unit.team.id) ? nil : unit.team.id
                                pickedController = nil
                            } label: {
                                SelectableChip(
                                    label: unit.phrase,
                                    detail: unit.withoutApp.isEmpty
                                        ? nil : "No app: \(unit.withoutApp.map(\.initials).joined(separator: ", "))",
                                    selected: pickedTeam == unit.team.id
                                )
                                .accessibilityLabel(unit.phrase + (unit.withoutApp.isEmpty
                                    ? "" : ", no app: \(unit.withoutApp.map(\.initials).joined(separator: ", "))"))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                SectionHeader("Controllers")
                LazyVGrid(columns: columns, spacing: Spacing.md) {
                    ForEach(singles) { controller in
                        let selected = pickedController == controller.initials
                        Button {
                            pickedController = selected ? nil : controller.initials
                            pickedTeam = nil
                        } label: {
                            SelectableChip(
                                label: controller.initials, icon: controller.registered ? nil : "iphone.slash",
                                selected: selected
                            )
                            .accessibilityLabel(controller.initials + (controller.registered ? "" : ", no app"))
                        }
                        .buttonStyle(.plain)
                    }
                }

                // As in the page form: cancelling on the left, well apart from the main button.
                HStack(spacing: Spacing.xl * 2) {
                    Button(action: cancelPlan) {
                        Label("Cancel plan", systemImage: "calendar.badge.minus")
                            .frame(minHeight: 56).padding(.horizontal)
                    }
                    .buttonStyle(.bordered)
                    .tint(.primary)
                    .controlSize(.large)
                    .disabled(working)

                    Button(action: assign) {
                        HStack {
                            if working { ProgressView() }
                            Text(assignee.map { "Assign and page \($0.phrase)" } ?? "Assign and page")
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.main)
                    .controlSize(.large)
                    .disabled(!canAssign)
                }
                .padding(.top, Spacing.sm)

                // The page reaches them only if somebody calls.
                if let withoutApp = assignee?.withoutApp, !withoutApp.isEmpty {
                    Label("No app, call \(withoutApp.joined(separator: " and ")).", systemImage: "iphone.slash")
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
        .onAppear { openedOn = openedOn ?? pagingVM.facility }
        .onDisappear(perform: formClosed)
        // Assign and cancel share an id, so this covers both.
        .actionBanners(ownActions: [.cancelPlan(plan)]) { dismiss() }
        .navigationTitle("Fill \(plan.position) \(when)")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
    }

    private func assign() {
        guard let assignee else { return }
        performThenClose(.assignPlan(planAsOpened, to: openedOn?.current(assignee) ?? assignee))
    }

    private func cancelPlan() {
        performThenClose(.cancelPlan(planAsOpened))
    }

    private func performThenClose(_ action: ConsoleAction) {
        Task {
            if await pagingVM.perform(action, openedOn: openedOn) { dismiss() } else { openedOn = pagingVM.facility }
        }
    }
}

#if DEBUG
struct AssignPlanView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            AssignPlanView(plan: PlannedPosition(
                id: 1, position: "LC2", time: "09:40",
                status: "planned", controllerInitials: nil, teamId: nil
            ))
            .environmentObject(PagingViewModel.preview)
        }
    }
}
#endif
