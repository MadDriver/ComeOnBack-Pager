//
//  SignOutView.swift
//  ComeOnBack
//
//  Created by Calvin Shultz on 7/9/23.
//

import SwiftUI
import OSLog

struct SignOutScreen: View {
    
    enum SignOutFilterOptions: String, CaseIterable, Identifiable {
        case all = "Everybody"
        case onBreak = "On break only"
        var id: Self { self }
    }
    
    enum SignOutSortOptions: String, CaseIterable, Identifiable {
        case alpha = "A to Z"
        case time = "Longest signed in first"
        var id: Self { self }
        
    }
    
    private let logger = Logger(subsystem: Logger.subsystem, category: "SignOutScreen")
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var pagingVM: PagingViewModel
    @State private var selectedInitials: Set<String> = []
    @State private var attempt = UUID()
    /// The board when this opened, or when an attempt was last answered: signing out also drops
    /// a page or a position that someone else may have given meanwhile.
    @State private var openedOn: Facility?
    
    @State var selectedSignOutFilterOption: SignOutFilterOptions = .all
    @State var selectedSignOutSortOption: SignOutSortOptions = .time
    let columns = [
        GridItem(.adaptive(minimum: 175))
    ]

    private func sortedBySignIn(lhs: Controller, rhs: Controller) -> Bool {
        guard let lhsTime = lhs.signInTime, let rhsTime = rhs.signInTime else {
            logger.error("Could not sort controllers without signInTime")
            return false
        }
        return lhsTime < rhsTime
    }
    
    private func sortedByInitials(lhs: Controller, rhs: Controller) -> Bool {
        return lhs.initials < rhs.initials
    }
    
    private var selectedSortingMethod: (Controller, Controller) -> Bool {
        switch selectedSignOutSortOption {
        case .alpha:
            return sortedByInitials
        case .time:
            return sortedBySignIn
        }
    }
    
    var controllers: [Controller] {
        switch selectedSignOutFilterOption {
        case .all:
            return pagingVM.signedIn.sorted(by: selectedSortingMethod)
        case .onBreak:
            return (pagingVM.onBreak + pagingVM.newlySignedIn).sorted(by: selectedSortingMethod)
        }
    }

    private var selection: RosterSelection {
        RosterSelection(selectedInitials, in: pagingVM.signedIn, visible: controllers, opened: openedOn)
    }
    private var signOutAction: ConsoleAction { .signOut(selection.controllers, attempt: attempt) }

    var body: some View {
        VStack {
            Text("Sign out")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Spacing.sm)

            Picker("Who is shown", selection: $selectedSignOutFilterOption) {
                ForEach (SignOutFilterOptions.allCases) { option in
                    Text("\(option.rawValue)")
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            Picker("Order", selection: $selectedSignOutSortOption) {
                ForEach (SignOutSortOptions.allCases) { option in
                    Text("\(option.rawValue)")
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            HStack(spacing: Spacing.xl) {
                Button("Select all") {
                    selectedInitials = Set(controllers.map(\.initials))
                }
                Button("Select none") {
                    selectedInitials = []
                }
            } // HStack
            .buttonStyle(.bordered)
            
            ScrollView {
                // Same adaptive grid as SignInScreen, so both screens lay initials out alike.
                LazyVGrid(columns: columns, spacing: Spacing.lg) {
                    ForEach(controllers) { controller in
                        let signInTime = controller.signInTime?.relative(to: pagingVM.now()) ?? ""
                        Button {
                            selectedInitials.formSymmetricDifference([controller.initials])
                        } label: {
                            SelectableChip(label: "\(controller.initials) · \(signInTime)",
                                           detail: signOutEnds(for: controller),
                                           selected: selectedInitials.contains(controller.initials))
                        }
                        .buttonStyle(.plain)
                    } // forEach
                }
                .padding(.horizontal)
                if controllers.isEmpty {
                    ContentUnavailableFallback(text: "Nobody is signed in.")
                }
            } // ScrollView

            FormButtons(
                cancel: dismissSignOutSheet, title: selection.buttonTitle("Sign out"), action: signOutControllers,
                disabled: pagingVM.isRunning(signOutAction) || selection.controllers.isEmpty
            )
        } // VStack
        .onAppear { openedOn = openedOn ?? pagingVM.facility }
        .actionBanners(ownActions: [signOutAction]) { dismiss() }
    } // Body
    
    /// What ends with the sign-out, as the board has it now: a page, a position, a team.
    /// "Paged 10:20 LC2 · Team with HD"
    private func signOutEnds(for controller: Controller) -> String? {
        let team = pagingVM.team(forInitials: controller.initials).map {
            "Team with \($0.ojti == controller.initials ? $0.trainee : $0.ojti)"
        }
        let ends = [controller.signOutLoses, team].compactMap { $0 }
        return ends.isEmpty ? nil : ends.joined(separator: " · ")
    }

    func dismissSignOutSheet() {
        dismiss()
    }
    
    func signOutControllers() {
        Task {
            if await pagingVM.perform(signOutAction, openedOn: openedOn) { dismiss() } else { openedOn = pagingVM.facility }
        }
    }
}

private extension Controller {
    /// The page or position that ends with the sign-out: "Paged 10:20 LC2".
    var signOutLoses: String? {
        switch status {
        case .PAGED_BACK:
            return ["Paged", beBack?.stringValue, beBack?.forPosition].compactMap { $0 }.joined(separator: " ")
        case .ON_POSITION:
            return ["On position", position].compactMap { $0 }.joined(separator: " ")
        default:
            return nil
        }
    }
}

struct SignOutView_Previews: PreviewProvider {
    static var previews: some View {
        SignOutScreen()
    }
}
