//
// PirateFin: the Remote Access switch in Settings, for admin accounts only.
//
// Away from home it's a kill switch: admins can turn remote access off but not on (the server only lets an admin turn
// it on from the home network). Non-admins never see the section; the server answers 403 for them.
//

import FactoryKit
import Get
import JellyfinAPI
import SwiftUI

struct PFRemoteAccessSwitch: Decodable, Sendable {

    var enabled = false
    var configured = false
    var canTurnOn = false
    var publicUrl = ""

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        enabled = values.pfValue("Enabled") ?? false
        configured = values.pfValue("Configured") ?? false
        canTurnOn = values.pfValue("CanTurnOn") ?? false
        publicUrl = values.pfValue("PublicUrl") ?? ""
    }
}

@MainActor
final class PFRemoteAccessModel: ObservableObject {

    @Published
    private(set) var state: PFRemoteAccessSwitch?
    @Published
    private(set) var isSaving = false
    @Published
    var error: String?

    private let client: JellyfinClient

    init(client: JellyfinClient) {
        self.client = client
    }

    func load() async {
        do {
            state = try await client.send(Request<PFRemoteAccessSwitch>(path: "/PirateFin/RemoteAccess/Switch", method: "GET")).value
        } catch {
            // Not an admin account (403), or an older server: no section.
            state = nil
        }
    }

    func set(_ enabled: Bool) async {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await client.send(Request<Void>(
                path: "/PirateFin/RemoteAccess/Switch",
                method: "POST",
                query: [("enabled", enabled ? "true" : "false")]
            ))
            state?.enabled = enabled
        } catch let APIError.unacceptableStatusCode(code) where code == 403 {
            error = enabled ? "Remote access can only be turned on from your home network." : "Only admin accounts can do this."
        } catch let APIError.unacceptableStatusCode(code) where code == 400 {
            error = "Set up remote access in the dashboard first."
        } catch {
            // Turning it off from away from home cuts this phone off before the answer arrives.
            if !enabled {
                state?.enabled = false
            } else {
                self.error = error.localizedDescription
            }
        }
        await load()
    }
}

struct PFRemoteAccessSection: View {

    @StateObject
    private var model: PFRemoteAccessModel

    @State
    private var confirmingOff = false

    init(client: JellyfinClient) {
        _model = StateObject(wrappedValue: PFRemoteAccessModel(client: client))
    }

    var body: some View {
        Group {
            if let state = model.state {
                Section {
                    Toggle(isOn: Binding(
                        get: { state.enabled },
                        set: { on in
                            if on {
                                Task { await model.set(true) }
                            } else {
                                confirmingOff = true
                            }
                        }
                    )) {
                        Label("Remote access", systemImage: "globe")
                    }
                    .tint(PFColor.red)
                    .disabled(model.isSaving || (!state.enabled && (!state.canTurnOn || !state.configured)))
                } header: {
                    Text("Remote access")
                } footer: {
                    Text(footer(state))
                }
            }
        }
        .task { await model.load() }
        .confirmationDialog("Turn off remote access?", isPresented: $confirmingOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                Task { await model.set(false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everyone using PirateFin away from home is disconnected, including this phone if you're away. It can only be turned back on from your home network.")
        }
        .alert("Remote access", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
    }

    private func footer(_ state: PFRemoteAccessSwitch) -> String {
        if state.enabled {
            return "PirateFin is reachable at \(state.publicUrl). Turning it off disconnects everyone away from home."
        }
        if !state.configured {
            return "Off. Set up your DuckDNS name in the dashboard first."
        }
        return state.canTurnOn
            ? "Off. PirateFin can only be reached on your home network."
            : "Off. Turn it back on from your home network."
    }
}
