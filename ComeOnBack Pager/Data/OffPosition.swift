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
    /// The team was split, which took only the trainee off. Going back also makes them a team again.
    let wasSplit: Bool
    /// Who else was on that position then. Anybody else there has filled it since.
    let alongside: Set<String>
    /// Each one's `rev` once they were off. Nil if the server didn't say.
    let revs: [String: String]?
    /// As the first board after it showed them. Nil until that board is here.
    private(set) var left: PageTarget? = nil

    /// Nil unless all of them were on position, and on the same one: a team goes back as one.
    init?(_ target: PageTarget, on board: Facility, revs: [String: String]? = nil) {
        let members = target.members
        guard members.allSatisfy({ $0.status == .ON_POSITION && $0.position == members[0].position }) else { return nil }
        was = target
        wasSplit = false
        self.revs = revs
        alongside = members[0].position.map { Set(board.onPosition($0).map(\.initials)) } ?? []
    }

    /// The trainee, by a split. Nil unless both were on the same position, because a team is put
    /// where the instructor is, and unless the server said how it left them: without that, nobody
    /// could tell a page that the instructor got since, and the trainee would get it as well.
    init?(splitting unit: TeamUnit, on board: Facility, revs: [String: String]?) {
        guard let revs, unit.ojti.status == .ON_POSITION, unit.splitEffect == .offPosition(unit.ojti.position),
              revs[unit.ojti.initials] != nil, revs[unit.trainee.initials] != nil else { return nil }
        was = .team(unit)
        wasSplit = true
        self.revs = revs
        alongside = unit.ojti.position.map { Set(board.onPosition($0).map(\.initials)) } ?? []
    }

    var position: String? { was.members[0].position }

    /// Whoever was taken off.
    var people: [Controller] {
        guard wasSplit, case .team(let unit) = was else { return was.members }
        return [unit.trainee]
    }
    var names: String { people.map(\.initials).joined(separator: " and ") }

    mutating func settle(on board: Facility) {
        guard left == nil, !wasSplit, let current = board.current(was),
              current.members.allSatisfy({ $0.status == .AVAILABLE && $0.beBack == nil }) else { return }
        left = current
    }

    /// "TA is off MO1", "WM and HD are off MO1".
    var title: String {
        "\(names) \(people.count == 1 ? "is" : "are") off \(position ?? "position")"
    }

    /// Whose time on position isn't the one from before, now that this board shows all of them
    /// back. An older server doesn't know `since` and starts it again.
    func timeStartedAgain(on board: Facility) -> [String] {
        people.filter { member in
            guard let before = member.atTime, let after = board.current(member)?.atTime else { return false }
            return abs(after.timeIntervalSince(before)) >= 1
        }.map(\.initials)
    }
}

/// "TA is off MO1", for the few seconds in which one tap undoes it.
struct UndoOffer: Identifiable, Equatable {
    let id = UUID()
    var off: OffPosition

    var action: ConsoleAction { .putBack(off) }
}

/// "TA is back on MO1", but not with the time from before.
struct RestartedTime: Identifiable, Equatable {
    let id = UUID()
    let off: OffPosition
    let whose: [String]

    var title: String {
        "\(off.names) \(off.people.count == 1 ? "is" : "are") back on \(off.position ?? "position")"
    }

    /// "The time on MO1 started again", with a name if it is only one of two.
    var detail: String {
        "The time on \(off.position ?? "position") started again"
            + (whose.count < off.people.count ? " for \(whose.joined(separator: " and "))." : ".")
    }
}

extension Facility {
    /// Whoever is on this position now.
    func onPosition(_ position: String) -> [Controller] {
        allControllers.filter { $0.status == .ON_POSITION && $0.position?.uppercased() == position.uppercased() }
    }
}
