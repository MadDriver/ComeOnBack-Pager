//
//  HomeScreen.swift
//  ComeOnBack Pager
//
//  Created by Calvin Shultz on 3/9/23.
//

import SwiftUI
import OSLog

class DisplaySettings: ObservableObject {
    /// 24 hours, as on every other screen. A tap on the clock still switches it.
    @Published var useMilitaryTime = true
}

struct HomeScreen: View {
    private let logger = Logger(subsystem: Logger.subsystem, category: "Home View")
    @EnvironmentObject var sessionStore: SessionStore
    @StateObject private var pagingVM: PagingViewModel
    @StateObject private var displaySettings = DisplaySettings()

    @AppStorage("user_theme") private var userTheme: Theme = .dark

    @State private var signInViewIsActive = false
    @State private var signOutViewIsActive = false
    @State private var messagesViewIsActive = false
    @State private var pairTeamViewIsActive = false
    @State private var planViewIsActive = false
    @State private var changeTheme = false
    @State private var screenBrightness = 1.0
    @State private var askingToSignOutThisIPad: Bool
    @State private var bannersHeight = 0
    /// Counts the forms that have gone from over the board.
    @State private var formsClosed = 0
    @Environment(\.dynamicTypeSize) private var textSize

    /// `askingToSignOut` opens with the question a tap on "Sign this iPad out…" raises.
    init(api: APIClient, now: @escaping () -> Date = Date.init, askingToSignOut: Bool = false) {
        self.init(viewModel: PagingViewModel(api: api, now: now), askingToSignOut: askingToSignOut)
    }

    init(viewModel: @autoclosure @escaping () -> PagingViewModel, askingToSignOut: Bool = false) {
        _pagingVM = StateObject(wrappedValue: viewModel())
        _askingToSignOutThisIPad = State(initialValue: askingToSignOut)
    }

    /// Whatever says where the rows are and when they came back into reach: one tap on a row
    /// takes someone off position, so a tap aimed at something that was there a moment ago
    /// must not count. The banners' height, because they push the rows down. The order of
    /// the rows, because a refresh can put another row under the finger. The forms, when
    /// they begin to close and again when they are gone. The Undo notices, because they lie
    /// over rows.
    private var underAFinger: [String] {
        let covers = [signInViewIsActive, signOutViewIsActive, messagesViewIsActive, pairTeamViewIsActive,
                      planViewIsActive, changeTheme, askingToSignOutThisIPad]
        return ["\(bannersHeight)", "\(formsClosed)"] + covers.map { $0 ? "open" : "closed" }
            + pagingVM.undoOffers.map(\.id.uuidString) + pagingVM.boardOrder
    }

    private func formClosed() { formsClosed += 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topBar
                Divider()
                ActionBanners(showsPlanPrompts: true).reportingHeight(to: $bannersHeight)
                if pagingVM.facility == nil {
                    BoardNotThereYet(noAnswer: pagingVM.errorMessage != nil)
                } else {
                    GeometryReader { geometry in
                        // One step larger on the 13 inch iPad, while everyone still fits.
                        let larger = BoardFit.showsLarger(
                            width: geometry.size.width, height: geometry.size.height,
                            onPosition: pagingVM.onPositionItems.count, available: pagingVM.availableItems.count
                        )
                        HStack(spacing: 0) {
                            // 40/60: the AVAILABLE table no longer stretches to fill its
                            // side, so the left column can afford wider, readable rows.
                            OnPositionView(items: pagingVM.onPositionItems)
                                .frame(width: geometry.size.width * 0.4)
                            Divider()
                            AvailableView()
                                .frame(maxWidth: .infinity)
                        } // HStack
                        .environment(\.boardScale, BoardSize.scale(larger: larger))
                        .dynamicTypeSize(BoardSize.textSize(textSize, larger: larger))
                    } // GeoReader
                    .ignoresEarlyTaps(restartingOn: underAFinger)
                    .overlay(alignment: .bottom) { UndoNotices() }
                }
            } // VStack
            .toolbar(.hidden, for: .navigationBar)
        } // NavStack
        .preferredColorScheme(userTheme.colorScheme)
        .fullScreenCover(isPresented: $signInViewIsActive, onDismiss: formClosed) {
            SignInScreen()
        }
        .fullScreenCover(isPresented: $signOutViewIsActive, onDismiss: formClosed) {
            SignOutScreen()
        }
        .fullScreenCover(isPresented: $messagesViewIsActive, onDismiss: formClosed) {
            MessagesView()
        }
        .fullScreenCover(isPresented: $pairTeamViewIsActive, onDismiss: formClosed) {
            PairTeamView()
        }
        .fullScreenCover(isPresented: $planViewIsActive, onDismiss: formClosed) {
            PlanView()
        }
        .sheet(isPresented: $changeTheme, onDismiss: formClosed) {
            ThemeChangerScreen(screenBrightness: $screenBrightness)
                .presentationDetents([.medium, .large])
        }
        .environment(\.formClosed, formClosed)
        .environmentObject(pagingVM)
        .environmentObject(displaySettings)
        .task {
            // Single ~4s ETag-conditional poll of the whole board; auto-cancelled when
            // this screen is torn down (logout / revoke).
            await pagingVM.poll()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await pagingVM.refresh() } // the poll may still be sleeping
        }
        .refreshable {
            await pagingVM.refresh()
        }
        .confirmationDialog(
            "Sign this iPad out?", isPresented: $askingToSignOutThisIPad, titleVisibility: .visible
        ) {
            Button("Sign this iPad out", role: .destructive) {
                Task { await sessionStore.logout() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nobody can be paged from it until an admin enrolls it again with a new code.")
        }
        .onChange(of: screenBrightness) { newValue in
            UIScreen.main.brightness = CGFloat(newValue)
        }
    } // body

    /// The console top bar: board identity + clock on the leading edge, the three peer
    /// actions and the sign in/out controls trailing, and an overflow menu for
    /// appearance + the destructive device re-enroll (P1, P8, P11).
    private var topBar: some View {
        HStack(spacing: Spacing.md) {
            if let name = pagingVM.facility?.name, !name.isEmpty {
                Text(name)
                    .font(.headline)
                    .foregroundStyle(Color.quiet)
                    .accessibilityAddTraits(.isHeader)
            }
            HeaderView(clock: pagingVM.now)
                .layoutPriority(1) // the buttons shrink before the clock does

            Spacer()

            Button { messagesViewIsActive = true } label: {
                Label("Messages", systemImage: "message")
            }
            .buttonStyle(.bordered)
            Button { pairTeamViewIsActive = true } label: {
                Label("Teams", systemImage: "person.2")
            }
            .buttonStyle(.bordered)
            Button { planViewIsActive = true } label: {
                Label("Plan", systemImage: "calendar.badge.clock")
            }
            .buttonStyle(.bordered)

            Divider().frame(height: 28)

            Button { signOutViewIsActive = true } label: {
                Label("Sign out", systemImage: "arrow.right.square")
            }
            .buttonStyle(.bordered)
            Button { signInViewIsActive = true } label: {
                Label("Sign in", systemImage: "person.badge.plus")
            }
            .buttonStyle(.main)

            Menu {
                Button { changeTheme = true } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                Divider()
                Button(role: .destructive) {
                    askingToSignOutThisIPad = true
                } label: {
                    Label("Sign this iPad out…", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2)
            }
            .accessibilityLabel("More")
        }
        // Everything here has to share one line, so past this size it would be cut off.
        .shrinksToFit()
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
    }
}

/// In place of the two lists until the first board has arrived. Still, not a spinner: an
/// empty list would say that nobody is there.
private struct BoardNotThereYet: View {
    let noAnswer: Bool

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: noAnswer ? "wifi.exclamationmark" : "arrow.triangle.2.circlepath")
                .font(.largeTitle)
                .foregroundColor(noAnswer ? .pendingOrange : .quiet)
                .accessibilityHidden(true)
            Text(noAnswer ? "No answer from the server yet" : "Loading the board")
                .font(.title2.weight(.semibold))
            Text(noAnswer ? "Nobody can be paged from this iPad until the board is here. Trying again."
                          : "This takes a moment.")
                .font(.body)
                .foregroundStyle(Color.quiet)
                .multilineTextAlignment(.center)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
