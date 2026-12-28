//
//  SplitTeamButton.swift
//  ComeOnBack Pager
//
//  "Split team", with what it does to the trainee: "Split team · HD off LC2". A page is taken
//  from somebody who may be on their way already, so that asks first. Off position doesn't.
//

import SwiftUI

struct SplitTeamButton: View {
    /// As the board has them now. What the button says is what a tap does.
    let unit: TeamUnit
    let minHeight: CGFloat?
    let split: (TeamUnit) -> Void

    /// The team as it was when the question came up: a refresh must not change what a "yes" is to.
    @State private var askingAbout: TeamUnit?

    /// `asking` opens with the question that a tap raises.
    init(unit: TeamUnit, minHeight: CGFloat? = 44, asking: Bool = false, split: @escaping (TeamUnit) -> Void) {
        self.unit = unit
        self.minHeight = minHeight
        self.split = split
        _askingAbout = State(initialValue: asking ? unit : nil)
    }

    var body: some View {
        Button {
            askingAbout = Self.tap(on: unit, split: split)
        } label: {
            Label(unit.splitTitle, systemImage: "person.2.slash")
                .shrinksToFit()
                .frame(minHeight: minHeight)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        // A finger on its way to "Split team" must not take somebody off position.
        .ignoresEarlyTaps(restartingOn: unit.splitTitle)
        .accessibilityLabel(unit.splitSpoken)
        .confirmationDialog(
            "Split \(unit.names)?",
            isPresented: Binding(get: { askingAbout != nil }, set: { if !$0 { askingAbout = nil } }),
            titleVisibility: .visible, presenting: askingAbout
        ) { unit in
            // Not red: that is kept for a late page.
            Button("Split team") { split(unit) }
            Button("Cancel", role: .cancel) {}
        } message: { unit in
            Text(unit.splitWarning ?? "")
        }
    }
}

extension SplitTeamButton {
    /// Splits them, or returns whom to ask about first.
    static func tap(on unit: TeamUnit, split: (TeamUnit) -> Void) -> TeamUnit? {
        guard unit.splitWarning == nil else { return unit }
        split(unit)
        return nil
    }
}

extension TeamUnit {
    fileprivate var names: String { PageTarget.team(self).names }

    /// "Split team · HD off LC2"
    var splitTitle: String {
        switch splitEffect {
        case .offPosition(let position): return "Split team · \(trainee.initials) off \(position ?? "position")"
        case .pageCancelled: return "Split team · cancel \(trainee.initials)'s page"
        case nil: return "Split team"
        }
    }

    var splitSpoken: String {
        switch splitEffect {
        case .offPosition(let position):
            return "Split \(names). \(trainee.initials) goes off \(position ?? "position")."
        case .pageCancelled: return "Split \(names). Cancels \(trainee.initials)'s page."
        case nil: return "Split \(names)"
        }
    }

    /// What has to be confirmed first. Nil if a tap is enough.
    var splitWarning: String? {
        guard splitEffect == .pageCancelled else { return nil }
        return "Page for \(trainee.initials) is cancelled. \(trainee.initials) will be Available."
    }
}
