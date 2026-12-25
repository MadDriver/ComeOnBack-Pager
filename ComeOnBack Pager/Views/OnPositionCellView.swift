import SwiftUI

struct OnPositionCellView: View {
    @Environment(\.boardScale) private var scale
    @EnvironmentObject var pagingVM: PagingViewModel

    var controller: Controller

    private var moveAction: ConsoleAction { .moveOffPosition(.controller(controller)) }

    private var spoken: String {
        let since = controller.atTime.map { " for \($0.relative(to: pagingVM.now()))" } ?? ""
        return [controller.initials, controller.name, "on position \(controller.position ?? "not named")\(since)"]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            ControllerLabel(initials: controller.initials, name: controller.name)

            Spacer(minLength: Spacing.xs)

            VStack(alignment: .trailing, spacing: 0) {
                if let position = controller.position, !position.isEmpty {
                    Text(position).font(.title3.weight(.semibold))
                } else {
                    Text("No position").font(.caption).foregroundStyle(Color.quiet)
                }
                Text(controller.atTime?.relative(to: pagingVM.now()) ?? "")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.quiet)
            }
            .shrinksToFit()

            Group {
                if pagingVM.isRunning(moveAction) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Color.accentColor))
                } else {
                    Image(systemName: "arrowshape.right")
                        .markSize()
                        .foregroundStyle(Color.quiet)
                }
            }
            .frame(width: BoardColumns.status * scale)
        }
        .padding(.leading, Spacing.md)
        .frame(minHeight: BoardColumns.rowHeight * scale)
        .contentShape(Rectangle()) // the whole row is the move-off target
        .onTapGesture {
            Task { await pagingVM.perform(moveAction) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint("Moves \(controller.initials) off position")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Task { await pagingVM.perform(moveAction) } }
    }
}

struct OnPositionCellView_Previews: PreviewProvider {
    static var previews: some View {
        VStack {
            OnPositionCellView(controller: Controller.mock_data[0])
            OnPositionCellView(controller: Controller.mock_data[1])
            OnPositionCellView(controller: Controller.mock_data[2])
        }
    }
}
