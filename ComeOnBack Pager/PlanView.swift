//
//  PlanView.swift
//  ComeOnBack Pager
//
//  Create a planned position ("split LC2 @ 0940") — pick a position + a time
//  (clock / ASAP / SOON). One plan per position: a 409 surfaces an "Overwrite?"
//  confirm that retries with `overwrite: true`. Mirrors `PlanModal.svelte`.
//

import SwiftUI

struct PlanView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var pagingVM: PagingViewModel

    @State private var position: String?
    @State private var timeString: String?
    /// The moment that time means.
    @State private var timeAt: Date?
    @State private var clockMinutes: Int?
    @State private var selectedPreset: String?
    @State private var timePicker: TimeASAPPicker = .normal

    @State private var attempt = UUID()
    /// The board when the server refused, so the plan the overwrite question is about. A new
    /// plan needs no such check: the server refuses it if the position has one.
    @State private var askedOn: Facility?

    private let beBackMinutes = ["10", "15", "30", "40"]
    private let positionColumns = [GridItem(.adaptive(minimum: 90))]

    /// Every position defined across the facility's areas (deduped, order-preserving).
    private var knownPositions: [String] {
        var seen = Set<String>()
        return (pagingVM.facility?.areas ?? [])
            .flatMap { $0.positions.compactMap { $0 } }
            .filter { seen.insert($0).inserted }
    }

    private var existingPlan: PlannedPosition? {
        position.flatMap { pagingVM.facility?.plan(forPosition: $0) }
    }

    private var planAction: ConsoleAction {
        .createPlan(position: position ?? "", time: timeString ?? "", at: timeAt, existing: existingPlan,
                    overwrite: false, attempt: attempt)
    }
    private var overwriteAction: ConsoleAction {
        .createPlan(position: position ?? "", time: timeString ?? "", at: timeAt,
                    existing: (askedOn ?? pagingVM.facility)?.plan(forPosition: position ?? ""),
                    overwrite: true, attempt: attempt)
    }
    private var working: Bool { pagingVM.isRunning(planAction) }
    /// The server found a plan for this position, so ask whether to overwrite it.
    private var conflict: ActionFailure? {
        pagingVM.failure(for: planAction).flatMap { $0.code == "plan_exists" ? $0 : nil }
    }

    private var isSubmittable: Bool { !working && position != nil && timeString != nil }

    /// "Plan LC2 at 10:30", as the page form names what its button will do.
    private var planTitle: String {
        guard let position, let timeString else { return "Pick a position and a time" }
        return "Plan \(position) " + ((try? BasicTime(timeString)) != nil ? "at \(timeString)" : timeString)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let conflict {
                    overwriteConfirm(conflict)
                } else {
                    form
                }
            }
            .actionBanners(ownActions: [planAction]) { dismiss() }
            .navigationTitle("Plan a position")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Position")
                    LazyVGrid(columns: positionColumns, spacing: Spacing.sm) {
                        ForEach(knownPositions, id: \.self) { pos in
                            Button {
                                position = (position == pos) ? nil : pos
                            } label: {
                                SelectableChip(label: pos, selected: position == pos, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Time")
                    Picker("Time", selection: $timePicker) {
                        ForEach(TimeASAPPicker.allCases) { Text($0.description) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: timePicker) { _ in
                        switch timePicker {
                        case .normal: minuteSelected(clockMinutes)
                        case .asap: (timeString, timeAt) = ("ASAP", nil)
                        case .soon: (timeString, timeAt) = ("SOON", nil)
                        }
                    }
                }

                if timePicker == .normal {
                    HStack(spacing: Spacing.xl) {
                        // aspectRatio before frame: ClockView is a GeometryReader, so with
                        // the frame first it claimed a full-width square inside the
                        // ScrollView and pushed itself far below the picker.
                        ClockView(selectedMinute: clockMinutes, onMinuteSelected: minuteSelected,
                                  now: pagingVM.now, clock: pagingVM.clock)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 360)
                        VStack(spacing: Spacing.sm) {
                            ForEach(beBackMinutes, id: \.self) { minute in
                                Button {
                                    guard let mins = Int(minute) else { return }
                                    select(pagingVM.clock.pick(minutesAhead: mins, now: pagingVM.now()))
                                    selectedPreset = minute
                                } label: {
                                    SelectableChip(label: "\(minute) min", selected: selectedPreset == minute, minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .frame(width: 100)
                            }
                            PickedTimeOnThisIPad(time: timeString ?? " ", at: timeAt, maxWidth: 120)
                        }
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Text(timePicker.description).font(.largeTitle).bold()
                        .frame(maxWidth: .infinity).padding(.vertical, Spacing.sm)
                }

                Button(action: { create(overwrite: false) }) {
                    HStack {
                        if working { ProgressView() }
                        Text(planTitle)
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!isSubmittable)
            }
            .padding()
        }
    }

    @ViewBuilder
    private func overwriteConfirm(_ conflict: ActionFailure) -> some View {
        VStack(spacing: Spacing.xl) {
            Text("\(position ?? "") already has a plan"
                 + (existingPlan.map { " for \(displayTime($0.time))" } ?? "")
                 + ". Replace it?")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            if existingPlan?.status == "paged" {
                Text("Somebody is already paged for it. That page will be cancelled.")
                    .foregroundColor(.quiet)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: Spacing.xl * 2) {
                Button { pagingVM.dismiss(conflict) } label: {
                    Text("Back").frame(minWidth: 120, minHeight: 44)
                }
                .buttonStyle(.bordered)
                Button { create(overwrite: true) } label: {
                    Text("Replace the plan").font(.headline).frame(minWidth: 200, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(working)
            }
            .controlSize(.large)
            // The question takes the place of the form under the same finger.
            .ignoresEarlyTaps()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func minuteSelected(_ minute: Int?) {
        select(minute.map { pagingVM.clock.pick(minute: $0, now: pagingVM.now()) })
    }

    private func select(_ pick: FacilityClock.Pick?) {
        clockMinutes = pick?.time.minutes
        selectedPreset = nil
        timeString = pick?.time.stringValue
        timeAt = pick?.at
    }

    private func create(overwrite: Bool) {
        guard position != nil, timeString != nil else { return }
        let action = overwrite ? overwriteAction : planAction
        Task {
            if await pagingVM.perform(action) { dismiss() } else { askedOn = pagingVM.facility }
        }
    }
}

#if DEBUG
struct PlanView_Previews: PreviewProvider {
    static var previews: some View {
        PlanView().environmentObject(PagingViewModel.preview)
    }
}
#endif
