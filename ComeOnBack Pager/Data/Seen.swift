//
//  Seen.swift
//  ComeOnBack Pager
//
//  What was on screen when a write was decided: the server's mark (`rev`) for everybody and
//  every plan it touches. The server does nothing if one of them has changed since, and
//  recognizes a request it has carried out already. An older server sends no marks, and then
//  gets none.
//

import Foundation

struct Seen: Hashable {
    /// By initials.
    var people: [String: String] = [:]
    /// By id.
    var plans: [Int: String] = [:]
    /// The board's, for a new plan.
    var plansRev: String? = nil

    var json: [String: Any] {
        var json: [String: Any] = ["people": people]
        if !plans.isEmpty { json["plans"] = Dictionary(uniqueKeysWithValues: plans.map { ("\($0)", $1) }) }
        json["plansRev"] = plansRev
        return json
    }
}

extension Seen: Decodable {
    enum CodingKeys: String, CodingKey { case people, plans, plansRev }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = try c.decode([String: String].self, forKey: .people)
        let plans = (try? c.decode([String: String].self, forKey: .plans)) ?? [:]
        self.plans = plans.reduce(into: [:]) { $0[Int($1.key) ?? 0] = $1.value }
        plansRev = try? c.decode(String.self, forKey: .plansRev)
    }
}

/// The marks that this iPad's own writes have replaced. What is on screen until the next board
/// still has the old ones, but nobody else has changed anything.
struct OwnChanges {
    private var people: [String: [String: String]] = [:]
    private var plans: [Int: [String: String]] = [:]
    private var plansRevs: [String: String] = [:]
    /// The plans cancelled here. The board on screen may still have them.
    var cancelled: Set<Int> = []

    mutating func add(sent: Seen, answer: Seen) {
        for (who, old) in sent.people { people[who, default: [:]][old] = answer.people[who].flatMap { $0 == old ? nil : $0 } }
        for (id, old) in sent.plans { plans[id, default: [:]][old] = answer.plans[id].flatMap { $0 == old ? nil : $0 } }
        if let old = sent.plansRev, let new = answer.plansRev, new != old { plansRevs[old] = new }
    }

    func applied(to seen: Seen) -> Seen {
        Seen(
            people: seen.people.reduce(into: [:]) { $0[$1.key] = Self.latest($1.value, in: people[$1.key]) },
            plans: seen.plans.reduce(into: [:]) { $0[$1.key] = Self.latest($1.value, in: plans[$1.key]) },
            plansRev: seen.plansRev.map { Self.latest($0, in: plansRevs) }
        )
    }

    private static func latest(_ rev: String, in replaced: [String: String]?) -> String {
        guard let replaced else { return rev }
        var rev = rev
        for _ in 0..<replaced.count {
            guard let next = replaced[rev] else { break }
            rev = next
        }
        return rev
    }
}

/// The part of the board that a refused write is about, as it is now.
struct BoardPart: Equatable {
    let controllers: [Controller]
    let trainingTeams: [TrainingTeam]
    let plannedPositions: [PlannedPosition]
}

extension BoardPart: Decodable {
    enum CodingKeys: String, CodingKey { case controllers, trainingTeams, plannedPositions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        controllers = try c.decode(LossyArray<Controller>.self, forKey: .controllers).elements
        trainingTeams = try c.decode(LossyArray<TrainingTeam>.self, forKey: .trainingTeams).elements
        plannedPositions = try c.decode(LossyArray<PlannedPosition>.self, forKey: .plannedPositions).elements
    }
}

extension ConsoleAction {
    /// Everybody and every plan this touches. The people and the plan it names are as it carries
    /// them; whoever and whatever goes with them is as on `opened`, the board that the form
    /// opened on. `now` is the one on screen. Nil if the server marks nothing.
    func seen(opened: Facility, now: Facility) -> Seen? {
        var people: [Controller] = [], also: [Controller] = []
        var plans: [PlannedPosition] = [], alsoPlans: [PlannedPosition] = []
        var plansRev: String?

        switch self {
        case .page(let target, _), .cancelPage(let target), .moveOnPosition(let target, _), .moveOffPosition(let target):
            people = target.members
            alsoPlans = opened.plans(filledBy: people)
        case .putBack(let off):
            return off.seen
        case .acknowledge(let controller):
            people = [controller]
        case .signIn(let controllers, _):
            people = controllers
        case .signOut(let controllers, _):
            people = controllers
            // For whoever is out already nothing happens, so nor to their team or plan.
            let staying = controllers.filter { now.current($0)?.status != .NOT_SIGNED_IN }
            also = staying.flatMap(opened.partners)
            alsoPlans = opened.plans(filledBy: staying + also)
        case .pairTeam(let ojti, let trainee):
            people = [ojti, trainee]
        case .splitTeam(let unit):
            people = [unit.ojti, unit.trainee]
            alsoPlans = opened.plans(filledBy: people)
        case .createPlan(_, _, _, let existing, let overwrite, _):
            guard let rev = opened.plansRev else { return nil }
            plansRev = rev
            // Without overwriting nobody was shown that there is one.
            plans = overwrite ? existing.map { [$0] } ?? [] : []
            also = plans.flatMap(opened.people(filling:))
        case .assignPlan(let plan, let target):
            people = target.members
            plans = [plan]
            also = opened.people(filling: plan)
            alsoPlans = opened.plans(filledBy: people)
        case .adoptPlan(let plan, let controller, _):
            people = [controller]
            plans = [plan]
            also = opened.people(filling: plan)
            alsoPlans = opened.plans(filledBy: people)
        case .cancelPlan(let plan):
            plans = [plan]
            also = opened.people(filling: plan)
        case .sendMessage:
            return nil
        }

        var seen = Seen(plansRev: plansRev)
        for person in also + people { // whoever it names comes last, and counts
            guard let rev = person.rev else { return nil }
            seen.people[person.initials] = rev
        }
        for plan in alsoPlans { seen.plans[plan.id] = plan.rev }
        for plan in plans {
            guard let rev = plan.rev else { return nil }
            seen.plans[plan.id] = rev
        }
        return seen
    }
}

extension OffPosition {
    /// As they were once off position: what Undo starts from.
    fileprivate var seen: Seen? {
        guard let revs = revs ?? left?.members.reduce(into: [:], { $0[$1.initials] = $1.rev }) else { return nil }
        let people = was.members.reduce(into: [:]) { $0[$1.initials] = revs[$1.initials] }
        return people.count == was.members.count ? Seen(people: people) : nil
    }
}

extension Facility {
    func without(plans gone: Set<Int>) -> Facility {
        var board = self
        board.plannedPositions.removeAll { gone.contains($0.id) }
        return board
    }

    func plans(filledBy people: [Controller]) -> [PlannedPosition] {
        let initials = Set(people.map(\.initials))
        let teams = Set(trainingTeams.filter { initials.contains($0.ojti) || initials.contains($0.trainee) }.map(\.id))
        return plannedPositions.filter {
            $0.controllerInitials.map(initials.contains) == true || $0.teamId.map(teams.contains) == true
        }
    }

    func people(filling plan: PlannedPosition) -> [Controller] {
        let team = trainingTeams.first { $0.id == plan.teamId }
        let initials = [plan.controllerInitials, team?.ojti, team?.trainee].compactMap { $0 }
        return allControllers.filter { initials.contains($0.initials) }
    }

    fileprivate func partners(of person: Controller) -> [Controller] {
        guard let team = trainingTeams.first(where: { [$0.ojti, $0.trainee].contains(person.initials) }) else { return [] }
        return allControllers.filter { [team.ojti, team.trainee].contains($0.initials) && $0.initials != person.initials }
    }

    /// Whether everybody and every plan in it is still as it says.
    func isStill(_ seen: Seen) -> Bool {
        seen.people.allSatisfy { who, rev in allControllers.first { $0.initials == who }?.rev == rev }
            && seen.plans.allSatisfy { id, rev in plannedPositions.first { $0.id == id }?.rev == rev }
    }

    /// With what a refusal says about everything in `seen`. Who or what is missing there is gone.
    func updated(with current: BoardPart, about seen: Seen) -> Facility {
        let fresh = Dictionary(current.controllers.map { ($0.initials, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(seen.people.keys).union(fresh.keys)
        let positions = Set(current.plannedPositions.map(\.position))
        var board = self
        for index in board.areas.indices {
            board.areas[index].controllers = areas[index].controllers.compactMap {
                fresh[$0.initials] ?? (seen.people[$0.initials] == nil ? $0 : nil)
            }
        }
        board.trainingTeams = trainingTeams.filter { !known.contains($0.ojti) && !known.contains($0.trainee) }
            + current.trainingTeams
        board.plannedPositions = plannedPositions.filter { seen.plans[$0.id] == nil && !positions.contains($0.position) }
            + current.plannedPositions
        return board
    }
}
