import SwiftUI

struct SignInScreen: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var pagingVM: PagingViewModel
    @State private var selectedInitials: Set<String> = []
    @State private var attempt = UUID()
    @State private var searchInitials = ""
    @State private var filteredArea: Area? = nil
    let columns = [
        GridItem(.adaptive(minimum: 175))
    ]
    
    private func areaFilter(_ controller: Controller) -> Bool {
        guard let filteredArea = filteredArea else {
            // If filteredArea is nil, include all
            return true
        }
        return controller.areaString == filteredArea.name
    }
    
    private func searchFilter(_ controller: Controller) -> Bool {
        if searchInitials == "" {
            return true
        }
        return controller.initials.contains(searchInitials.uppercased())
    }
    
    private var controllers: [Controller] {
        return pagingVM.notSignedIn
            .filter(searchFilter)
            .filter(areaFilter)
            .sorted(by: { $0.initials < $1.initials })
    }
    
    private var selection: RosterSelection {
        RosterSelection(selectedInitials, in: pagingVM.notSignedIn, visible: controllers)
    }
    private var signInAction: ConsoleAction { .signIn(selection.controllers, attempt: attempt) }

    var body: some View {
        NavigationStack {  // I believe to make it "searchable" it needs to be in a nav stack.  More research needed
            VStack {
                if let facility = pagingVM.facility {
                    if facility.areas.count > 1 {
                        HStack {
                            Picker("Select Area", selection: $filteredArea) {
                                ForEach(facility.areas) { area in
                                    Text("\(area.name)")
                                        .tag(area as Area?)
                                }
                            }
                            .pickerStyle(.segmented)
                            
                            Button("Clear") { filteredArea = nil }
                        } //HStack
                    } // if facility.areas.count > 1
                } // facility = pagingVM.facility
                ScrollView {
                    LazyVGrid(columns: columns, spacing: Spacing.lg) {
                        ForEach(controllers) { controller in
                            SelectableChip(label: controller.initials, selected: selectedInitials.contains(controller.initials))
                                .onTapGesture { selectedInitials.formSymmetricDifference([controller.initials]) }

                        }
                    }  // LazyVGrid
                } // Scrollview

                HStack(spacing: 200) {
                    Button("Cancel", role: .cancel, action: dismissSignInSheet)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    Button(selection.buttonTitle("Sign in"), action: signInControllers)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(pagingVM.isRunning(signInAction) || selection.controllers.isEmpty)
                }
            } // V Stack
            .padding(.top)
            .actionBanners(ownActions: [signInAction]) { dismiss() }
        } // Nav Stack
        .searchable(text: $searchInitials)
        .task {
            await pagingVM.refresh()
        }
    }
    
    func signInControllers() {
        Task {
            if await pagingVM.perform(signInAction) { dismiss() }
        }
    }
    
    func dismissSignInSheet() {
        dismiss()
    }
    
}

#if DEBUG
struct SignInView_Previews: PreviewProvider {
    static var previews: some View {
        SignInScreen()
            .environmentObject(PagingViewModel.preview)
    }
}
#endif
