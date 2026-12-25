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
                            Picker("Area", selection: $filteredArea) {
                                ForEach(facility.areas) { area in
                                    Text("\(area.name)")
                                        .tag(area as Area?)
                                }
                            }
                            .pickerStyle(.segmented)
                            
                            Button("All areas") { filteredArea = nil }
                        } //HStack
                        .padding(.horizontal)
                    } // if facility.areas.count > 1
                } // facility = pagingVM.facility
                ScrollView {
                    LazyVGrid(columns: columns, spacing: Spacing.lg) {
                        ForEach(controllers) { controller in
                            Button {
                                selectedInitials.formSymmetricDifference([controller.initials])
                            } label: {
                                SelectableChip(label: controller.initials, detail: controller.name,
                                               selected: selectedInitials.contains(controller.initials))
                            }
                            .buttonStyle(.plain)

                        }
                    }  // LazyVGrid
                    .padding(.horizontal)
                    if controllers.isEmpty {
                        ContentUnavailableFallback(
                            text: pagingVM.notSignedIn.isEmpty ? "Everybody is signed in." : "Nobody matches."
                        )
                    }
                } // Scrollview

                FormButtons(
                    cancel: dismissSignInSheet, title: selection.buttonTitle("Sign in"), action: signInControllers,
                    disabled: pagingVM.isRunning(signInAction) || selection.controllers.isEmpty
                )
            } // V Stack
            .padding(.top)
            .actionBanners(ownActions: [signInAction]) { dismiss() }
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
        } // Nav Stack
        .searchable(text: $searchInitials, prompt: "Initials")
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

/// Cancel and the main button of a roster screen: the main one on the right, well apart, and
/// below each other when the text is too large for one row.
struct FormButtons: View {
    let cancel: () -> Void
    let title: String
    let action: () -> Void
    let disabled: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xl * 4) { cancelButton; mainButton }
            VStack(spacing: Spacing.lg) { mainButton; cancelButton }
        }
        .padding(.horizontal)
        .padding(.bottom, Spacing.sm)
    }

    private var cancelButton: some View {
        Button(role: .cancel, action: cancel) {
            Text("Cancel").frame(minWidth: 120, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var mainButton: some View {
        Button(action: action) {
            Text(title).font(.headline).frame(minWidth: 200, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(disabled)
    }
}
