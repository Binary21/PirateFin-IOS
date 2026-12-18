//
// PirateFin for iOS. Profile sheet (mockup option A): opened from the profile picture at the top right.
// Shows the current profile, the other saved profiles to switch to, Add, Settings and Sign out.
//
// Rules (same as web and Google TV):
// - A profile with a PIN asks for it when you switch TO it (kids profiles don't).
// - A kids profile with a PIN asks for its own PIN before switching AWAY, Settings, Add profile or Sign out.
//

import JellyfinAPI
import SwiftUI

/// One saved profile on this phone, with its PirateFin PIN / kids status once loaded.
struct PFSavedProfile: Identifiable {

    let user: UserState
    let server: ServerState
    var settings: PirateFin.ProfileSettings?

    var id: String { user.id }

    var name: String { user.username }

    var imageSource: ImageSource {
        user.profileImageSource(client: server.client)
    }

    /// Every saved profile except the current one.
    static func others(than currentUserID: String) -> [PFSavedProfile] {
        let servers = StoredValues[.Server.servers]
        return StoredValues[.User.users]
            .filter { $0.id != currentUserID }
            .compactMap { user -> PFSavedProfile? in
                guard let server = servers.first(where: { $0.id == user.serverID }) else { return nil }
                return PFSavedProfile(user: user, server: server, settings: nil)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// What the sheet asks its owner to do once it has closed.
enum PFProfileAction {
    case switchTo(UserState)
    case settings
    case addProfile
    case signOut
}

struct PFProfileSheet: View {

    let session: UserSession
    /// Called after any PINs were accepted; the owner closes the sheet and acts.
    let onAction: (PFProfileAction) -> Void

    @State
    private var current: PirateFin.ProfileSettings?
    @State
    private var others: [PFSavedProfile] = []
    @State
    private var pinRequest: PFPinRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                VStack(alignment: .leading, spacing: 10) {
                    Text("Switch profile")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PFColor.muted)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(others) { profile in
                                profileTile(profile)
                            }
                            addTile
                        }
                    }
                }

                VStack(spacing: 0) {
                    menuRow("Settings") { run(.settings) }
                }
                .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    run(.signOut)
                } label: {
                    Text("Sign out of \(session.user.username)")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(PFColor.danger)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 24)
        }
        .background(PFColor.surface.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task {
            await load()
        }
        .fullScreenCover(item: $pinRequest) { request in
            PFPinView(request: request) {
                pinRequest = nil
            }
        }
    }

    // MARK: - Parts

    private var header: some View {
        HStack(spacing: 14) {
            PFAvatar(
                name: session.user.username,
                source: session.userData.profileImageSource(client: session.client),
                size: 56
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(session.user.username)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    if current?.isKids == true {
                        kidsBadge
                    }
                }
                Text("Watching now")
                    .font(.system(size: 14))
                    .foregroundStyle(PFColor.muted)
            }
        }
    }

    private var kidsBadge: some View {
        Text("Kids")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(PFColor.red, in: RoundedRectangle(cornerRadius: 4))
    }

    private func profileTile(_ profile: PFSavedProfile) -> some View {
        Button {
            select(profile)
        } label: {
            VStack(spacing: 6) {
                PFAvatar(name: profile.name, source: profile.imageSource, size: 64)
                    .overlay(alignment: .bottomTrailing) {
                        if profile.settings?.hasPin == true, profile.settings?.isKids != true {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(PFColor.surface, in: Circle())
                                .offset(x: 6, y: 6)
                        }
                    }
                Text(profile.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if profile.settings?.isKids == true {
                    kidsBadge
                }
            }
            .frame(width: 74)
        }
        .accessibilityLabel(profile.name)
        .accessibilityHint(profile.settings?.hasPin == true ? "Asks for a PIN" : "Switches to this profile")
    }

    private var addTile: some View {
        Button {
            run(.addProfile)
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .foregroundStyle(Color(white: 0.4))
                    .frame(width: 64, height: 64)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(Color(white: 0.75))
                    }
                Text("Add")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(white: 0.75))
            }
            .frame(width: 74)
        }
        .accessibilityLabel("Add profile")
    }

    private func menuRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(white: 0.47))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
    }

    // MARK: - Loading

    private func load() async {
        others = PFSavedProfile.others(than: session.user.id)
        current = try? await session.client.send(PirateFinPaths.profile(userID: session.user.id)).value

        // PIN / kids badges for the other profiles, each read with that profile's own sign-in.
        for index in others.indices {
            let profile = others[index]
            guard let client = profile.user.pfClient() else { continue }
            let settings = try? await client.send(PirateFinPaths.profile(userID: profile.user.id)).value
            if index < others.count, others[index].id == profile.id {
                others[index].settings = settings
            }
        }
    }

    // MARK: - Actions

    private func select(_ profile: PFSavedProfile) {
        let enter = {
            if profile.settings?.hasPin == true, profile.settings?.isKids != true {
                pinRequest = PFPinRequest(
                    name: profile.name,
                    imageSource: profile.imageSource,
                    title: "Enter \(profile.name)'s PIN",
                    subtitle: "to switch to this profile",
                    check: { pin in
                        await PFPinRequest.verify(client: profile.user.pfClient(), userID: profile.user.id, pin: pin)
                    },
                    onUnlocked: {
                        pinRequest = nil
                        onAction(.switchTo(profile.user))
                    }
                )
            } else {
                onAction(.switchTo(profile.user))
            }
        }
        leaveIfAllowed(then: enter)
    }

    private func run(_ action: PFProfileAction) {
        leaveIfAllowed {
            onAction(action)
        }
    }

    /// A kids profile with a PIN must enter it first; everyone else goes straight on.
    private func leaveIfAllowed(then next: @escaping () -> Void) {
        guard current?.isLocked == true else {
            next()
            return
        }
        let client = session.client
        let userID = session.user.id
        let name = session.user.username
        pinRequest = PFPinRequest(
            name: name,
            imageSource: session.userData.profileImageSource(client: client),
            title: "Enter \(name)'s PIN",
            subtitle: "Kids profiles need the PIN to leave",
            check: { pin in
                await PFPinRequest.verify(client: client, userID: userID, pin: pin)
            },
            onUnlocked: {
                pinRequest = nil
                // Let the PIN screen close before showing the next one, if any.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    next()
                }
            }
        )
    }
}
