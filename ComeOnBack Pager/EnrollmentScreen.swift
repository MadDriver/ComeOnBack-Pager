//
//  EnrollmentScreen.swift
//  ComeOnBack Pager
//
//  Kiosk enrollment: replaces the old free-text `FacilityPickerScreen`. Tapping
//  "Enroll this iPad" opens the atcauth web-auth sheet (`SessionStore.login()`),
//  where an admin-minted one-time code binds this device to a facility console. On
//  success the app gates through to the board; the facility comes from the token.
//

import SwiftUI

struct EnrollmentScreen: View {
    @EnvironmentObject var sessionStore: SessionStore

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 72))
                .foregroundStyle(.tint)

            Text("ComeOnBack Pager")
                .font(.largeTitle.bold())

            Text("This iPad is signed out. Nobody can be paged from it.")
                .font(.title3)
                .foregroundStyle(Color.quiet)
                .multilineTextAlignment(.center)

            Button(action: enroll) {
                if sessionStore.isLoggingIn {
                    ProgressView()
                        .frame(maxWidth: 320, minHeight: 56)
                } else {
                    Text("Enroll this iPad")
                        .font(.title2.bold())
                        .shrinksToFit()
                        .frame(maxWidth: 320, minHeight: 56)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(sessionStore.isLoggingIn)

            Text("Ask a facility admin for an enrollment code, then enter it on the sign-in page.")
                .font(.callout)
                .foregroundStyle(Color.quiet)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            if let error = sessionStore.loginError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.danger)
                    .bold()
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The whole screen has to fit: there is nothing to scroll to.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func enroll() {
        Task { await sessionStore.login() }
    }
}

struct EnrollmentScreen_Previews: PreviewProvider {
    static var previews: some View {
        EnrollmentScreen().environmentObject(SessionStore())
    }
}
