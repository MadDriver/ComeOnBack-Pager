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
    @State private var askingToSignOutThisIPad = false
    @State private var bannersHeight = 0

    init(api: APIClient, now: @escaping () -> Date = Date.init) {
        _pagingVM = StateObject(wrappedValue: PagingViewModel(api: api, now: now))
    }

    /// Whatever can put the board back under a finger that was aimed at something else.
    private var coversShown: [Bool] {
        [signInViewIsActive, signOutViewIsActive, messagesViewIsActive, pairTeamViewIsActive, planViewIsActive,
         changeTheme, askingToSignOutThisIPad]
    }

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
                        HStack(spacing: 0) {
                            // 40/60: the AVAILABLE table no longer stretches to fill its
                            // side, so the left column can afford wider, readable rows.
                            OnPositionView(items: pagingVM.onPositionItems)
                                .frame(width: geometry.size.width * 0.4)
                            Divider()
                            AvailableView()
                                .frame(maxWidth: .infinity)
                        } // HStack
                    } // GeoReader
                    // One tap on a row moves someone off position, so the rows wait half a
                    // second after a banner has moved them or a form above them has closed.
                    .ignoresEarlyTaps(restartingOn: [bannersHeight] + coversShown.map { $0 ? 1 : 0 })
                }
            } // VStack
            .toolbar(.hidden, for: .navigationBar)
        } // NavStack
        .preferredColorScheme(userTheme.colorScheme)
        .fullScreenCover(isPresented: $signInViewIsActive) {
            SignInScreen()
        }
        .fullScreenCover(isPresented: $signOutViewIsActive) {
            SignOutScreen()
        }
        .fullScreenCover(isPresented: $messagesViewIsActive) {
            MessagesView()
        }
        .fullScreenCover(isPresented: $pairTeamViewIsActive) {
            PairTeamView()
        }
        .fullScreenCover(isPresented: $planViewIsActive) {
            PlanView()
        }
        .sheet(isPresented: $changeTheme) {
            ThemeChangerScreen(screenBrightness: $screenBrightness)
                .presentationDetents([.medium, .large])
        }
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
            .buttonStyle(.borderedProminent)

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
