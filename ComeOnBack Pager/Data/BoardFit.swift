//
//  BoardFit.swift
//  ComeOnBack Pager
//
//  Whether the board can be shown one step larger. Everyone on it has to stay in view
//  without scrolling, so the larger size is for a wide screen on which every row of both
//  lists still fits. It depends on the room and the number of rows alone: the same board
//  in the same room always has the same size.
//

import CoreGraphics

enum BoardFit {
    /// A row's least height at the usual size, and the gap above and below it.
    static let rowHeight: CGFloat = 56
    static let rowGap: CGFloat = 3
    /// Wider than any 11 inch iPad in landscape.
    static let wideFrom: CGFloat = 1300
    static let largerScale: CGFloat = 1.25
    /// What stands above the first row of each list at the larger size: the list's title,
    /// and for AVAILABLE the column titles as well.
    static let aboveOnPosition: CGFloat = 52
    static let aboveAvailable: CGFloat = 84

    /// `height` is that of the two lists, below the top bar and the banners.
    static func showsLarger(width: CGFloat, height: CGFloat, onPosition: Int, available: Int) -> Bool {
        guard width >= wideFrom else { return false }
        let row = rowHeight * largerScale + rowGap * 2
        return aboveOnPosition + CGFloat(onPosition) * row <= height
            && aboveAvailable + CGFloat(available) * row <= height
    }
}
