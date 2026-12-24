//
//  ConsoleAction.swift
//  ComeOnBack Pager
//
//  A board write as a value: what was asked for, how to name it on screen, and which
//  failure it supersedes. Being a value (not a closure in a view) is what lets a failed
//  write outlive the row or screen that started it and be retried from the board.
//

import Foundation

enum ConsoleAction: Hashable {
    case page(PageTarget, BeBack)
    case cancelPage(PageTarget)
    case acknowledge(Controller)
    case moveOnPosition(PageTarget, position: String?)
    case moveOffPosition(PageTarget)
    /// `attempt` identifies one presentation of the sign in/out screen, so resubmitting
    /// an edited selection supersedes that screen's failure and no other.
    case signIn([Controller], attempt: UUID)
    case signOut([Controller], attempt: UUID)
    case pairTeam(ojti: Controller, trainee: Controller)
    case splitTeam(TeamUnit)
    /// Fill a planned position, which also pages the assignee.
    case assignPlan(PlannedPosition, to: PageTarget)
    /// Link a page that was already sent to the plan it matches (§9.2).
    case adoptPlan(PlannedPosition, by: Controller)
    case cancelPlan(PlannedPosition)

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
        case .signIn(_, let attempt), .signOut(_, let attempt):
            return "sign-\(attempt)"
        case .pairTeam:
            return "pair"
        case .splitTeam(let unit):
            return "split-\(unit.id)"
        case .assignPlan(let plan, _), .adoptPlan(let plan, _), .cancelPlan(let plan):
            return "plan-\(plan.id)"
        }
    }

    /// Names the action and who it was for, so a failure still makes sense on the board
    /// after its screen has closed.
    var failureTitle: String {
        switch self {
        case .page(let target, let beBack):
            return "Page failed: \(target.label) \(Self.timePhrase(beBack.stringValue))"
                + (beBack.forPosition.map { " for \($0)" } ?? "")
        case .cancelPage(let target):
            return "Cancel page failed: \(target.label)"
        case .acknowledge(let controller):
            return "Acknowledge failed: \(controller.initials)"
        case .moveOnPosition(let target, let position):
            return "Move on position failed: \(target.label)" + (position.map { " to \($0)" } ?? "")
        case .moveOffPosition(let target):
            return "Move off position failed: \(target.label)"
        case .signIn(let controllers, _):
            return "Sign in failed: \(Self.list(controllers))"
        case .signOut(let controllers, _):
            return "Sign out failed: \(Self.list(controllers))"
        case .pairTeam(let ojti, let trainee):
            return "Pair team failed: \(ojti.initials) + \(trainee.initials)"
        case .splitTeam(let unit):
            return "Split team failed: \(unit.label)"
        case .assignPlan(let plan, let target):
            return "Page failed: \(target.label) \(Self.timePhrase(plan.time)) for \(plan.position)"
        case .adoptPlan(let plan, let controller):
            return "\(controller.initials) was paged, but not linked to the \(plan.position) plan"
        case .cancelPlan(let plan):
            return "Cancel plan failed: \(plan.position) \(Self.timePhrase(plan.time))"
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

/// A write that did not go through. Stays on screen until it is retried successfully,
/// superseded or dismissed.
struct ActionFailure: Identifiable, Equatable {
    let action: ConsoleAction
    let detail: String
    let date: Date

    var id: String { action.id }
    var title: String { action.failureTitle }
}

extension PageTarget {
    var label: String {
        switch self {
        case .controller(let controller): return controller.initials
        case .team(let unit): return unit.label
        }
    }

    fileprivate var key: String {
        switch self {
        case .controller(let controller): return controller.initials
        case .team(let unit): return "team-\(unit.id)"
        }
    }
}
