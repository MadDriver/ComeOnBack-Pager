//
//  ActionStanding.swift
//  ComeOnBack Pager
//
//  Whether a write still makes sense against the current board. The API applies whatever
//  it is sent: a second page overwrites the first and alerts again, and a late cancel,
//  acknowledge, move or sign-out hits whatever is there now. So an attempt whose outcome
//  is unknown is checked here before anything is sent again.
//

import Foundation

enum ActionStanding {
    /// The board already shows the result that was asked for.
    case done
    /// Everything it concerns is as it was when it was asked for.
    case unchanged
    /// Something it concerns is different now, so it may no longer be what was meant.
    case changed
}

extension ConsoleAction {
    func standing(on board: Facility) -> ActionStanding {
        if isDone(on: board) { return .done }
        return isUnchanged(on: board) ? .unchanged : .changed
    }

    private func isDone(on board: Facility) -> Bool {
        switch self {
        case .page(let target, let beBack):
            // Repeating the page they already had only shows by when it was sent, and an older
            // server doesn't say that.
            return target.members.allSatisfy { board.current($0)?.isPaged(beBack) == true }
                && !target.members.allSatisfy { $0.isPaged(beBack) && $0.page?.sentAt == board.current($0)?.page?.sentAt }
        case .cancelPage(let target):
            return target.members.allSatisfy {
                board.current($0).map { $0.status != .PAGED_BACK && $0.beBack == nil } ?? false
            }
        case .acknowledge(let controller):
            guard let asked = controller.beBack, let current = board.current(controller) else { return false }
            return current.isPaged(asked) && current.beBack?.acknowledged == true
        case .moveOnPosition(let target, let position):
            return target.members.allSatisfy {
                guard let current = board.current($0), current.status == .ON_POSITION else { return false }
                return position == nil || current.position?.uppercased() == position?.uppercased()
            }
        case .moveOffPosition(let target):
            return target.members.allSatisfy {
                board.current($0).map { $0.status != .ON_POSITION && $0.status != .unknown } ?? false
            }
        case .putBack(let off):
            if off.wasSplit, case .team(let unit) = off.was, !board.hasTeam(unit.ojti, unit.trainee) { return false }
            return off.was.members.allSatisfy {
                board.current($0).map { $0.status == .ON_POSITION && $0.position == off.position } ?? false
            }
        case .signIn(let controllers, _):
            return controllers.allSatisfy { board.current($0)?.status.isSignedIn == true }
        case .signOut(let controllers, _):
            return controllers.allSatisfy { board.current($0)?.status == .NOT_SIGNED_IN }
        case .pairTeam(let ojti, let trainee):
            return board.hasTeam(ojti, trainee)
        case .splitTeam(let unit):
            guard !board.trainingTeams.contains(where: { $0.id == unit.id }) else { return false }
            guard let effect = unit.splitEffect else { return true }
            // The instructor's sign-out ends a team too, but leaves the trainee where they are.
            guard let trainee = board.current(unit.trainee) else { return false }
            switch effect {
            case .offPosition: return trainee.status != .ON_POSITION && trainee.status != .unknown
            case .pageCancelled: return trainee.status != .PAGED_BACK && trainee.beBack == nil
            }
        case .createPlan(let position, let time, _, let existing, _, _):
            guard let plan = board.plan(forPosition: position), plan.id != existing?.id else { return false }
            return displayTime(plan.time) == displayTime(time)
        case .assignPlan(let plan, .controller(let controller)), .adoptPlan(let plan, let controller, _):
            return board.current(plan)?.controllerInitials == controller.initials
        case .assignPlan(let plan, .team(let unit)):
            return board.current(plan)?.teamId == unit.id
        case .cancelPlan(let plan):
            return board.current(plan) == nil
        case .sendMessage:
            return false // the board does not show messages
        }
    }

    private func isUnchanged(on board: Facility) -> Bool {
        switch self {
        case .page(let target, _), .cancelPage(let target), .moveOnPosition(let target, _),
             .moveOffPosition(let target):
            return board.isUnchanged(target)
        case .putBack(let off):
            return off.changes(on: board).isEmpty
        case .acknowledge(let controller):
            return board.isUnchanged(.controller(controller))
        case .signIn(let controllers, _):
            // The server skips anyone already signed in, so a batch that got halfway can resume.
            return controllers.allSatisfy {
                board.current($0)?.status.isSignedIn == true || board.isUnchanged(.controller($0))
            }
        case .signOut(let controllers, _):
            return controllers.allSatisfy {
                board.current($0)?.status == .NOT_SIGNED_IN || board.isUnchanged(.controller($0))
            }
        case .pairTeam(let ojti, let trainee):
            let pair = [ojti.initials, trainee.initials]
            return board.isUnchanged(.controller(ojti)) && board.isUnchanged(.controller(trainee))
                && !board.trainingTeams.contains { pair.contains($0.ojti) || pair.contains($0.trainee) }
        case .splitTeam(let unit):
            return board.isUnchanged(.team(unit))
        case .createPlan(let position, _, _, let existing, _, _):
            let plan = board.plan(forPosition: position)
            return plan?.isSame(as: existing) ?? (existing == nil)
        case .assignPlan(let plan, let target):
            return plan.isSame(as: board.current(plan)) && board.isUnchanged(target)
        case .adoptPlan(let plan, let controller, let page):
            return plan.isSame(as: board.current(plan)) && board.current(controller)?.isPaged(page) == true
        case .cancelPlan(let plan):
            return plan.isSame(as: board.current(plan))
        case .sendMessage(_, let controllers, _):
            return controllers.allSatisfy { board.current($0)?.status.isSignedIn == true }
        }
    }
}

extension ConsoleAction {
    /// What happened to the people and the plan it concerns since it was asked for: "AB has
    /// since been paged for 10:20 LC2". `seen` also tells what looks the same but was changed.
    /// Nil when it is something else that changed.
    func change(on board: Facility, seen: Seen? = nil) -> String? {
        var people: [Controller] = [], plan: PlannedPosition?
        var changes = changesOfTeams(on: board)
        switch self {
        case .putBack(let off):
            changes += off.changes(on: board)
        case .page(let target, _), .cancelPage(let target), .moveOnPosition(let target, _),
             .moveOffPosition(let target):
            people = target.members
        case .assignPlan(let filled, let target):
            (people, plan) = (target.members, filled)
        case .adoptPlan(let filled, let controller, let page):
            // Paged for just that since, by this very console.
            people = board.current(controller)?.isPaged(page) == true ? [] : [controller]
            plan = filled
        case .acknowledge(let controller):
            people = [controller]
        case .splitTeam(let unit):
            people = [unit.ojti, unit.trainee]
        case .signOut(let controllers, _):
            people = controllers.filter { board.current($0)?.status != .NOT_SIGNED_IN }
        case .pairTeam(let ojti, let trainee):
            people = [ojti, trainee]
        case .createPlan(let position, _, _, let existing, _, _):
            plan = existing
            if existing == nil, let made = board.plan(forPosition: position) {
                changes.append("There is now a plan for \(made.position) at \(displayTime(made.time))")
            }
        case .cancelPlan(let cancelled):
            plan = cancelled
        case .signIn, .sendMessage:
            break
        }
        changes += people.compactMap { person in
            person.change(on: board) ?? seen?.people[person.initials].flatMap { board.hiddenChange(of: person.initials, since: $0) }
        }
        if let plan, let change = plan.change(on: board) { changes.append(change) }
        // Whoever fills the plan, or is in a team with them.
        if changes.isEmpty, let seen {
            changes = seen.people.sorted { $0.key < $1.key }.compactMap { board.hiddenChange(of: $0.key, since: $0.value) }
        }
        return changes.isEmpty ? nil : changes.joined(separator: ", ")
    }

    private func changesOfTeams(on board: Facility) -> [String] {
        switch self {
        case .page(.team(let unit), _), .cancelPage(.team(let unit)), .moveOnPosition(.team(let unit), _),
             .moveOffPosition(.team(let unit)), .assignPlan(_, .team(let unit)):
            guard !board.trainingTeams.contains(where: { $0.id == unit.id }) else { return [] }
            return ["\(unit.ojti.initials) and \(unit.trainee.initials) are no longer a team"]
        case .pairTeam(let ojti, let trainee):
            let pair = [ojti.initials, trainee.initials]
            return board.trainingTeams.filter { pair.contains($0.ojti) || pair.contains($0.trainee) }
                .map { "\($0.ojti) and \($0.trainee) are now a team" }
        default:
            return []
        }
    }
}

extension Facility {
    /// What only the server's mark tells.
    fileprivate func hiddenChange(of initials: String, since rev: String) -> String? {
        guard let person = allControllers.first(where: { $0.initials == initials }) else {
            return "\(initials) is no longer on the board"
        }
        guard person.rev != rev, person.rev != nil else { return nil }
        return "\(initials) has changed since"
    }
}

extension PlannedPosition {
    fileprivate func change(on board: Facility) -> String? {
        guard let current = board.current(self) else {
            return board.plan(forPosition: position) == nil ? "The \(position) plan is gone" : "\(position) has another plan now"
        }
        guard current != self else { return nil }
        let has = board.people(filling: current).map(\.initials)
        let isGiven = current.controllerInitials != controllerInitials || current.teamId != teamId
        if isGiven, !has.isEmpty {
            return "The \(position) plan has since been given to \(has.joined(separator: " and "))"
        }
        if displayTime(current.time) != displayTime(time) { return "The \(position) plan is now for \(displayTime(current.time))" }
        return "The \(position) plan has changed since"
    }
}

extension OffPosition {
    /// Why they can't go back without undoing what somebody has done since: "TA has since been
    /// paged for 10:20 LC2", "WM is on MO1 now". Empty while nothing is in the way.
    fileprivate func changes(on board: Facility) -> [String] {
        var changes = changesOfPeople(on: board)
        if case .team(let unit) = was, !wasSplit {
            if !board.trainingTeams.contains(unit.team) { changes.append("\(was.names) are not a team any more") }
        } else {
            for initials in was.members.map(\.initials) {
                guard let team = board.trainingTeams.first(where: { $0.ojti == initials || $0.trainee == initials }) else { continue }
                changes.append("\(initials) is in a team with \(team.ojti == initials ? team.trainee : team.ojti) now")
            }
        }
        if let position {
            let own = Set(was.members.map(\.initials))
            let others = board.onPosition(position).map(\.initials).filter { !alongside.contains($0) && !own.contains($0) }
            if !others.isEmpty {
                changes.append("\(others.joined(separator: " and ")) \(others.count == 1 ? "is" : "are") on \(position) now")
            }
        }
        return changes
    }

    private func changesOfPeople(on board: Facility) -> [String] {
        if let revs {
            // A turn elsewhere and off again leaves no other trace.
            return was.members.filter { board.current($0)?.rev != revs[$0.initials] }.map {
                // The instructor of a team that was split is still on position.
                (people.contains($0) ? $0.offPosition(on: board) : $0).change(on: board) ?? "\($0.initials) has changed since"
            }
        }
        if let left { return left.members.compactMap { $0.change(on: board) } }
        return ["This iPad can't tell whether \(was.names) \(was.members.count == 1 ? "has" : "have") changed since"]
    }
}

extension Controller {
    /// Somebody who was on position, as they are once off it, whenever that was.
    fileprivate func offPosition(on board: Facility) -> Controller {
        var controller = self
        controller.status = .AVAILABLE
        controller.position = nil
        controller.beBack = nil
        controller.atTime = board.current(self)?.atTime
        return controller
    }

    /// Paged for this time and position, acknowledged or not.
    func isPaged(_ page: BeBack) -> Bool {
        guard status == .PAGED_BACK, let beBack else { return false }
        return beBack.atTime == page.atTime && beBack.sentinel == page.sentinel
            && beBack.forPosition?.uppercased() == page.forPosition?.uppercased()
    }

    /// Same sign-in, same status since the same moment, same page. An acknowledgement does not
    /// count: nobody else's work is undone by acting after it.
    fileprivate func isInSameState(as other: Controller) -> Bool {
        status == other.status && atTime == other.atTime && signInTime == other.signInTime
            && Self.unacknowledged(beBack) == Self.unacknowledged(other.beBack) && position == other.position
    }

    /// Without `dueAt` as well: it says nothing that the time doesn't, and a server that
    /// begins to send it has not changed the page.
    private static func unacknowledged(_ page: BeBack?) -> BeBack? {
        var page = page
        page?.acknowledged = false
        page?.dueAt = nil
        return page
    }

    fileprivate func change(on board: Facility) -> String? {
        guard let current = board.current(self) else { return "\(initials) is no longer on the board" }
        guard !current.isInSameState(as: self) else { return nil }
        switch current.status {
        case .NOT_SIGNED_IN:
            return "\(initials) has since signed out"
        case .ON_POSITION where status != .ON_POSITION:
            return "\(initials) has since moved on position" + (current.position.map { " \($0)" } ?? "")
        case .AVAILABLE where status == .PAGED_BACK:
            return "\(initials) is no longer paged"
        case .PAGED_BACK:
            guard let page = current.beBack, !isPaged(page) else { break }
            return "\(initials) has since been paged for \(page.stringValue)"
                + (page.forPosition.map { " \($0)" } ?? "")
        case .AVAILABLE where status == .NOT_SIGNED_IN:
            return "\(initials) has since signed in"
        default:
            break
        }
        return "\(initials) has changed since"
    }
}

extension Facility {
    func plan(forPosition position: String) -> PlannedPosition? {
        plannedPositions.first { $0.position.uppercased() == position.uppercased() }
    }

    /// The same person or team as this board has them.
    func current(_ target: PageTarget) -> PageTarget? {
        switch target {
        case .controller(let controller):
            return current(controller).map { .controller($0) }
        case .team(let unit):
            guard let team = trainingTeams.first(where: { $0.id == unit.id }),
                  let ojti = current(unit.ojti), let trainee = current(unit.trainee) else { return nil }
            return .team(TeamUnit(team: team, ojti: ojti, trainee: trainee))
        }
    }

    fileprivate func hasTeam(_ ojti: Controller, _ trainee: Controller) -> Bool {
        trainingTeams.contains { $0.ojti == ojti.initials && $0.trainee == trainee.initials }
    }

    func current(_ controller: Controller) -> Controller? {
        allControllers.first { $0.initials == controller.initials }
    }

    func current(_ plan: PlannedPosition) -> PlannedPosition? {
        plannedPositions.first { $0.id == plan.id }
    }

    fileprivate func isUnchanged(_ target: PageTarget) -> Bool {
        if case .team(let unit) = target, !trainingTeams.contains(unit.team) { return false }
        return target.members.allSatisfy { current($0)?.isInSameState(as: $0) == true }
    }
}
