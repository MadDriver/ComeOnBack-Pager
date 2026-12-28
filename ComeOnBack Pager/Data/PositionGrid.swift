//
//  PositionGrid.swift
//  ComeOnBack Pager
//
//  Where an area's positions sit in the grid they are picked from. The server sends it as the
//  area's `layout`, rows of cells from top to bottom, with `null` for a hole:
//
//   - a row has 1 to 5 cells, and the grid is as wide as its widest row;
//   - every name in the area's `positions` is there once, in the same order, and nothing else;
//   - no row ends in a hole, so none is all holes.
//
//  An area without a layout, or with one that breaks a rule, gets its positions in rows of
//  four. A blank entry in that list was a spacer, so it is a hole.
//
//  Every screen shows these rows, columns and holes: people find a position by where it is.
//

import Foundation

struct PositionGrid: Equatable {
    static let maxColumns = 5
    static let defaultColumns = 4

    /// A hole is nil. Short rows are short.
    let rows: [[String?]]

    init(positions: [String?], layout: [[String?]]? = nil) {
        if let layout, Self.isValid(layout, for: positions) {
            rows = layout
        } else {
            rows = Self.inRowsOfFour(positions)
        }
    }

    /// 0 for an area without positions.
    var columns: Int { rows.map(\.count).max() ?? 0 }

    /// Every row as wide as the grid: the cells to draw.
    var filledRows: [[String?]] {
        rows.map { $0 + Array(repeating: nil, count: columns - $0.count) }
    }

    static func isValid(_ layout: [[String?]], for positions: [String?]) -> Bool {
        for row in layout {
            guard (1...maxColumns).contains(row.count), row[row.count - 1] != nil else { return false }
        }
        let names = layout.joined().compactMap { $0 }
        return names.allSatisfy { !isBlank($0) }
            && Set(names).count == names.count
            && names == positions.compactMap { $0 }.filter { !isBlank($0) }
    }

    private static func inRowsOfFour(_ positions: [String?]) -> [[String?]] {
        stride(from: 0, to: positions.count, by: defaultColumns).compactMap { start in
            let row = positions[start..<min(start + defaultColumns, positions.count)].map { isBlank($0) ? nil : $0 }
            return row.lastIndex { $0 != nil }.map { Array(row[...$0]) }
        }
    }

    private static func isBlank(_ cell: String?) -> Bool {
        cell?.allSatisfy(\.isWhitespace) ?? true
    }
}
