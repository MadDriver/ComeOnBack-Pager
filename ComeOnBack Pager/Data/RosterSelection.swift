//
//  RosterSelection.swift
//  ComeOnBack Pager
//
//  Who the sign in / sign out screens will send: everyone selected, including people a
//  search or filter is hiding, and how many those are.
//

import Foundation

struct RosterSelection {
    let controllers: [Controller]
    let hiddenCount: Int

    /// `selected` holds initials, not `Controller`s: a poll replaces those, and a changed
    /// one would no longer match its selection. The people are sent as `opened` has them, so
    /// that what changed since is noticed.
    init(_ selected: Set<String>, in roster: [Controller], visible: [Controller], opened: Facility? = nil) {
        controllers = roster.filter { selected.contains($0.initials) }.map { opened?.current($0) ?? $0 }
        let shown = Set(visible.map(\.initials))
        hiddenCount = controllers.filter { !shown.contains($0.initials) }.count
    }

    /// "Sign in 3 (1 hidden)"
    func buttonTitle(_ verb: String) -> String {
        guard !controllers.isEmpty else { return verb }
        return "\(verb) \(controllers.count)" + (hiddenCount > 0 ? " (\(hiddenCount) hidden)" : "")
    }
}
