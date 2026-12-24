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
        case all = "All Controllers"
        case onBreak = "On Break Only"
        var id: Self { self }
    }
    
    enum SignOutSortOptions: String, CaseIterable, Identifiable {
        case alpha = "A-Z"
        case time = "Sign On Time"
        var id: Self { self }
        
    }
    
    private let logger = Logger(subsystem: Logger.subsystem, category: "SignOutScreen")
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var pagingVM: PagingViewModel
    // Initials, not `Controller`s: a poll replaces those, and a changed one would no
    // longer match its selection.
    @State private var selectedInitials: Set<String> = []
    @State private var attempt = UUID()
    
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

    /// Only what is on screen gets signed out; a selection hidden by the filter is left out.
    private var signOutAction: ConsoleAction {
        .signOut(controllers.filter { selectedInitials.contains($0.initials) }, attempt: attempt)
    }

    var body: some View {
        VStack {
            Picker("", selection: $selectedSignOutFilterOption) {
                ForEach (SignOutFilterOptions.allCases) { option in
                    Text("\(option.rawValue)")
                }
            }.pickerStyle(.segmented)
            
            Picker("", selection: $selectedSignOutSortOption) {
                ForEach (SignOutSortOptions.allCases) { option in
                    Text("\(option.rawValue)")
                }
            }.pickerStyle(.segmented)
            
            HStack {
                Spacer()
                Button("Select All") {
                    selectedInitials = Set(controllers.map(\.initials))
                }
                Spacer()
                Button("Select None") {
                    selectedInitials = []
                }
                Spacer()
            } // HStack
            
            ScrollView {
                // Same adaptive grid as SignInScreen, so both screens lay initials out alike.
                LazyVGrid(columns: columns, spacing: Spacing.lg) {
                    ForEach(controllers) { controller in
                        let signInTime = controller.signInTime?.relative() ?? ""
                        SelectableChip(label: "\(controller.initials) — \(signInTime)",
                                       selected: selectedInitials.contains(controller.initials))
                            .onTapGesture { selectedInitials.formSymmetricDifference([controller.initials]) }
                    } // forEach
                }
            } // ScrollView

            HStack(spacing: 200) {
                Button("Cancel", role: .cancel, action: dismissSignOutSheet)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                Button("Sign out", action: signOutControllers)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(pagingVM.isRunning(signOutAction)
                              || controllers.allSatisfy { !selectedInitials.contains($0.initials) })
            } //HStack
        } // VStack
        .failureBanners(ownActions: [signOutAction])
    } // Body
    
    func dismissSignOutSheet() {
        dismiss()
    }
    
    func signOutControllers() {
        Task {
            if await pagingVM.perform(signOutAction) { dismiss() }
        }
    }
}

struct SignOutView_Previews: PreviewProvider {
    static var previews: some View {
        SignOutScreen()
    }
}
