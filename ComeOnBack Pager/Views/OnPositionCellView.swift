import SwiftUI

struct OnPositionCellView: View {
    @EnvironmentObject var pagingVM: PagingViewModel

    var controller: Controller

    private var moveAction: ConsoleAction { .moveOffPosition(.controller(controller)) }

    var body: some View {
        HStack(spacing: Spacing.md) {
            ControllerLabel(initials: controller.initials, name: controller.name)

            Spacer(minLength: Spacing.xs)

            VStack(alignment: .trailing, spacing: 0) {
                if let position = controller.position, !position.isEmpty {
                    Text(position).font(.body.weight(.semibold))
                }
                Text(controller.atTime?.relative(to: pagingVM.now()) ?? "")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .shrinksToFit()

            Group {
                if pagingVM.isRunning(moveAction) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Color.accentColor))
                } else {
                    Image(systemName: "arrowshape.right")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: BoardColumns.status)
        }
        .padding(.leading, Spacing.md)
        .frame(minHeight: BoardColumns.rowHeight)
        .contentShape(Rectangle()) // the whole row is the move-off target
        .onTapGesture {
            Task { await pagingVM.perform(moveAction) }
        }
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
