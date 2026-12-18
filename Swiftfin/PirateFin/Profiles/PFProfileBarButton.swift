//
// PirateFin for iOS. The profile picture at the top right: opens PFProfileSheet and carries out what was picked.
//

import FactoryKit
import JellyfinAPI
import SwiftUI

struct PFProfileBarButton: View {

    @Injected(\.userSessionManager)
    private var userSessionManager

    let userSession: UserSession
    /// Settings and Add profile are routed by the owner (it has the router).
    let route: (PFProfileAction) -> Void

    @State
    private var isPresented = false
    @State
    private var pending: PFProfileAction?

    var body: some View {
        Button {
            isPresented = true
        } label: {
            PFAvatar(
                name: userSession.user.username,
                source: userSession.userData.profileImageSource(client: userSession.client),
                size: 30
            )
        }
        .accessibilityLabel("Profiles and settings")
        .sheet(isPresented: $isPresented, onDismiss: performPending) {
            PFProfileSheet(session: userSession) { action in
                pending = action
                isPresented = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func performPending() {
        guard let action = pending else { return }
        pending = nil

        switch action {
        case let .switchTo(user):
            Task { @MainActor in
                do {
                    try await userSessionManager.signIn(userID: user.id)
                } catch {
                    // The saved sign-in may have expired; Swiftfin then shows its sign-in screen.
                }
            }
        case .signOut:
            Task { @MainActor in
                await userSessionManager.signOut(reason: .explicit)
            }
        case .settings, .addProfile:
            route(action)
        }
    }
}
