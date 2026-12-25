import SwiftUI

struct AvailableCellView: View {
    @EnvironmentObject var pagingVM: PagingViewModel

    var controller: Controller
    /// The planned position this be-back fills, if any — shown as a "plan:" badge.
    var plan: PlannedPosition? = nil

    private var moveAction: ConsoleAction { .moveOnPosition(.controller(controller), position: nil) }
    private var ackAction: ConsoleAction { .acknowledge(controller) }

    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            moveButton
                .frame(width: BoardColumns.action)

            ControllerLabel(initials: controller.initials, name: controller.name, hasApp: controller.registered)
                .controllerColumn()

            ZStack {
                if let beBack = controller.beBack {
                    RecallTimeLabel(time: beBack.stringValue, at: pagingVM.moment(of: beBack),
                                    acknowledgedAlone: beBack.acknowledgement == .timeOnly)
                }
            }
            .frame(width: BoardColumns.time)

            ZStack {
                if let beBack = controller.beBack {
                    PagePositionLabel(position: beBack.forPosition, isNew: beBack.acknowledgement == .timeOnly)
                }
            }
            .frame(width: BoardColumns.position)

            ZStack {
                if let plan { PlanBadge(position: plan.position) }
            }
            .frame(width: BoardColumns.plan, alignment: .leading)

            ZStack { statusColumn }
                .frame(width: BoardColumns.status)

            Spacer(minLength: 0)
        }
        .shrinksToFit()
        .frame(minHeight: BoardColumns.rowHeight)
    }

    @ViewBuilder
    private var moveButton: some View {
        let moving = pagingVM.isRunning(moveAction)
        Button {
            Task { await pagingVM.perform(moveAction) }
        } label: {
            if moving {
                ProgressView().tint(.accentColor)
            } else {
                Image(systemName: "arrowshape.left")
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
                let acknowledging = pagingVM.isRunning(ackAction)
                // A real Button, like `moveButton`: an `.onTapGesture` here lost the tap to
                // the row's NavigationLink, so ack-by-phone never fired.
                Button {
                    Task { await pagingVM.perform(ackAction) }
                } label: {
                    Group {
                        if acknowledging {
                            ProgressView()
                        } else {
                            Image(systemName: "phone.fill")
                                .font(.footnote.weight(.semibold))
                                .frame(width: 32, height: 32)
                                .overlay(
                                    RoundedRectangle(cornerRadius: Radius.chip)
                                        .strokeBorder(Color.pendingOrange, lineWidth: 2)
                                )
                                .foregroundColor(.pendingOrange)
                        }
                    }
                    .frame(width: BoardColumns.status, height: BoardColumns.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(acknowledging)
                .accessibilityLabel(
                    "\(beBack.acknowledgement.spoken). Acknowledge for \(controller.initials), reached by phone"
                )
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
