//
//  ConsoleAction.swift
//  ComeOnBack Pager
//
//  A board write as a value: what was asked for, how to name it on screen, and which
//  failure it supersedes. It carries the people, team or plan as the board showed them
//  when it was asked for, so a later attempt can tell whether it still makes sense
//  (`standing(on:)`, in ActionStanding.swift).
//

import Foundation

enum ConsoleAction: Hashable {
    case page(PageTarget, BeBack)
    case cancelPage(PageTarget)
    case acknowledge(Controller)
    case moveOnPosition(PageTarget, position: String?)
    case moveOffPosition(PageTarget)
    /// Undo a move off position.
    case putBack(OffPosition)
    /// `attempt` identifies one presentation of a screen, so resubmitting an edited form
    /// supersedes that screen's failure and no other.
    case signIn([Controller], attempt: UUID)
    case signOut([Controller], attempt: UUID)
    case pairTeam(ojti: Controller, trainee: Controller)
    case splitTeam(TeamUnit)
    /// `existing` is the plan the board showed for the position, if any.
    /// `at` is the moment `time` was picked for.
    case createPlan(position: String, time: String, at: Date? = nil, existing: PlannedPosition?, overwrite: Bool, attempt: UUID)
    /// Fill a planned position, which also pages the assignee.
    case assignPlan(PlannedPosition, to: PageTarget)
    /// Link a page that was already sent to the plan it matches (§9.2).
    case adoptPlan(PlannedPosition, by: Controller, page: BeBack)
    case cancelPlan(PlannedPosition)
    case sendMessage(CannedMessage, to: [Controller], attempt: UUID)

    /// Actions sharing an id are attempts at the same thing: only one runs at a time, and
    /// a newer one replaces the older one's failure (page AB at 10:10, then at 10:15).
    var id: String {
        switch self {
        case .page(let target, _), .cancelPage(let target):
            return "page-\(target.key)"
        case .acknowledge(let controller):
            return "ack-\(controller.initials)"
        case .moveOnPosition(let target, _), .moveOffPosition(let target):
            return "move-\(target.key)"
        case .putBack(let off):
            return "move-\(off.was.key)"
        case .signIn(_, let attempt), .signOut(_, let attempt), .sendMessage(_, _, let attempt),
             .createPlan(_, _, _, _, _, let attempt):
            return "form-\(attempt)"
        case .pairTeam(let ojti, let trainee):
            return "pair-\(ojti.initials)-\(trainee.initials)"
        case .splitTeam(let unit):
            return "split-\(unit.id)"
        case .assignPlan(let plan, _), .adoptPlan(let plan, _, _), .cancelPlan(let plan):
            return "plan-\(plan.id)"
        }
    }

    /// "Not sent: page AB at 10:10 for LC2", or "May not have gone out: …" when the server may
    /// have taken it. Names who it was for, so it still makes sense on the board after its
    /// screen has closed.
    func failureTitle(outcomeUnknown: Bool) -> String {
        if case .adoptPlan(let plan, let controller, _) = self {
            return "\(controller.initials) was paged, but not linked to the \(plan.position) plan"
        }
        switch (sendsSomething, outcomeUnknown) {
        case (true, false): return "Not sent: \(phrase)"
        case (true, true): return "May not have gone out: \(phrase)"
        case (false, false): return "Not done: \(phrase)"
        case (false, true): return "May not be done: \(phrase)"
        }
    }

    /// "Page AB at 10:10 for LC2"
    var summary: String { phrase.prefix(1).uppercased() + phrase.dropFirst() }

    /// Something goes out to a phone, rather than only changing the board.
    var sendsSomething: Bool {
        switch self {
        case .page, .assignPlan, .sendMessage: return true
        default: return false
        }
    }

    /// Who or what to look at when the outcome is in doubt.
    var subject: String {
        switch self {
        case .page(let target, _), .cancelPage(let target), .moveOnPosition(let target, _),
             .moveOffPosition(let target), .assignPlan(_, let target):
            return target.label
        case .putBack(let off):
            return off.was.names
        case .acknowledge(let controller), .adoptPlan(_, let controller, _):
            return controller.initials
        case .signIn(let controllers, _), .signOut(let controllers, _), .sendMessage(_, let controllers, _):
            return Self.list(controllers)
        case .pairTeam(let ojti, let trainee):
            return "\(ojti.initials) + \(trainee.initials)"
        case .splitTeam(let unit):
            return unit.label
        case .createPlan(let position, _, _, _, _, _):
            return "the \(position) plan"
        case .cancelPlan(let plan):
            return "the \(plan.position) plan"
        }
    }

    /// The clock time that makes this pointless once it has passed; nil for ASAP / SOON and
    /// for actions without a time.
    var clockTime: BasicTime? {
        switch self {
        case .page(_, let beBack): return beBack.atTime
        case .assignPlan(let plan, _): return try? BasicTime(plan.time)
        case .createPlan(_, let time, _, _, _, _): return try? BasicTime(time)
        default: return nil
        }
    }

    /// When `clockTime` passes.
    func deadline(on clock: FacilityClock, now: Date) -> Date? {
        switch self {
        case .page(_, let beBack): return clock.moment(of: beBack.stringValue, dueAt: beBack.dueAt, near: now)
        case .createPlan(_, let time, let at, _, _, _): return clock.moment(of: time, dueAt: at, near: now)
        default: return clockTime.map { clock.moment(of: $0, near: now) }
        }
    }

    /// "page AB at 10:10 for LC2", to follow "Not sent: ".
    private var phrase: String {
        switch self {
        case .page(let target, let beBack):
            return "page \(target.label) \(Self.timePhrase(beBack.stringValue))"
                + (beBack.forPosition.map { " for \($0)" } ?? "")
        case .cancelPage(let target):
            return "cancel the page to \(target.label)"
        case .acknowledge(let controller):
            return "acknowledge for \(controller.initials)"
        case .moveOnPosition(let target, let position):
            return "move \(target.label) on position" + (position.map { " \($0)" } ?? "")
        case .moveOffPosition(let target):
            return "move \(target.label) off position"
        case .putBack(let off):
            return "put \(off.was.names) back on \(off.position ?? "position")"
        case .signIn(let controllers, _):
            return "sign in \(Self.list(controllers))"
        case .signOut(let controllers, _):
            return "sign out \(Self.list(controllers))"
        case .pairTeam(let ojti, let trainee):
            return "pair \(ojti.initials) + \(trainee.initials)"
        case .splitTeam(let unit):
            return "split \(unit.label)"
        case .createPlan(let position, let time, _, _, _, _):
            return "plan \(position) \(Self.timePhrase(time))"
        case .assignPlan(let plan, let target):
            return "page \(target.label) \(Self.timePhrase(plan.time)) for \(plan.position)"
        case .adoptPlan(let plan, let controller, _):
            return "link \(controller.initials) to the \(plan.position) plan"
        case .cancelPlan(let plan):
            return "cancel the plan for \(plan.position) \(Self.timePhrase(plan.time))"
        case .sendMessage(let message, let controllers, _):
            return "message \u{201C}\(message.text)\u{201D} to \(Self.list(controllers))"
        }
    }

    /// "at 09:40", but plain "ASAP" / "SOON".
    private static func timePhrase(_ time: String) -> String {
        (try? BasicTime(time)) == nil ? time : "at \(displayTime(time))"
    }

    private static func list(_ controllers: [Controller]) -> String {
        controllers.map(\.initials).joined(separator: ", ")
    }
}

extension PageTarget {
    var label: String {
        switch self {
        case .controller(let controller): return controller.initials
        case .team(let unit): return unit.label
        }
    }

    var members: [Controller] {
        switch self {
        case .controller(let controller): return [controller]
        case .team(let unit): return [unit.ojti, unit.trainee]
        }
    }

    /// "TA", or "WM and HD".
    var names: String { members.map(\.initials).joined(separator: " and ") }

    fileprivate var key: String {
        switch self {
        case .controller(let controller): return controller.initials
        case .team(let unit): return "team-\(unit.id)"
        }
    }
}
