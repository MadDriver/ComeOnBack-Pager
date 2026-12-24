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
                        let signInTime = controller.signInTime?.relative(to: pagingVM.now()) ?? ""
                        SelectableChip(label: "\(controller.initials) — \(signInTime)",
                                       detail: controller.signOutLoses,
                                       selected: selectedInitials.contains(controller.initials))
                            .onTapGesture { selectedInitials.formSymmetricDifference([controller.initials]) }
                    } // forEach
                }
            } // ScrollView

            HStack(spacing: 200) {
                Button("Cancel", role: .cancel, action: dismissSignOutSheet)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                Button(selection.buttonTitle("Sign out"), action: signOutControllers)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(pagingVM.isRunning(signOutAction) || selection.controllers.isEmpty)
            } //HStack
        } // VStack
        .onAppear { openedOn = openedOn ?? pagingVM.facility }
        .actionBanners(ownActions: [signOutAction]) { dismiss() }
    } // Body
    
    func dismissSignOutSheet() {
        dismiss()
    }
    
    func signOutControllers() {
        Task {
            if await pagingVM.perform(signOutAction) { dismiss() } else { openedOn = pagingVM.facility }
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
