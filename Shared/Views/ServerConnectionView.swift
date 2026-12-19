//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import SwiftUI

struct ServerConnectionView: View {

    @Default(.Experimental.serverConnectionAutoSwitch)
    private var isAutoSwitchFeatureEnabled

    @ObservedObject
    var viewModel: ServerConnectionViewModel

    @Router
    private var router

    @State
    private var editMode: EditMode = .inactive

    private var isEditing: Bool {
        editMode.isEditing
    }

    @ContentBuilder
    private func serverConnectionRow(_ connection: ServerConnection) -> some View {
        Button {
            guard !isEditing else { return }

            router.route(to: .editServerConnection(viewModel: viewModel, connection: connection))
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(connection.displayTitle)

                    Text(connection.url.absoluteString)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if connection.interface == .wifi {
                        Text(connection.wifiSSIDs.first ?? L10n.anyWifiNetwork)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if viewModel.activeConnection?.id == connection.id {
                    Image(systemName: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if !isEditing {
                    Image(systemName: "chevron.right")
                        .font(.body)
                        .fontWeight(.regular)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .foregroundStyle(.primary, .secondary)
    }

    @ContentBuilder
    var body: some View {
        Form(systemImage: "network") {
            if isAutoSwitchFeatureEnabled {
                Section {
                    Toggle("Use backup addresses automatically", isOn: $viewModel.isAutoSwitchEnabled)

                    if viewModel.isAutoSwitchEnabled {
                        Button {
                            Task {
                                await viewModel.evaluateAutoSwitchConnection()
                            }
                        } label: {
                            HStack {
                                Text(L10n.evaluate)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                if viewModel.isEvaluatingAutoSwitchConnection {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(viewModel.isEvaluatingAutoSwitchConnection)
                    }
                } footer: {
                    Text("Each time PirateFin opens (or the network changes) it tries the addresses below from the top, and uses the first one that answers. Put your home address first and the outside one (e.g. your DuckDNS address) below it.")
                }
                .disabled(isEditing)
            }

            Section {
                ForEach(viewModel.connections) { connection in
                    serverConnectionRow(connection)
                }
                .onMove(perform: viewModel.moveConnections)

                Button("Add address") {
                    router.route(
                        to: .editServerConnection(
                            viewModel: viewModel,
                            connection: viewModel.newConnection()
                        )
                    )
                }
                .disabled(isEditing)
            } header: {
                Text("Server addresses")
            } footer: {
                Text("Tap Edit to drag them into order: the top one is the primary, the rest are backups.")
            }
        }
        .environment(\.editMode, $editMode)
        .animation(.linear(duration: 0.1), value: isEditing)
        .animation(.linear(duration: 0.1), value: viewModel.connections)
        .animation(.linear(duration: 0.1), value: viewModel.isAutoSwitchEnabled)
        .navigationTitle("Server addresses")
        .topBarTrailing {
            if viewModel.connections.count > 1 {
                Button(isEditing ? L10n.done : L10n.edit) {
                    editMode = isEditing ? .inactive : .active
                }
                #if os(iOS)
                .backport
                    .buttonStyle(.glass)
                    .controlSize(.small)
                #endif
            }
        }
    }
}
