//
// PirateFin for iOS. The Remote tab's state: the TVs this profile can control, the chosen one and what it plays, the
// TV's focused text box, and private listening. Keys, typing and listening go over PFRemoteSocket; playback commands
// (play / pause, seek, next, tracks, stop) are Jellyfin's own session commands.
//

import Foundation
import Get
import JellyfinAPI
import SwiftUI
import UIKit

@MainActor
final class PFRemoteModel: ObservableObject {

    @Published
    private(set) var tvs: [PFRemoteTV]?
    @Published
    private(set) var selectedID: String?
    @Published
    private(set) var session: PFRemoteSession?
    /// When the session was read, to move the position along between reads.
    @Published
    private(set) var sessionReadAt = Date()
    @Published
    private(set) var input: PFRemoteInput?
    @Published
    private(set) var listeners: PFRemoteListeners?
    @Published
    private(set) var connected = false
    @Published
    private(set) var listener: PFPrivateListener?
    @Published
    var swipePad: Bool {
        didSet { UserDefaults.standard.set(swipePad, forKey: Self.swipeKey) }
    }

    let api: PFHomeAPI
    private let socket: PFRemoteSocket
    private let deviceID: String
    private var polling: Task<Void, Never>?
    private var pinging: Task<Void, Never>?
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    private static let swipeKey = "pf.remote.swipePad"
    private static let tvKey = "pf.remote.tvDeviceId"

    var selected: PFRemoteTV? {
        tvs?.first { $0.deviceId == selectedID }
    }

    var isListening: Bool { listener != nil }

    init(userSession: UserSession) {
        let client = userSession.client
        api = PFHomeAPI(client: client, userID: userSession.user.id, accessToken: userSession.user.accessToken)
        deviceID = client.configuration.deviceID
        socket = PFRemoteSocket(serverURL: client.configuration.url, accessToken: userSession.user.accessToken, deviceID: deviceID)
        swipePad = UserDefaults.standard.bool(forKey: Self.swipeKey)
        selectedID = UserDefaults.standard.string(forKey: Self.tvKey)

        socket.onConnected = { [weak self] connected in self?.connected = connected }
        socket.onMessage = { [weak self] message in self?.handle(message) }
    }

    // MARK: Showing

    /// The tab is on screen: keep the TV list and what's playing fresh.
    func appeared() {
        socket.start()
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// The tab is off screen: stop reading; the socket stays only while listening.
    func disappeared() {
        polling?.cancel()
        polling = nil
        if !isListening {
            socket.stop()
            connected = false
        }
    }

    func refresh() async {
        let found: [PFRemoteTV]? = try? await api.client.send(Request<[PFRemoteTV]>(path: "/PirateFin/Remote/Tvs", method: "GET")).value
        guard let found else { return }
        tvs = found

        // The last TV used, else the only one.
        if selected == nil {
            let pick = found.first { $0.deviceId == UserDefaults.standard.string(forKey: Self.tvKey) } ?? (found.count == 1 ? found.first : nil)
            if let pick { choose(pick) }
        }
        if let selected {
            if socket.isConnected, input?.sessionId != selected.sessionId { socket.watch(sessionID: selected.sessionId) }
            let sessions: [PFRemoteSession]? = try? await api.client.send(Request<[PFRemoteSession]>(
                path: "/Sessions",
                method: "GET",
                query: [("deviceId", selected.deviceId)]
            )).value
            // A device can have more than one session (an older one left over): take the one playing.
            let jellyfin = sessions?.first { $0.nowPlaying != nil } ?? sessions?.first
            if jellyfin?.nowPlaying == nil, let youTube = selected.nowPlaying, youTube.kind == "YouTube" {
                // A YouTube video: not a Jellyfin item, so the TV reports it to the server itself.
                session = PFRemoteSession(youTube: youTube, sessionID: jellyfin?.id ?? selected.sessionId)
            } else {
                session = jellyfin
            }
            sessionReadAt = Date()
        } else {
            session = nil
        }
    }

    func choose(_ tv: PFRemoteTV) {
        guard tv.deviceId != selectedID else { return }
        if isListening { stopListening() }
        selectedID = tv.deviceId
        UserDefaults.standard.set(tv.deviceId, forKey: Self.tvKey)
        session = nil
        input = nil
        listeners = nil
        socket.watch(sessionID: tv.sessionId)
        Task { await refresh() }
    }

    // MARK: Keys

    func press(_ key: PFRemoteKey) {
        guard let selected else { return }
        haptics.impactOccurred()
        socket.press(key, sessionID: selected.sessionId)
    }

    // MARK: Typing

    func type(_ text: String) {
        guard let selected else { return }
        socket.setText(text, sessionID: selected.sessionId)
    }

    // MARK: Playback (Jellyfin session commands)

    func playstate(_ command: String, seekTicks: Int64? = nil) {
        guard let selected else { return }
        haptics.impactOccurred()
        var query: [(String, String?)] = []
        if let seekTicks { query.append(("seekPositionTicks", "\(seekTicks)")) }
        let request = Request<Void>(path: "/Sessions/\(session?.id ?? selected.sessionId)/Playing/\(command)", method: "POST", query: query)
        Task {
            _ = try? await api.client.send(request)
            try? await Task.sleep(for: .milliseconds(400))
            await refresh()
        }
    }

    /// Back or forward by [seconds] from where the TV is now.
    func jump(_ seconds: Double) {
        let now = Double(currentPositionTicks()) / 10_000_000
        playstate("Seek", seekTicks: Int64(max(0, now + seconds) * 10_000_000))
    }

    func setStream(_ type: String, index: Int) {
        guard let selected else { return }
        let name = type == "Audio" ? "SetAudioStreamIndex" : "SetSubtitleStreamIndex"
        let request = Request<Void>(
            path: "/Sessions/\(session?.id ?? selected.sessionId)/Command",
            method: "POST",
            body: PFGeneralCommand(name: name, arguments: ["Index": "\(index)"])
        )
        Task {
            _ = try? await api.client.send(request)
            try? await Task.sleep(for: .milliseconds(600))
            await refresh()
        }
    }

    /// Where the TV is now: the last read position moved along while it plays.
    func currentPositionTicks(at date: Date = Date()) -> Int64 {
        guard let session else { return 0 }
        guard !session.isPaused, session.nowPlaying != nil else { return session.positionTicks }
        let elapsed = date.timeIntervalSince(sessionReadAt)
        let runTime = session.nowPlaying?.runTimeTicks ?? .max
        return min(session.positionTicks + Int64(elapsed * 10_000_000), runTime)
    }

    // MARK: Private listening

    func startListening() {
        guard let selected, listener == nil else { return }
        let listener = PFPrivateListener(api: api, deviceID: deviceID)
        self.listener = listener
        listener.start()
        socket.listen(sessionID: selected.sessionId)
        pinging?.cancel()
        pinging = Task { [weak self] in
            // Quick checks first to line the clocks up, then now and then.
            for round in 0 ..< 1_000_000 {
                self?.socket.ping()
                try? await Task.sleep(for: .seconds(round < 6 ? 0.5 : 10))
                if Task.isCancelled { break }
            }
        }
    }

    func stopListening() {
        pinging?.cancel()
        pinging = nil
        socket.listen(sessionID: nil)
        listener?.stop()
        listener = nil
        if polling == nil { socket.stop() }
    }

    // MARK: Socket

    private func handle(_ message: PFRemoteSocket.Incoming) {
        // The server sends only the followed TV's messages; their session id can be the TV's other session.
        switch message {
        case let .input(value):
            input = value
        case let .listeners(value):
            listeners = value
        case let .sync(value):
            listener?.received(value)
        case let .pong(value):
            listener?.pong(value)
        }
    }
}

private struct PFGeneralCommand: Encodable, Sendable {

    let name: String
    let arguments: [String: String]

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case arguments = "Arguments"
    }
}
