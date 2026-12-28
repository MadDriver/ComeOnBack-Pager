//
//  PositionPicker.swift
//  ComeOnBack Pager
//
//  An area's positions, in its grid. In a narrow space or at a large text size the cells and
//  their words get smaller, and nothing moves to another row.
//

import SwiftUI

struct PositionPicker: View {
    let grid: PositionGrid
    @Binding var selection: String?

    private static let cellHeight: CGFloat = 50

    private struct Cell: Hashable {
        let row: Int, column: Int
        let position: String?
    }

    /// The position is part of a cell's identity: if the grid changes under a finger, the
    /// touch ends instead of picking whatever took that place.
    private var cells: [Cell] {
        grid.filledRows.enumerated().flatMap { row, positions in
            positions.enumerated().map { Cell(row: row, column: $0.offset, position: $0.element) }
        }
    }

    var body: some View {
        if grid.columns > 0 {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: Spacing.sm), count: grid.columns),
                spacing: Spacing.sm
            ) {
                ForEach(cells, id: \.self) { cell in
                    if let position = cell.position {
                        Button {
                            selection = (selection == position) ? nil : position
                        } label: {
                            SelectableChip(label: position, selected: selection == position, minHeight: Self.cellHeight)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear
                            .frame(height: Self.cellHeight)
                            .accessibilityHidden(true)
                    }
                }
            }
            // The largest text of which a line is no higher than a cell, so all are the same height.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
    }
}

extension View {
    /// Without the bounce while everything fits, where iPadOS can do that.
    @ViewBuilder
    func scrollsOnlyWhenNeeded() -> some View {
        if #available(iOS 16.4, *) { scrollBounceBehavior(.basedOnSize) } else { self }
    }
}
