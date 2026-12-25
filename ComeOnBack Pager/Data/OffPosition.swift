//
//  OffPosition.swift
//  ComeOnBack Pager
//
//  Whoever was just taken off position, with what it takes to put them back: where they
//  were, and how the board showed them once they were off. Whether that is still possible is
//  decided in ActionStanding.swift, like every other write.
//

import Foundation

struct OffPosition: Hashable {
    /// As they were on position.
    let was: PageTarget
    /// Who else was on that position then. Anybody else there has filled it since.
    let alongside: Set<String>
    /// As the first board after it showed them. Nil until that board is here.
    private(set) var left: PageTarget? = nil

    /// Nil unless all of them were on position, and on the same one: a team goes back as one.
    init?(_ target: PageTarget, on board: Facility) {
        let members = target.members
        guard members.allSatisfy({ $0.status == .ON_POSITION && $0.position == members[0].position }) else { return nil }
        was = target
        alongside = members[0].position.map { Set(board.onPosition($0).map(\.initials)) } ?? []
    }

    var position: String? { was.members[0].position }

    mutating func settle(on board: Facility) {
        guard left == nil, let current = board.current(was),
              current.members.allSatisfy({ $0.status == .AVAILABLE && $0.beBack == nil }) else { return }
        left = current
    }

    /// "TA is off MO1", "WM and HD are off MO1".
    var title: String {
        "\(was.names) \(was.members.count == 1 ? "is" : "are") off \(position ?? "position")"
    }

    /// The server counts the time on position from when they are put back.
    var consequence: String { "If you undo, the time on \(position ?? "position") starts again." }
}

/// "TA is off MO1", for the few seconds in which one tap undoes it.
struct UndoOffer: Identifiable, Equatable {
    let id = UUID()
    var off: OffPosition

    var action: ConsoleAction { .putBack(off) }
}

extension Facility {
    /// Whoever is on this position now.
    func onPosition(_ position: String) -> [Controller] {
        allControllers.filter { $0.status == .ON_POSITION && $0.position?.uppercased() == position.uppercased() }
    }
}
