//
//  BoardItems.swift
//  ComeOnBack Pager
//
//  The R2 board-item model: a training team collapsed into one unit, and the row
//  kinds the two board sides render. Ports the web console's `board.ts` semantics
//  (`TeamUnit`, `buildQueue`/`buildAvailable`, `timeRank`) to the pager's kiosk board.
//
//  Equality/id design follows the frozen-rows rule (see `Controller`): every type
//  here has **full-value** equality (synthesized) so SwiftUI re-renders when the
//  underlying state changes, while `id` is a **stable** key (team id / initials /
//  entry id) used only for `Identifiable` — never derived from mutable state.
//

import Foundation

/// A training team resolved to its two live controllers. Full-value equality (the
/// members carry their own be-back/status) means a member change re-renders the unit;
/// `id` is the stable server team id.
struct TeamUnit: Identifiable, Hashable {
    let team: TrainingTeam
    let ojti: Controller
    let trainee: Controller

    var id: Int { team.id }
    /// The be-back the team was paged with (both members share it; read the OJTI's).
    var beBack: BeBack? { ojti.beBack }
    /// The team's board status (both members move in lockstep; read the OJTI's).
    var status: ControllerStatus { ojti.status }

    /// "WM instructs HD", as the board and the forms name a team.
    var phrase: String { "\(ojti.initials) instructs \(trainee.initials)" }

    /// Whoever of the two has no app: a page reaches them only when the console calls.
    var withoutApp: [Controller] { [ojti, trainee].filter { !$0.registered } }

    /// Paged, without the app, and not marked as reached yet.
    var stillToCall: [Controller] {
        withoutApp.filter { $0.beBack != nil && $0.beBack?.acknowledgement != .all }
    }

    /// Each of the two acknowledges for themselves, so the team has acknowledged what both have.
    var acknowledgement: Acknowledgement {
        min(ojti.beBack?.acknowledgement ?? .nothing, trainee.beBack?.acknowledgement ?? .nothing)
    }

    /// Who has acknowledged all of the page: "WM", when the other has not. Nil when both
    /// have or neither has.
    var onlyAcknowledgedBy: String? {
        let done = [ojti, trainee].filter { $0.beBack?.acknowledgement == .all }
        return done.count == 1 ? done[0].initials : nil
    }

    /// What a split does to the trainee; the instructor stays as they are.
    enum SplitEffect: Hashable {
        /// Off this position, and on break from then on.
        case offPosition(String?)
        case pageCancelled
    }

    /// Nil if only the team ends.
    var splitEffect: SplitEffect? {
        // A server that sends no `rev` is older than this: it leaves the trainee where they are.
        guard trainee.rev != nil else { return nil }
        switch trainee.status {
        case .ON_POSITION: return .offPosition(trainee.position)
        case .PAGED_BACK: return .pageCancelled
        default: return nil
        }
    }
}

/// Who a page, a move or a plan is for.
enum PageTarget: Hashable {
    case controller(Controller)
    case team(TeamUnit)
}

extension PageTarget {
    /// "AB", or "WM instructs HD".
    var phrase: String {
        switch self {
        case .controller(let controller): return controller.initials
        case .team(let unit): return unit.phrase
        }
    }

    /// The initials of whoever has no app.
    var withoutApp: [String] {
        switch self {
        case .controller(let controller): return controller.registered ? [] : [controller.initials]
        case .team(let unit): return unit.withoutApp.map(\.initials)
        }
    }
}

/// A row on the AVAILABLE (right) side: a lone controller, a team, or an unassigned
/// planned-position hole. Singles/teams carry the plan they fill (a "plan:" badge);
/// holes are plans with no assignee yet.
enum AvailableRow: Identifiable, Hashable {
    case single(Controller, plan: PlannedPosition?)
    case team(TeamUnit, plan: PlannedPosition?)
    case hole(PlannedPosition)

    var id: String {
        switch self {
        case .single(let c, _): return "single-\(c.initials)"
        case .team(let u, _): return "team-\(u.team.id)"
        case .hole(let p): return "hole-\(p.id)"
        }
    }

    /// The be-back / plan time this row is queued by (paged callup queue ordering).
    var queueTime: String? {
        switch self {
        case .single(let c, _): return c.beBack?.stringValue
        case .team(let u, _): return u.beBack?.stringValue
        case .hole(let p): return p.time
        }
    }

    /// The moment that time means, if the server says.
    var queueDueAt: Date? {
        switch self {
        case .single(let c, _): return c.beBack?.dueAt
        case .team(let u, _): return u.beBack?.dueAt
        case .hole: return nil
        }
    }

    /// The sign-on `atTime` used to order the available (non-paged) part; nil for holes.
    var atTime: Date? {
        switch self {
        case .single(let c, _): return c.atTime
        case .team(let u, _): return u.ojti.atTime
        case .hole: return nil
        }
    }
}

/// A row on the ON POSITION (left) side: a lone controller or a team plugged in
/// together. The left side is current reality only — no planned entries.
enum OnPositionRow: Identifiable, Hashable {
    case single(Controller)
    case team(TeamUnit)

    var id: String {
        switch self {
        case .single(let c): return "single-\(c.initials)"
        case .team(let u): return "team-\(u.team.id)"
        }
    }
}

/// Callup-queue sort key: ASAP first, then SOON, then `HH:MM` by the moment it means (see
/// `FacilityClock.moment`), unknown sentinels last (mirrors `board.ts:timeRank`). Applied to
/// be-back / plan times so paged controllers, teams, and plan holes interleave in one ordered
/// list.
func timeRank(_ time: String?, dueAt: Date?, now: Date, on clock: FacilityClock) -> (Int, TimeInterval) {
    switch time {
    case "ASAP": return (0, 0)
    case "SOON": return (1, 0)
    default:
        guard let moment = clock.moment(of: time, dueAt: dueAt, near: now) else { return (3, 0) }
        return (2, moment.timeIntervalSince(now))
    }
}

/// Zero-pad a clock time for display ("9:40" → "09:40"); sentinels pass through
/// unchanged (mirrors `board.ts:displayTime` — plan times aren't pre-padded).
func displayTime(_ time: String) -> String {
    (try? BasicTime(time))?.stringValue ?? time
}
