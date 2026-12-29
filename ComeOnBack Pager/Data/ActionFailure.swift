//
//  ActionFailure.swift
//  ComeOnBack Pager
//
//  A write that is not known to have gone through, and the question a page raises when a
//  plan for the same position is still unassigned.
//

import Foundation

/// Stays on screen until it is retried successfully, superseded or dismissed, or until the
/// board shows the result after all.
struct ActionFailure: Identifiable, Equatable {
    let action: ConsoleAction
    var reason: String
    /// The server's error code, when it answered with one.
    var code: String? = nil
    /// The server may have applied it: the reply was lost, or it failed partway.
    var outcomeUnknown: Bool
    var date: Date
    /// When the requested clock time passes.
    var deadline: Date?
    /// Retry only while the board is still at this version (its ETag). Once it has moved, the
    /// write may have gone through and been undone, which looks the same as never having
    /// arrived. Nil when it certainly was not applied.
    var onlyAtVersion: String? = nil
    /// What it said was on screen. While an answer is missing, trying again has to say the same.
    var seen: Seen? = nil
    /// The teams on the board that its form opened on: trying again must not end another one.
    var teamsShown: [TrainingTeam]? = nil
    /// The board has been fetched since the attempt, so what it shows counts as evidence.
    var boardFetchedSince = false
    /// Why it was held back, when that can be put in words.
    var change: String? = nil

    var id: String { action.id }
    var title: String { action.failureTitle(outcomeUnknown: outcomeUnknown) }
}

/// What the person can safely do about a failure now.
enum FailureAdvice: Equatable {
    /// Nothing that matters to it has changed, so sending it again is still what was meant.
    case retry
    case timePassed(String)
    case boardChanged
    /// The board has moved on since the reply was lost, perhaps for someone else, so it cannot
    /// tell whether this went through.
    case mayBeUndone
    /// The outcome is only shown on the screen that sends it.
    case useMessages
}

/// "AB was paged for LC2, which has an unassigned plan. What should happen to the plan?"
struct PlanPrompt: Identifiable, Equatable {
    let plan: PlannedPosition
    let target: PageTarget
    let page: BeBack

    var id: Int { plan.id }
}

extension ActionFailure {
    /// The reason, then what the person should do about it now.
    func explanation(_ advice: FailureAdvice) -> String {
        switch advice {
        case .retry where outcomeUnknown:
            return reason + (boardFetchedSince
                ? " The board still shows \(action.subject) as before."
                : " The board has not refreshed since.")
        case .retry:
            return reason
        case .timePassed(let time):
            return "\(reason) \(time) has passed: check \(action.subject) before doing anything more."
        case .boardChanged:
            if let change { return "\(reason) \(change). Check before doing anything more." }
            return "\(reason) The board has changed since: check \(action.subject) before doing anything more."
        case .mayBeUndone:
            if case .page = action {
                return "\(reason) If the first try went through, it may have been cancelled since. "
                    + "Ask \(action.subject). If it's still needed, page again."
            }
            return "\(reason) If the first try went through, it may have been undone since. "
                + "Check \(action.subject). If it's still needed, do it again."
        case .useMessages:
            return reason + (outcomeUnknown
                ? " Check with \(action.subject) before sending it again from Messages."
                : " Send it again from Messages.")
        }
    }
}
