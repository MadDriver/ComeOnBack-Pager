import SwiftUI

struct AvailableCellView: View {
    @Environment(\.boardScale) private var scale
    @EnvironmentObject var pagingVM: PagingViewModel

    var controller: Controller
    /// The planned position this be-back fills, if any — shown as a "plan:" badge.
    var plan: PlannedPosition? = nil

    private var moveAction: ConsoleAction { .moveOnPosition(.controller(controller), position: nil) }

    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            moveButton
                .frame(width: BoardColumns.action * scale)

            ControllerLabel(initials: controller.initials, name: controller.name, hasApp: controller.registered)
                .controllerColumn()

            if let beBack = controller.beBack {
                VStack(spacing: 0) {
                    HStack(spacing: BoardColumns.spacing) {
                        RecallTimeLabel(time: beBack.stringValue, at: pagingVM.moment(of: beBack),
                                        acknowledgedAlone: beBack.acknowledgement == .timeOnly)
                            .frame(width: BoardColumns.time * scale)

                        PagePositionLabel(position: beBack.forPosition, isNew: beBack.acknowledgement == .timeOnly)
                            .frame(width: BoardColumns.position * scale)

                        ZStack {
                            if let plan { PlanBadge(position: plan.position) }
                        }
                        .frame(width: BoardColumns.plan * scale, alignment: .leading)
                    }
                    PageNoticeLines(people: [controller])
                }
            } else {
                TimeOnBreak(controller: controller)
            }

            ZStack { statusColumn }
                .frame(width: BoardColumns.status * scale)

            Spacer(minLength: 0)
        }
        .shrinksToFit()
        .frame(minHeight: BoardColumns.rowHeight * scale)
        .spokenAsOne(spoken)
        .accessibilityAction(named: "Move \(controller.initials) on position") { move() }
        .reachedByPhoneAction(waitsForCall ? controller : nil) { controller in
            Task { await pagingVM.perform(.acknowledge(controller)) }
        }
    }

    private var waitsForCall: Bool {
        !controller.registered && controller.beBack.map { $0.acknowledgement != .all } == true
    }

    private var spoken: [String?] {
        let who = [controller.initials, controller.name, controller.registered ? nil : "no app"]
        guard let beBack = controller.beBack else {
            return who + [controller.atTime.map { "on break \($0.relative(to: pagingVM.now()))" }]
        }
        let own = pagingVM.moment(of: beBack).flatMap(pagingVM.clock.timeOnThisIPad)
        return who + RowSpeech.page(beBack, onThisIPad: own, plan: plan) + [beBack.acknowledgement.spoken]
            + PageNotice.all(for: [controller], serverTime: pagingVM.serverTime).map(\.text)
    }

    private func move() { Task { await pagingVM.perform(moveAction) } }

    @ViewBuilder
    private var moveButton: some View {
        let moving = pagingVM.isRunning(moveAction)
        Button(action: move) {
            if moving {
                ProgressView().tint(.accentColor)
            } else {
                Image(systemName: "arrowshape.left").markSize()
            }
        }
        .buttonStyle(.plain)
        .disabled(moving)
        .accessibilityLabel("Move \(controller.initials) on position")
    }

    /// The page's mark. For someone without the app the console acknowledges, once they
    /// were reached by phone: until then the mark is a button with a phone in it.
    @ViewBuilder
    private var statusColumn: some View {
        if let beBack = controller.beBack {
            if controller.registered || beBack.acknowledgement == .all {
                AckMark(acknowledgement: beBack.acknowledgement)
            } else {
                ReachedByPhoneButton(controller: controller)
            }
        }
    }
}

#if DEBUG
struct StripView_Previews: PreviewProvider {
    static var previews: some View {
        List {
            AvailableCellView(controller: Controller.mock_data[0])
            AvailableCellView(controller: Controller.mock_data[1])
        }
        .environmentObject(PagingViewModel.preview)
    }
}
#endif
