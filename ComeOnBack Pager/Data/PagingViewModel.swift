//
//  PagingViewModel.swift
//  ComeOnBack Pager
//
//  The board view-model. A single ~4s ETag-conditional poll of `GET /api/v3/{fac}`
//  (web-console cadence) replaces v1's split `updateAllControllers` (facility) +
//  `shortPoll` (signed-in) and the 30s / 5-min timers. One payload carries the whole
//  roster nested in `areas[].controllers`; the board lists are derived from each
//  controller's `status`. Writes go through `perform`, which refetches the board and keeps
//  whatever did not go through in `failures`.
//

import Combine
import SwiftUI
import OSLog

@MainActor
final class PagingViewModel: ObservableObject {
    private let logger = Logger(subsystem: Logger.subsystem, category: "PagingViewModel")

    @Published var facility: Facility? = nil
    /// Non-nil after a transient poll failure; surfaced as a board alert.
    @Published var errorMessage: String? = nil
    /// Writes not known to have gone through, newest first; shown by `ActionBanners`.
    @Published private(set) var failures: [ActionFailure] = []
    /// Accepted writes the board has not caught up with, once that takes long enough to
    /// notice. Until it does, the people concerned still look untouched.
    @Published private(set) var notYetOnBoard: [ConsoleAction] = []
    /// Direct pages whose position has an unassigned plan (§9.2), shown on the board.
    @Published private(set) var planPrompts: [PlanPrompt] = []
    /// Whoever was just taken off position and can still be put back, the latest first.
    @Published private(set) var undoOffers: [UndoOffer] = []
    /// Whoever was put back, but by a server that started their time on position again.
    @Published private(set) var restartedTimes: [RestartedTime] = []
    /// Ids of the writes awaiting an answer.
    @Published private var running: Set<String> = []
    /// Per-recipient outcomes of the messages sent, by the sending screen's attempt.
    private(set) var messageResults: [UUID: [SendResult]] = [:]

    /// Fires when the board shows that a write reported as failed did go through, so the
    /// screen that sent it can close.
    let confirmations = PassthroughSubject<ConsoleAction, Never>()

    private let api: APIClient
    /// What the screens show as the current time too, so a test can stop every clock.
    let now: () -> Date
    private let noticeDelay: TimeInterval
    /// How long Undo is offered; nil for `standardUndoTime`.
    private let undoTime: TimeInterval?
    /// Those already tapped: they stay until their answer is there.
    private var undoing: Set<UUID> = []
    private var awaitingBoard: [ConsoleAction] = []
    private var ownChanges = OwnChanges()

    // Fetches are numbered in the order they start. One that started before the latest
    // write finished, or before a fetch already shown, carries an older board.
    private var fetchCount = 0
    private var newestShownFetch = 0
    private var oldestUsableFetch = 1
    /// Goes up with every answer that the board on screen has taken in. Unchanged since a
    /// request was sent: its answer can't be older than what is shown.
    private var boardUpdates = 0

    /// Last strong validator; sent as `If-None-Match` so an unchanged tick is a cheap 304.
    /// The server moves it with every accepted write. Nil once the board on screen is not the
    /// one that it stands for.
    private var etag: String? = nil
    /// The server's clock at the latest fetch. Nil if it didn't say.
    @Published private(set) var serverTime: Date? = nil
    /// When the board on screen was asked for, not when it arrived: the iPad may have slept
    /// in between.
    @Published private var boardDate: Date? = nil
    /// Set on a terminal condition (410 upgrade / 403 revoked / unrecoverable 401) so
    /// the poll loop stops promptly — the session/lock flip tears this screen down too.
    private var terminated = false

    init(
        api: APIClient, now: @escaping () -> Date = Date.init, noticeDelay: TimeInterval = 1.5,
        undoTime: TimeInterval? = nil
    ) {
        self.api = api
        self.now = now
        self.noticeDelay = noticeDelay
        self.undoTime = undoTime
    }

    // MARK: - Polling

    /// Poll the board every `APIConfig.pollInterval`s until the driving `.task` is
    /// cancelled (view torn down) or a terminal error stops it.
    func poll() async {
        while !Task.isCancelled && !terminated {
            await refresh()
            if terminated { break }
            try? await Task.sleep(nanoseconds: UInt64(APIConfig.pollInterval * 1_000_000_000))
        }
    }

    /// One conditional fetch: 200 → swap the board + ETag; 304 → keep it. Terminal
    /// errors have already flipped the session/lock at the choke point; transient ones
    /// surface a message and leave the last board in place. Returns whether the board is
    /// now at least as recent as this call.
    @discardableResult
    func refresh() async -> Bool {
        fetchCount += 1
        let fetch = fetchCount
        let started = now(), version = etag, updates = boardUpdates
        do {
            let result = try await api.getStatus(etag: version)
            guard fetch >= oldestUsableFetch else { return newestShownFetch > fetch }
            // One asked for earlier has been shown meanwhile, and may have been answered later.
            if boardUpdates != updates, isOlder(result, askedWith: version) { return true }
            switch result {
            case .modified(let facility, let newEtag, let serverTime):
                self.facility = facility
                self.etag = newEtag
                self.serverTime = serverTime
            case .notModified(let serverTime):
                self.serverTime = serverTime
            }
            boardUpdates += 1
            boardDate = started
            newestShownFetch = fetch
            oldestUsableFetch = fetch + 1
            errorMessage = nil
            reconcileWithBoard()
            return true
        } catch let error as APIError where error.isTerminal {
            terminated = true
            return false
        } catch {
            guard fetch >= oldestUsableFetch else { return newestShownFetch > fetch }
            errorMessage = "Unable to reach the server. Retrying…"
            notYetOnBoard = awaitingBoard
            logger.error("status poll failed: \(error)")
            return false
        }
    }

    private func isOlder(_ result: StatusResult, askedWith version: String?) -> Bool {
        switch result {
        case .modified(_, _, let time):
            guard let time, let serverTime else { return false }
            return time < serverTime
        case .notModified:
            return version != etag // it is about the board from before
        }
    }

    /// The time of the board on screen once that is too long ago to rely on.
    var outdatedBoardDate: Date? {
        boardDate.flatMap { now().timeIntervalSince($0) > APIConfig.boardMaxAge ? $0 : nil }
    }

    // MARK: - Times

    /// The facility's; the iPad's until the first board.
    var clock: FacilityClock { facility?.clock ?? FacilityClock() }

    func moment(of beBack: BeBack) -> Date? {
        clock.moment(of: beBack.stringValue, dueAt: beBack.dueAt, near: now())
    }

    func moment(of plan: PlannedPosition) -> Date? {
        clock.moment(of: plan.time, near: now())
    }

    // MARK: - Derived board lists

    private var allControllers: [Controller] {
        facility?.allControllers ?? []
    }

    var signedIn: [Controller] {
        allControllers.filter { $0.status.isSignedIn }
    }

    var notSignedIn: [Controller] {
        allControllers.filter { $0.status == .NOT_SIGNED_IN }
    }

    var pagedBack: [Controller] {
        let now = self.now()
        return signedIn
            .filter { $0.status == .PAGED_BACK }
            .sorted {
                timeRank($0.beBack?.stringValue, dueAt: $0.beBack?.dueAt, now: now, on: clock)
                    < timeRank($1.beBack?.stringValue, dueAt: $1.beBack?.dueAt, now: now, on: clock)
            }
    }

    /// Effectively empty under v3 (the API signs controllers in as AVAILABLE, so they
    /// surface under `onBreak`/AVAILABLE); kept for the "Signed In" board section in
    /// case the server ever emits it.
    var newlySignedIn: [Controller] {
        signedIn.filter { $0.status == .SIGNED_IN }.sorted()
    }

    var onBreak: [Controller] {
        pagedBack + signedIn.filter { $0.status == .AVAILABLE }.sorted()
    }

    var onPosition: [Controller] {
        signedIn.filter { $0.status == .ON_POSITION }.sorted()
    }

    // MARK: - Training teams + interleaved board items (R2)

    var trainingTeams: [TrainingTeam] { facility?.trainingTeams ?? [] }
    var plannedPositions: [PlannedPosition] { facility?.plannedPositions ?? [] }

    private var controllersByInitials: [String: Controller] {
        Dictionary(allControllers.map { ($0.initials, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Team units keyed by *each* member's initials (both point at the same unit).
    /// A team whose members aren't both on the current roster is skipped (tolerate the
    /// momentary roster/team skew a poll can expose — mirrors `board.ts:buildTeamUnits`).
    private var unitsByMember: [String: TeamUnit] {
        let byInitials = controllersByInitials
        var map: [String: TeamUnit] = [:]
        for team in trainingTeams {
            guard let ojti = byInitials[team.ojti], let trainee = byInitials[team.trainee] else { continue }
            let unit = TeamUnit(team: team, ojti: ojti, trainee: trainee)
            map[team.ojti] = unit
            map[team.trainee] = unit
        }
        return map
    }

    /// One resolved unit per team, the oldest first, so that a row keeps its place.
    var teamUnits: [TeamUnit] {
        var seen = Set<Int>()
        return unitsByMember.values.filter { seen.insert($0.team.id).inserted }.sorted { $0.id < $1.id }
    }

    /// Signed-in controllers not already on a team — the only valid pairing candidates.
    var unteamed: [Controller] {
        signedIn.filter { team(forInitials: $0.initials) == nil }.sorted { $0.initials < $1.initials }
    }

    /// The team a controller belongs to (by initials), if any.
    func team(forInitials initials: String) -> TrainingTeam? {
        trainingTeams.first { $0.ojti == initials || $0.trainee == initials }
    }

    /// The AVAILABLE (right) side: the paged callup queue (singles/teams + unassigned
    /// plan holes, interleaved ASAP→SOON→HH:MM) followed by the not-paged available
    /// controllers/teams by sign-on time. Ports `board.ts:buildQueue`+`buildAvailable`,
    /// merged into the pager's single AVAILABLE list.
    var availableItems: [AvailableRow] {
        let units = unitsByMember
        var planByInitials: [String: PlannedPosition] = [:]
        var planByTeam: [Int: PlannedPosition] = [:]
        var holes: [PlannedPosition] = []
        for plan in plannedPositions {
            if let initials = plan.controllerInitials { planByInitials[initials] = plan }
            else if let teamId = plan.teamId { planByTeam[teamId] = plan }
            else { holes.append(plan) }
        }

        // Callup queue: paged singles/teams (carrying any assigned plan) + holes.
        var queue: [AvailableRow] = []
        var seenTeams = Set<Int>()
        for controller in allControllers where controller.status == .PAGED_BACK && controller.beBack != nil {
            if let unit = units[controller.initials] {
                guard seenTeams.insert(unit.team.id).inserted else { continue }
                queue.append(.team(unit, plan: planByTeam[unit.team.id]))
            } else {
                queue.append(.single(controller, plan: planByInitials[controller.initials]))
            }
        }
        queue.append(contentsOf: holes.map { AvailableRow.hole($0) })
        let now = self.now()
        queue.sort {
            timeRank($0.queueTime, dueAt: $0.queueDueAt, now: now, on: clock)
                < timeRank($1.queueTime, dueAt: $1.queueDueAt, now: now, on: clock)
        }

        // Available: not paged, not on position. A team shows only when both members
        // are available (else its members appear as singles).
        var available: [AvailableRow] = []
        seenTeams.removeAll()
        for controller in allControllers where controller.status == .AVAILABLE || controller.status == .SIGNED_IN {
            if let unit = units[controller.initials] {
                guard seenTeams.insert(unit.team.id).inserted else { continue }
                let partner = unit.ojti.initials == controller.initials ? unit.trainee : unit.ojti
                guard partner.status == .AVAILABLE || partner.status == .SIGNED_IN else {
                    seenTeams.remove(unit.team.id)  // let the partner-less member fall through as a single
                    available.append(.single(controller, plan: nil))
                    continue
                }
                available.append(.team(unit, plan: nil))
            } else {
                available.append(.single(controller, plan: nil))
            }
        }
        available.sort { ($0.atTime ?? .distantFuture) < ($1.atTime ?? .distantFuture) }

        return queue + available
    }

    /// The ON POSITION (left) side: current reality only. A team plugged in together
    /// (both ON_POSITION) collapses to one row; otherwise members show individually.
    var onPositionItems: [OnPositionRow] {
        let units = unitsByMember
        var items: [OnPositionRow] = []
        var seenTeams = Set<Int>()
        for controller in onPosition {
            if let unit = units[controller.initials],
               unit.ojti.status == .ON_POSITION, unit.trainee.status == .ON_POSITION {
                guard seenTeams.insert(unit.team.id).inserted else { continue }
                items.append(.team(unit))
            } else {
                items.append(.single(controller))
            }
        }
        return items
    }

    // MARK: - What lies under a finger

    /// The rows of both lists, top to bottom, and for a team whom its phone button is for.
    /// While this stays the same a tap aimed at a row or its button still lands where it was
    /// aimed, whatever else a refresh brought.
    /// A line that says a page wasn't sent makes its row a little higher.
    var boardOrder: [String] {
        let notices = PageNotice.all(for: facility?.allControllers ?? [], serverTime: serverTime).map(\.text)
        return onPositionItems.map(\.id) + ["available"] + notices + availableItems.map { row in
            // Once the first of two without the app is reached, the button is the other's.
            guard case .team(let unit, _) = row, let toCall = unit.stillToCall.first else { return row.id }
            return "\(row.id) call \(toCall.initials)"
        }
    }

    /// The same for the Teams screen: the people to pick from, and below them the teams. Somebody
    /// more or less above can move every team down or up a row.
    var teamsOrder: [String] { unteamed.map(\.initials) + ["teams"] + teamUnits.map { "team-\($0.id)" } }

    /// The banners `ActionBanners` shows, top to bottom, and which of them offer "Send
    /// again". `ownActions` are the showing screen's own: those offer none.
    func bannersShown(planPrompts showsPlanPrompts: Bool, ownActions: [ConsoleAction] = [], limit: Int = 3) -> [String] {
        var shown: [String] = outdatedBoardDate == nil ? [] : ["old board"]
        for failure in failures.prefix(limit) {
            let isOwn = ownActions.contains { $0.id == failure.id }
            let button = isRunning(failure.action) ? "sending" : advice(for: failure) == .retry && !isOwn ? "again" : "none"
            shown.append("failure \(failure.id) \(button)")
        }
        if failures.count > limit { shown.append("more failures") }
        if !notYetOnBoard.isEmpty { shown.append("not on the board yet") }
        if showsPlanPrompts { shown += planPrompts.map { "plan \($0.id)" } }
        return shown
    }

    /// An unassigned plan whose position matches a just-created direct page — the
    /// reconciliation prompt (design spec §9.2). At most one plan per position, so the
    /// match is unambiguous.
    func matchingUnassignedPlan(forPosition: String?) -> PlannedPosition? {
        guard let forPosition else { return nil }
        return plannedPositions.first { plan in
            plan.status == "planned" && plan.controllerInitials == nil && plan.teamId == nil
                && plan.position.uppercased() == forPosition.uppercased()
        }
    }

    // MARK: - Performing writes

    /// Run a write from the UI. Returns true only when the server accepted it or the board
    /// shows it; anything else is recorded in `failures`, so no caller can drop one
    /// silently. A second call for an action already in flight is ignored. `openedOn` is the
    /// board that a form opened on, if this comes from one.
    @discardableResult
    func perform(_ action: ConsoleAction, openedOn: Facility? = nil) async -> Bool {
        var checksBoard = mayHaveGoneThrough(action) || outdatedBoardDate != nil
        // A form can have been open while the board changed underneath it.
        checksBoard = checksBoard || standing(of: action) != .unchanged
        // The board on screen can be from before they were even off position.
        if case .putBack = action { checksBoard = true }
        return await run(
            action, openedOn: openedOn, deadline: action.deadline(on: clock, now: now()),
            teamsShown: openedOn?.trainingTeams, checkingBoardFirst: checksBoard
        )
    }

    /// Send a failed write again, but only if the board, fetched afresh, shows that it is
    /// still wanted.
    @discardableResult
    func retry(_ failure: ActionFailure) async -> Bool {
        guard advice(for: failure) == .retry else { return false }
        return await run(
            failure.action, deadline: failure.deadline, teamsShown: failure.teamsShown,
            checkingBoardFirst: true, isRetry: true
        )
    }

    func advice(for failure: ActionFailure) -> FailureAdvice {
        if case .sendMessage = failure.action { return .useMessages }
        if let deadline = failure.deadline, let time = failure.action.clockTime, now() >= deadline {
            return .timePassed(time.stringValue)
        }
        // Refused again without overwriting, or for as long as it says that nothing has changed.
        if failure.code == "plan_exists" || failure.code == "changed" { return .boardChanged }
        if let facility, failure.action.standing(on: facility) == .changed { return .boardChanged }
        if hasMovedOn(since: failure) {
            return failure.outcomeUnknown ? .mayBeUndone : .boardChanged
        }
        return .retry
    }

    /// Whether the board has changed in a way that may hide what became of it. With `seen` only
    /// those it is about count: every write to one of them shows in their marks.
    private func hasMovedOn(since failure: ActionFailure) -> Bool {
        if let seen = failure.seen, let facility {
            return (failure.outcomeUnknown || failure.onlyAtVersion != nil) && !facility.isStill(seen)
        }
        return failure.onlyAtVersion.map { $0 != etag } ?? false
    }

    func failure(for action: ConsoleAction) -> ActionFailure? {
        failures.first { $0.id == action.id }
    }

    func isRunning(_ action: ConsoleAction) -> Bool {
        running.contains(action.id)
    }

    func dismiss(_ failure: ActionFailure) {
        failures.removeAll { $0.id == failure.id }
    }

    /// Put them back where they were, unless something has changed since. Whatever keeps it
    /// from happening ends up in `failures`, like any other write.
    func undo(_ offer: UndoOffer) async {
        guard !isRunning(offer.action), undoing.insert(offer.id).inserted else { return }
        await perform(undoOffers.first { $0.id == offer.id }?.action ?? offer.action)
        undoing.remove(offer.id)
        undoOffers.removeAll { $0.id == offer.id }
    }

    /// Answer a §9.2 prompt; `action` is nil to keep both the page and the plan.
    func resolve(_ prompt: PlanPrompt, with action: ConsoleAction?) async {
        planPrompts.removeAll { $0.id == prompt.id }
        if let action { await perform(action) }
    }

    private func run(
        _ action: ConsoleAction, openedOn: Facility? = nil, deadline: Date?, teamsShown: [TrainingTeam]?,
        checkingBoardFirst: Bool, isRetry: Bool = false
    ) async -> Bool {
        guard running.insert(action.id).inserted else { return false }
        defer {
            running.remove(action.id)
            if let index = failures.firstIndex(where: { $0.id == action.id }) { failures[index].teamsShown = teamsShown }
        }

        let seen = seen(by: action, openedOn: openedOn, isRetry: isRetry)
        if checkingBoardFirst, let blocked = await reasonNotToSend(action, seen: seen, deadline: deadline, isRetry: isRetry) {
            return blocked == .alreadyDone
        }
        let version = etag, before = facility, updates = boardUpdates
        let wasInDoubt = failure(for: action)?.outcomeUnknown == true
        if let change = teamsThatWouldEnd(with: action, otherThan: teamsShown) {
            record(ActionFailure(
                action: action, reason: Self.nothingSent(inDoubt: wasInDoubt), code: "changed", outcomeUnknown: wasInDoubt,
                date: now(), deadline: deadline, onlyAtVersion: wasInDoubt ? version : nil, seen: seen,
                boardFetchedSince: true, change: change
            ))
            return false
        }
        do {
            let answer = try await send(action, seen: seen)
            if let seen, let answer { ownChanges.add(sent: seen, answer: answer) }
            if case .cancelPlan(let plan) = action { ownChanges.cancelled.insert(plan.id) }
            boardIsBehind()
            wasAccepted(action)
            offerUndo(of: action, from: before, revs: answer?.people)
            return true
        } catch {
            boardIsBehind()
            logger.error("\(action.summary): \(error)")
            let apiError = error as? APIError
            let isRefused = apiError?.code == "changed"
            let outcomeUnknown = apiError?.outcomeUnknown ?? true
            // A board shown since this was sent may be newer than the refusal.
            if let seen, let current = apiError?.current, boardUpdates == updates {
                facility = facility?.updated(with: current, about: seen)
                etag = nil
                boardUpdates += 1
            }
            record(ActionFailure(
                action: action,
                reason: isRefused ? Self.nothingSent(inDoubt: wasInDoubt) : apiError?.userMessage ?? "Something went wrong.",
                code: apiError?.code,
                // A refusal now says nothing about an earlier try.
                outcomeUnknown: outcomeUnknown || wasInDoubt,
                date: now(),
                deadline: deadline,
                onlyAtVersion: outcomeUnknown || wasInDoubt ? version : nil,
                seen: seen,
                change: isRefused ? facility.flatMap { action.change(on: $0, seen: seen) } : nil
            ))
            if apiError?.isTerminal == true { return false }
            // The server's state decides, not the lost or refused reply.
            guard await refresh() else { return false }
            guard standing(of: action) == .done else {
                if isRefused { sayWhatChanged(for: action) }
                return false
            }
            // After a refusal it was somebody else who took them off.
            if outcomeUnknown { offerUndo(of: action, from: before) }
            return true
        }
    }

    /// A sign-out also ends a team. One made while the form was open has not been decided about:
    /// a server that compares `seen` notices, an older one doesn't.
    private func teamsThatWouldEnd(with action: ConsoleAction, otherThan shown: [TrainingTeam]?) -> String? {
        guard case .signOut(let leaving, _) = action, let shown, let facility else { return nil }
        let initials = Set(leaving.map(\.initials))
        let made = facility.trainingTeams.filter { team in
            initials.contains(team.ojti) != initials.contains(team.trainee)
                && !shown.contains { $0.id == team.id }
        }
        return made.isEmpty ? nil : made.map { "\($0.ojti) and \($0.trainee) are now a team" }.joined(separator: ", ")
    }

    private static func nothingSent(inDoubt: Bool) -> String {
        inDoubt ? "Nothing was sent now. The first try may have gone through before this changed." : "Nothing was sent."
    }

    private func sayWhatChanged(for action: ConsoleAction) {
        guard let facility, let index = failures.firstIndex(where: { $0.id == action.id }) else { return }
        failures[index].change = action.change(on: facility, seen: failures[index].seen) ?? failures[index].change
    }

    /// What to tell the server was on screen. While the answer to this very request is missing,
    /// exactly what it said then: that is how the server knows it again and never does it twice.
    private func seen(by action: ConsoleAction, openedOn: Facility?, isRetry: Bool) -> Seen? {
        let earlier = failure(for: action)
        if let earlier, earlier.outcomeUnknown, earlier.action == action, advice(for: earlier) == .retry { return earlier.seen }
        guard let facility else { return nil }
        let opened = (openedOn ?? facility).without(plans: ownChanges.cancelled)
        let seen = (isRetry ? earlier?.seen : nil) ?? action.seen(opened: opened, now: facility)
        return seen.map(ownChanges.applied)
    }

    /// An earlier try at this may have reached the server without the board showing it.
    private func mayHaveGoneThrough(_ action: ConsoleAction) -> Bool {
        if failure(for: action)?.outcomeUnknown == true { return true }
        // The move off position that Undo is about is no try at undoing it.
        if case .putBack = action { return false }
        return awaitingBoard.contains { $0.id == action.id }
    }

    /// Five seconds. Longer for whoever has to find the button by ear or with a switch.
    private static var standardUndoTime: TimeInterval {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning ? 30 : 5
    }

    /// `revs` is what the server said about them once they were off.
    private func offerUndo(of action: ConsoleAction, from before: Facility?, revs: [String: String]? = nil) {
        guard let before, var off = offPosition(after: action, from: before, revs: revs) else { return }
        // They were off already, so it was somebody else, and perhaps from another position.
        if let revs, !off.was.members.allSatisfy({ revs[$0.initials] != nil }) { return }
        if let facility { off.settle(on: facility) }
        let offer = UndoOffer(off: off)
        undoOffers.insert(offer, at: 0)
        Task {
            try? await Task.sleep(nanoseconds: UInt64((undoTime ?? Self.standardUndoTime) * 1_000_000_000))
            guard !undoing.contains(offer.id) else { return } // `undo` takes it away
            undoOffers.removeAll { $0.id == offer.id }
        }
    }

    private func offPosition(after action: ConsoleAction, from before: Facility, revs: [String: String]?) -> OffPosition? {
        switch action {
        case .moveOffPosition(let target): return OffPosition(target, on: before, revs: revs)
        case .splitTeam(let unit): return OffPosition(splitting: unit, on: before, revs: revs)
        default: return nil
        }
    }

    /// After an Undo, say so if the board shows that the time from before wasn't kept.
    private func noteRestartedTime(after action: ConsoleAction) {
        guard case .putBack(let off) = action, let facility, action.standing(on: facility) == .done,
              !restartedTimes.contains(where: { $0.off.was == off.was }) else { return }
        let whose = off.timeStartedAgain(on: facility)
        guard !whose.isEmpty else { return }
        let restarted = RestartedTime(off: off, whose: whose)
        restartedTimes.insert(restarted, at: 0)
        Task {
            try? await Task.sleep(nanoseconds: UInt64((undoTime ?? Self.standardUndoTime) * 1_000_000_000))
            restartedTimes.removeAll { $0.id == restarted.id }
        }
    }

    private enum Blocked { case alreadyDone, notSent }

    /// Fetch the board before repeating something whose outcome is in doubt, or before acting
    /// on an old board or from a form opened on one. Nil when it is still wanted and has not happened.
    /// `seen` is this action's own: after a lost answer somebody else may have been picked.
    private func reasonNotToSend(
        _ action: ConsoleAction, seen: Seen?, deadline: Date?, isRetry: Bool
    ) async -> Blocked? {
        let earlier = failure(for: action)
        let inDoubt = mayHaveGoneThrough(action)
        let version = earlier?.onlyAtVersion ?? etag
        // Sending again after the banner said to check is a decision, not a repeat.
        let wasTold = earlier.map { advice(for: $0) != .retry } ?? false
        guard await refresh() else {
            record(ActionFailure(
                action: action,
                reason: inDoubt
                    ? "Still no answer from the server, so nothing was sent now. An earlier try may have gone through."
                    : "No answer from the server, so nothing was sent.",
                outcomeUnknown: inDoubt,
                date: earlier?.date ?? now(),
                deadline: deadline,
                onlyAtVersion: inDoubt ? version : nil,
                seen: seen
            ))
            return .notSent
        }
        switch standing(of: action) {
        case .done:
            failures.removeAll { $0.id == action.id }
            noteRestartedTime(after: action) // another console put them back
            return .alreadyDone
        case .changed:
            // An earlier try whose reply was lost may have gone out before this changed.
            let inDoubt = earlier?.outcomeUnknown == true
            record(ActionFailure(
                action: action,
                reason: Self.nothingSent(inDoubt: inDoubt),
                outcomeUnknown: inDoubt,
                date: now(), deadline: deadline, onlyAtVersion: version, seen: seen, boardFetchedSince: true,
                change: facility.flatMap { action.change(on: $0, seen: seen) }
            ))
            return .notSent
        case .unchanged:
            if let earlier, earlier.outcomeUnknown, !wasTold, hasMovedOn(since: earlier) {
                record(ActionFailure(
                    action: action, reason: "Nothing was sent now.", outcomeUnknown: true,
                    date: now(), deadline: deadline, onlyAtVersion: version, seen: seen, boardFetchedSince: true
                ))
                return .notSent
            }
            // The person can still send a late page on purpose from its own screen.
            if isRetry, let deadline, now() >= deadline { return .notSent }
            return nil
        }
    }

    private func standing(of action: ConsoleAction) -> ActionStanding {
        facility.map { action.standing(on: $0) } ?? .unchanged
    }

    private func record(_ failure: ActionFailure) {
        failures.removeAll { $0.id == failure.id }
        failures.insert(failure, at: 0)
    }

    /// Any fetch already under way may predate the write that just finished.
    private func boardIsBehind() {
        oldestUsableFetch = fetchCount + 1
    }

    private func wasAccepted(_ action: ConsoleAction) {
        failures.removeAll { $0.id == action.id }
        undoOffers.removeAll { $0.action.id == action.id } // moved again since, or put back
        restartedTimes.removeAll { ConsoleAction.putBack($0.off).id == action.id }
        promptForPlan(after: action)
        awaitingBoard.append(action)
        Task { await refresh() }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(noticeDelay * 1_000_000_000))
            notYetOnBoard = awaitingBoard
        }
    }

    /// Settle everything that was waiting for a board newer than the last write.
    private func reconcileWithBoard() {
        guard let facility else { return }
        awaitingBoard.forEach(noteRestartedTime)
        awaitingBoard = []
        notYetOnBoard = []
        for index in undoOffers.indices { undoOffers[index].off.settle(on: facility) }

        let confirmed = failures.filter { $0.action.standing(on: facility) == .done }.map(\.action)
        failures.removeAll { confirmed.contains($0.action) }
        for index in failures.indices { failures[index].boardFetchedSince = true }

        planPrompts.removeAll { prompt in
            !prompt.plan.isSame(as: facility.current(prompt.plan))
                || !prompt.target.members.allSatisfy { getController(withInitials: $0.initials)?.isPaged(prompt.page) == true }
        }
        // Paged by now, which is what linking them to the plan starts from.
        planPrompts = planPrompts.map { PlanPrompt(plan: $0.plan, target: facility.current($0.target) ?? $0.target, page: $0.page) }
        for action in confirmed {
            promptForPlan(after: action)
            noteRestartedTime(after: action)
            // One still in flight reports its own outcome.
            if !running.contains(action.id) { confirmations.send(action) }
        }
    }

    private func promptForPlan(after action: ConsoleAction) {
        guard case .page(let target, let page) = action,
              let plan = matchingUnassignedPlan(forPosition: page.forPosition) else { return }
        planPrompts.removeAll { $0.id == plan.id }
        // Once the board shows the page, as it shows them.
        let current = facility?.current(target).flatMap { now in now.members.allSatisfy { $0.isPaged(page) } ? now : nil }
        planPrompts.append(PlanPrompt(plan: plan, target: current ?? target, page: page))
    }

    /// Returns the new marks from the answer.
    private func send(_ action: ConsoleAction, seen: Seen?) async throws -> Seen? {
        switch action {
        case .page(.controller(let controller), let beBack):
            return try await api.submitBeBack(
                initials: controller.initials, time: beBack.stringValue, forPosition: beBack.forPosition, seen: seen
            )
        case .page(.team(let unit), let beBack):
            return try await api.pageTeam(id: unit.id, time: beBack.stringValue, forPosition: beBack.forPosition, seen: seen)
        case .cancelPage(.controller(let controller)):
            return try await api.removeBeBack(initials: controller.initials, seen: seen)
        case .cancelPage(.team(let unit)):
            return try await api.cancelTeamPage(id: unit.id, seen: seen)
        case .acknowledge(let controller):
            guard let shown = controller.beBack else {
                throw APIError.notFound(message: "There was no page to acknowledge.")
            }
            return try await api.ackBeBack(
                initials: controller.initials, time: shown.stringValue, forPosition: shown.forPosition, seen: seen
            )
        case .moveOnPosition(.controller(let controller), let position):
            return try await api.moveOnPosition(initials: controller.initials, position: position, seen: seen)
        case .moveOnPosition(.team(let unit), let position):
            return try await api.moveTeamOnPosition(id: unit.id, position: position, seen: seen)
        case .moveOffPosition(.controller(let controller)):
            return try await api.moveOffPosition(initials: controller.initials, seen: seen)
        case .moveOffPosition(.team(let unit)):
            return try await api.moveTeamOffPosition(id: unit.id, seen: seen)
        case .putBack(let off):
            // Their time on position goes on. An older server starts it again: `noteRestartedTime`.
            switch off.was {
            case .controller(let controller):
                return try await api.moveOnPosition(
                    initials: controller.initials, position: off.position, seen: seen, since: controller.atTime
                )
            case .team(let unit) where off.wasSplit:
                // One write puts the trainee where the instructor is and makes them a team, so
                // neither can come back without the other.
                let team = try await api.createTeam(ojti: unit.ojti.initials, trainee: unit.trainee.initials, seen: seen)
                guard let team, let since = unit.trainee.atTime else { return team?.seen }
                // If only this fails they are back all the same, and `noteRestartedTime` says it.
                let after = try? await api.changeTeamSince(id: team.id, since: [unit.trainee.initials: since], seen: team.seen)
                return after ?? team.seen
            case .team(let unit):
                let since = [unit.ojti, unit.trainee].reduce(into: [:]) { $0[$1.initials] = $1.atTime }
                return try await api.moveTeamOnPosition(id: unit.id, position: off.position, seen: seen, since: since)
            }
        case .signIn(let controllers, _):
            return try await api.signIn(initials: controllers.map(\.initials), seen: seen)
        case .signOut(let controllers, _):
            return try await api.signOut(initials: controllers.map(\.initials), seen: seen)
        case .pairTeam(let ojti, let trainee):
            return try await api.createTeam(ojti: ojti.initials, trainee: trainee.initials, seen: seen)?.seen
        case .splitTeam(let unit):
            return try await api.splitTeam(id: unit.id, seen: seen)
        case .createPlan(let position, let time, _, _, let overwrite, _):
            return try await api.createPlanned(position: position, time: time, overwrite: overwrite, seen: seen)
        case .assignPlan(let plan, .controller(let controller)):
            return try await api.assignPlanned(id: plan.id, controllerInitials: controller.initials, seen: seen)
        case .assignPlan(let plan, .team(let unit)):
            return try await api.assignPlanned(id: plan.id, teamId: unit.id, seen: seen)
        case .adoptPlan(let plan, let controller, _):
            return try await api.assignPlanned(
                id: plan.id, controllerInitials: controller.initials, adoptExistingBeBack: true, seen: seen
            )
        case .cancelPlan(let plan):
            return try await api.cancelPlanned(id: plan.id, seen: seen)
        case .sendMessage(let message, let controllers, let attempt):
            messageResults[attempt] = try await api.sendMessage(
                messageId: message.id, initials: controllers.map(\.initials)
            )
            return nil
        }
    }

    // MARK: - Lookups

    func getController(withInitials initials: String) -> Controller? {
        allControllers.first { $0.initials == initials }
    }

    func listMessages() async throws -> [CannedMessage] {
        try await api.listMessages()
    }
}

#if DEBUG
extension PagingViewModel {
    /// A view-model backed by a no-token API client — for SwiftUI previews only
    /// (no network is ever reached).
    static var preview: PagingViewModel {
        PagingViewModel(api: APIClient(auth: PreviewTokenProvider()))
    }
}

private struct PreviewTokenProvider: AccessTokenProviding {
    func currentAccessToken() async -> String? { nil }
    func validAccessToken(previous: String?) async -> TokenRefreshResult { .loggedOut }
}
#endif
