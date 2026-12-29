//
//  PagingView.swift
//  ComeOnBack
//
//  Created by Calvin Shultz on 3/11/23.
//
//  The page modal. Works on a `PageTarget` — a single controller or a whole training
//  team (R2). The time picker (clock / ASAP / SOON) and position grid are shared; the
//  submit routes to the controller or team endpoint, and teams gain move-on/off +
//  split affordances. If the page's position matches an unassigned plan, the board asks
//  what to do with that plan (§9.2, `PlanPrompt`).
//

import SwiftUI
import OSLog

/// What a page acts on: one controller, or a training team (paged in lockstep).
enum TimeASAPPicker: CaseIterable, Identifiable {
    case normal
    case asap
    case soon

    var id: Self { self }

    var description: String {
        switch self {
        case .normal:
            return "Normal"
        case .asap:
            return "ASAP"
        case .soon:
            return "SOON"
        }
    }
}

struct PagingView: View {
    let beBackMinutes = [
        "10", "15", "30", "40"
    ]

    private let logger = Logger(subsystem: Logger.subsystem, category: "PagingView")

    @Environment(\.dismiss) var dismiss
    @Environment(\.formClosed) private var formClosed
    @EnvironmentObject var pagingVM: PagingViewModel

    // The current selected time/position
    @State var beBackTimeString: String?
    /// The moment that time means.
    @State private var beBackAt: Date?
    @State var beBackPosition: String?

    // Handle the two sources of user input
    @State var clockBeBackMinutes: Int?
    @State var selectedBeBackMinutes: String?
    @State var timePicker: TimeASAPPicker = .normal

    /// The board when this opened, or when an attempt was last answered. What is sent carries
    /// the people as they were then, so a change made meanwhile is noticed.
    @State private var openedOn: Facility?

    var target: PageTarget

    private var targetAsOpened: PageTarget { openedOn?.current(target) ?? target }
    private var targetNow: PageTarget { pagingVM.facility?.current(target) ?? target }

    /// The controller whose state drives the picker — the OJTI for a team (both members
    /// share the be-back / status).
    private var lead: Controller {
        switch target {
        case .controller(let controller): return controller
        case .team(let unit): return unit.ojti
        }
    }
    private var isTeam: Bool { if case .team = target { return true }; return false }
    /// "AB", or "WM instructs HD" as on the board.
    private var label: String { target.phrase }
    /// Whoever of them has no app is paged all the same, and has to be called.
    private var withoutApp: [String] { targetNow.withoutApp }

    // Page and cancel share an id, as do move on and move off, so one of each covers both.
    private var pageInFlight: Bool { pagingVM.isRunning(.cancelPage(target)) }
    private var teamActions: [ConsoleAction] {
        guard case .team(let unit) = target else { return [] }
        return [.moveOffPosition(target), .splitTeam(unit)]
    }
    private var teamActionInFlight: Bool { teamActions.contains(where: pagingVM.isRunning) }
    private var ownActions: [ConsoleAction] { [.cancelPage(target)] + teamActions }

    var isSubmittable: Bool {
        !pageInFlight &&
        beBackTimeString != nil
    }
    var beBackText: String {
        let verb = "Page"
        guard let time = beBackTimeString else { return "\(verb) \(label)" }
        // "at" reads right only for clock times — sentinels flow directly
        // ("Page BB ASAP", not "Page BB at ASAP").
        let timePhrase = (try? BasicTime(time)) != nil ? "at \(time)" : time
        guard let position = beBackPosition else {
            return "\(verb) \(label) \(timePhrase)"
        }
        return "\(verb) \(label) \(timePhrase) for \(position)"
    }

    var body: some View {
        Group {
            if lead.status == .ON_POSITION {
                teamOnPositionView
            } else {
                GeometryReader { geometry in
                    pagingBody
                        // In half the width a team's buttons and dial need the room that larger
                        // text would take: they were cut off, and the dial's numbers overlapped.
                        .dynamicTypeSize(...(isTeam && geometry.size.width < 700 ? DynamicTypeSize.xxLarge : .accessibility5))
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .padding()
        .onAppear { openedOn = openedOn ?? pagingVM.facility }
        .onDisappear(perform: formClosed)
        .actionBanners(ownActions: ownActions) { dismiss() }
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private var pagingBody: some View {
        VStack(spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: 0) {
                Text(beBackText)
                    .font(.title2).bold()
                    .lineLimit(2).minimumScaleFactor(0.3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                PickedTimeOnThisIPad(at: beBackAt)
            }

            HStack(alignment: .top, spacing: Spacing.xl) {
                positionGrid
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                VStack(spacing: Spacing.md) {
                    Picker("Time Picker type", selection: $timePicker) {
                        ForEach(TimeASAPPicker.allCases) { option in
                            Text(option.description)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())

                    switch timePicker {
                    case .normal:
                        rightClockView
                    case .asap:
                        asapView
                    case .soon:
                        soonView
                    }
                    Spacer(minLength: 0)
                } // VStack
                .frame(maxWidth: .infinity)
            } // HStack

            pageButtons

            if !withoutApp.isEmpty {
                Label("No app, call \(withoutApp.joined(separator: " and ")).", systemImage: "iphone.slash")
                    .font(.callout.weight(.semibold))
            }
            if isTeam { teamSecondaryActions }
        } // VStack
        .onChange(of: timePicker) { _ in
            switch timePicker {
            case .normal:
                newMinuteSelected(minute: lead.beBack?.atTime?.minutes)
            case .asap:
                beBackTimeString = "ASAP"
                beBackAt = nil
            case .soon:
                beBackTimeString = "SOON"
                beBackAt = nil
            }
        }
        .onAppear {
            beBackTimeString = lead.beBack?.stringValue
            beBackAt = lead.beBack.flatMap(pagingVM.moment)
            beBackPosition = lead.beBack?.forPosition
            if beBackTimeString == "ASAP" {
                timePicker = .asap
            } else if beBackTimeString == "SOON" {
                timePicker = .soon
            } else {
                clockBeBackMinutes = lead.beBack?.atTime?.minutes
            }
        }
    }

    /// Well apart, because a tap meant for "Page" must not cancel. Below each other when the
    /// row is too narrow for the text size.
    private var pageButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xl * 2) {
                cancelButton
                pageButton.frame(minWidth: 200)
            }
            VStack(spacing: Spacing.xl + Spacing.lg) {
                pageButton
                cancelButton
            }
        }
    }

    /// Keeps its place when there is no page to cancel: another console may page them while
    /// this is open, and "Page" must not move from under a finger to make room.
    private var cancelButton: some View {
        let isPaged = lead.status == .PAGED_BACK
        // Quiet, not red: red is kept for a late page.
        return Button(action: cancelPage) {
            Label("Cancel page", systemImage: "bell.slash")
                .frame(minHeight: 56)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .controlSize(.large)
        .disabled(pageInFlight || !isPaged)
        .opacity(isPaged ? 1 : 0)
        .accessibilityHidden(!isPaged)
    }

    private var pageButton: some View {
        Button(action: pageBack) {
            HStack {
                if pageInFlight { ProgressView() }
                Text("Page")
            }
            .font(.title3.bold())
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.main)
        .controlSize(.large)
        .disabled(!isSubmittable)
    }

    /// Teams-only: move on position (with the selected position) and split, alongside
    /// the primary page button.
    @ViewBuilder
    private var teamSecondaryActions: some View {
        // In one row at every text size: a second one would push the form off the screen. The
        // longer words on "Split team" shrink instead.
        HStack(spacing: Spacing.xl) {
            Button {
                performThenClose(.moveOnPosition(targetAsOpened, position: beBackPosition))
            } label: {
                Label("Move on position", systemImage: "arrowshape.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(teamActionInFlight)
            .layoutPriority(1)

            splitButton(minHeight: nil)
        }
        // Other words on "Split team" move both buttons.
        .ignoresEarlyTaps(restartingOn: splitTitle)
        // Clear of "Cancel page" above.
        .padding(.top, Spacing.xl)
    }

    private var splitTitle: String? {
        guard case .team(let unit) = targetNow else { return nil }
        return unit.splitTitle
    }

    /// As they are now, not as the form opened on them: they may have been paged since, and then
    /// this has to say so and ask.
    @ViewBuilder
    private func splitButton(minHeight: CGFloat?) -> some View {
        if case .team(let unit) = targetNow {
            SplitTeamButton(unit: unit, minHeight: minHeight) { performThenClose(.splitTeam($0)) }
                .controlSize(.large)
                .disabled(teamActionInFlight)
        }
    }

    /// Teams-only: shown when the team is plugged in together — move off / split.
    @ViewBuilder
    private var teamOnPositionView: some View {
        VStack(spacing: Spacing.xl) {
            Text(label)
                .font(.largeTitle).bold()
            Text("On position\(lead.position.map { " \($0)" } ?? "")")
                .font(.title2)
                .foregroundStyle(Color.quiet)
                .padding(.bottom, Spacing.lg)
            Button {
                performThenClose(.moveOffPosition(targetAsOpened))
            } label: {
                Text("Move off position")
                    .font(.title3.bold())
                    .frame(maxWidth: 400, minHeight: 64)
            }
            .buttonStyle(.main)
            .controlSize(.large)
            .disabled(teamActionInFlight)
            splitButton(minHeight: 44)
                .padding(.top, Spacing.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var asapView: some View {
        sentinelCircle(text: "ASAP", meaning: "As soon as possible")
    }

    private var soonView: some View {
        sentinelCircle(text: "SOON", meaning: "Soon, at no set time")
    }

    /// Plain: the urgency is in the word, and red is kept for a late page.
    private func sentinelCircle(text: String, meaning: String) -> some View {
        ZStack {
            Circle().fill(Color.tileFill)
            Circle().strokeBorder(Color.primary, lineWidth: 2)
            VStack(spacing: Spacing.xs) {
                Text(text).font(.largeTitle.bold())
                Text(meaning).font(.callout).foregroundStyle(Color.quiet)
            }
            .shrinksToFit()
            .padding(Spacing.lg)
        }
        .frame(maxWidth: 220)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.sm)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var rightClockView: some View {
        ClockView(selectedMinute: clockBeBackMinutes, onMinuteSelected: newMinuteSelected,
                  now: pagingVM.now, clock: pagingVM.clock)
            .frame(maxWidth: 360)
            .aspectRatio(1, contentMode: .fit)

        HStack(spacing: Spacing.sm) {
            ForEach(beBackMinutes, id: \.self) { minute in
                Button {
                    guard let minutesAsInt = Int(minute) else { return }
                    select(pagingVM.clock.pick(minutesAhead: minutesAsInt, now: pagingVM.now()))
                    self.selectedBeBackMinutes = minute
                } label: {
                    SelectableChip(label: "\(minute) min", selected: selectedBeBackMinutes == minute, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Scrolls if there are more rows than fit, so it never pushes the buttons off the screen.
    @ViewBuilder
    private var positionGrid: some View {
        if let area = pagingVM.facility?.getArea(forController: lead) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Position")
                ScrollView {
                    PositionPicker(grid: area.grid, selection: $beBackPosition)
                }
                .scrollsOnlyWhenNeeded()
            }
        }
    }
}

// MARK: Functions

extension PagingView {

    func newMinuteSelected(minute: Int?) {
        logger.debug("newTimeSelected \(String(describing:minute))")
        select(minute.map { pagingVM.clock.pick(minute: $0, now: pagingVM.now()) })
    }

    private func select(_ pick: FacilityClock.Pick?) {
        clockBeBackMinutes = pick?.time.minutes
        selectedBeBackMinutes = nil
        beBackTimeString = pick?.time.stringValue
        beBackAt = pick?.at
    }

    func cancelPage() {
        performThenClose(.cancelPage(targetAsOpened))
    }

    func pageBack() {
        guard let beBackTime = beBackTimeString else {
            logger.error("beBackTimeString must be defined before calling submitBeBack()")
            return
        }

        performThenClose(.page(targetAsOpened, BeBack(timeString: beBackTime, dueAt: beBackAt, forPosition: beBackPosition)))
    }

    /// Run a write and close the screen only if it went through.
    private func performThenClose(_ action: ConsoleAction) {
        Task {
            if await pagingVM.perform(action, openedOn: openedOn) { dismiss() } else { openedOn = pagingVM.facility }
        }
    }
}

#if DEBUG
struct PagingView_Previews: PreviewProvider {
    static var previews: some View {
        PagingView(target: .controller(Controller.mock_data[0]))
            .environmentObject(PagingViewModel.preview)
            .previewInterfaceOrientation(.landscapeLeft)
            .previewDevice("iPad (10th generation)")
        PagingView(target: .controller(Controller.mock_data[1]))
            .environmentObject(PagingViewModel.preview)
            .previewInterfaceOrientation(.landscapeLeft)
            .previewDevice("iPad (10th generation)")
            .previewDisplayName("Not Registered")
    }
}
#endif
