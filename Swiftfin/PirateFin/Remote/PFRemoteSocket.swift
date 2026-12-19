//
// PirateFin for iOS. The phone remote's own WebSocket to the server (/socket), for the relay's messages (server
// RemoteRelay): following a TV, typing, keys, private listening and clock checks. Swiftfin's own socket can't send or
// decode these. Reconnects by itself and repeats what it was doing (following, listening) after a reconnect.
//

import Foundation

@MainActor
final class PFRemoteSocket {

    enum Incoming {
        case input(PFRemoteInput)
        case listeners(PFRemoteListeners)
        case sync(PFListenSync)
        case pong(PFTimePong)
    }

    var onMessage: ((Incoming) -> Void)?
    var onConnected: ((Bool) -> Void)?

    private let url: URL?
    private var task: URLSessionWebSocketTask?
    private var keepAlive: Task<Void, Never>?
    private var wanted = false
    private var retryDelay: Double = 1
    private(set) var isConnected = false

    /// Sent again after every reconnect: the TV followed and listened to.
    private var watchedSession: String?
    private var listeningSession: String?

    init(serverURL: URL, accessToken: String, deviceID: String) {
        var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false)
        components?.scheme = serverURL.scheme == "https" ? "wss" : "ws"
        let base = components?.path.hasSuffix("/") == true ? String(components!.path.dropLast()) : components?.path ?? ""
        components?.path = base + "/socket"
        components?.queryItems = [
            URLQueryItem(name: "api_key", value: accessToken),
            URLQueryItem(name: "deviceId", value: deviceID),
        ]
        url = components?.url
    }

    func start() {
        guard !wanted else { return }
        wanted = true
        connect()
    }

    func stop() {
        wanted = false
        keepAlive?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        setConnected(false)
    }

    // MARK: Sending

    func watch(sessionID: String?) {
        watchedSession = sessionID
        let value: Any = sessionID ?? NSNull()
        send("PirateFinRemoteWatch", ["SessionId": value])
    }

    func press(_ key: PFRemoteKey, sessionID: String) {
        send("PirateFinRemoteDo", ["SessionId": sessionID, "Action": key.rawValue])
    }

    func setText(_ text: String, sessionID: String) {
        send("PirateFinRemoteSetText", ["SessionId": sessionID, "Text": text])
    }

    func listen(sessionID: String?) {
        if let old = listeningSession, old != sessionID {
            send("PirateFinListenStop", ["SessionId": old])
        }
        listeningSession = sessionID
        if let sessionID {
            send("PirateFinListenStart", ["SessionId": sessionID])
        }
    }

    func ping() {
        send("PirateFinTimePing", ["ClientTimeMs": Int64(Date().timeIntervalSince1970 * 1000)])
    }

    private func send(_ type: String, _ data: [String: Any]? = nil) {
        guard let task, isConnected else { return }
        var message: [String: Any] = ["MessageType": type]
        if let data {
            message["Data"] = data
        }
        // JSONSerialization throws an Objective-C exception (which `try?` can't catch) for anything it can't write:
        // check first, so a bad value drops the message instead of the app.
        guard JSONSerialization.isValidJSONObject(message),
              let json = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: json, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    // MARK: Connection

    private func connect() {
        guard wanted, task == nil, let url else { return }
        let task = URLSession.shared.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive(on: task)
        // The first message going through means the server accepted the connection.
        task.sendPing { [weak self] error in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                if error == nil { self.opened() } else { self.dropped(task) }
            }
        }
    }

    private func opened() {
        retryDelay = 1
        setConnected(true)
        if let watchedSession { send("PirateFinRemoteWatch", ["SessionId": watchedSession]) }
        if let listeningSession { send("PirateFinListenStart", ["SessionId": listeningSession]) }
        keepAlive?.cancel()
        keepAlive = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.send("KeepAlive")
            }
        }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                switch result {
                case let .success(message):
                    if case let .string(text) = message { self.handle(text) }
                    self.receive(on: task)
                case .failure:
                    self.dropped(task)
                }
            }
        }
    }

    private func dropped(_ task: URLSessionWebSocketTask) {
        guard self.task === task else { return }
        self.task = nil
        keepAlive?.cancel()
        setConnected(false)
        guard wanted else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 30)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            self?.connect()
        }
    }

    private func setConnected(_ connected: Bool) {
        guard isConnected != connected else { return }
        isConnected = connected
        onConnected?(connected)
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["MessageType"] as? String,
              // Only object payloads are ours; others (ForceKeepAlive's bare number) would throw an exception below.
              let payload = object["Data"] as? [String: Any],
              JSONSerialization.isValidJSONObject(payload),
              let payloadData = try? JSONSerialization.data(withJSONObject: payload)
        else { return }
        let decoder = JSONDecoder()
        switch type {
        case "PirateFinRemoteInput":
            if let value = try? decoder.decode(PFRemoteInput.self, from: payloadData) { onMessage?(.input(value)) }
        case "PirateFinListeners":
            if let value = try? decoder.decode(PFRemoteListeners.self, from: payloadData) { onMessage?(.listeners(value)) }
        case "PirateFinListenSync":
            if let value = try? decoder.decode(PFListenSync.self, from: payloadData) { onMessage?(.sync(value)) }
        case "PirateFinTimePong":
            if let value = try? decoder.decode(PFTimePong.self, from: payloadData) { onMessage?(.pong(value)) }
        default:
            break
        }
    }
}
