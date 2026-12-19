//
// PirateFin for iOS. Private listening: the TV keeps the picture, this phone plays the sound in sync.
//
// The TV sends its position about once a second through the server, which stamps each with its clock. The phone lines
// its clock up with the server's (ping / pong, keeping the quickest answer), works out where the TV is now, and keeps
// its own player there: a big gap is a seek, a small one is closed by playing up to 5% faster or slower. The sync
// slider moves the phone's sound earlier or later by up to half a second; headphone delay (Bluetooth) is allowed for.
//

import AVFoundation
import Foundation

@MainActor
final class PFPrivateListener: ObservableObject {

    enum State: Equatable {
        case starting
        case playing
        case waiting(String)
    }

    @Published
    private(set) var state: State = .starting
    @Published
    var nudgeMs: Double {
        didSet { UserDefaults.standard.set(nudgeMs, forKey: Self.nudgeKey) }
    }

    private static let nudgeKey = "pf.remote.listenNudgeMs"

    private let api: PFHomeAPI
    private let deviceID: String
    private let player = AVPlayer()
    private let playSessionID = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private var loop: Task<Void, Never>?

    private var latest: PFListenSync?
    private var latestArrivedAt = Date.distantPast
    private var loadedKey: String?
    private var clockOffsetMs: Double = 0
    private var bestRoundTripMs = Double.infinity
    private var lastSeekAt = Date.distantPast

    init(api: PFHomeAPI, deviceID: String) {
        self.api = api
        self.deviceID = deviceID
        self.nudgeMs = UserDefaults.standard.double(forKey: Self.nudgeKey)
        player.automaticallyWaitsToMinimizeStalling = true
    }

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        state = .starting
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.correct()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadedKey = nil
        latest = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: From the socket

    func received(_ sync: PFListenSync) {
        latest = sync
        latestArrivedAt = Date()
        if sync.stopped {
            player.pause()
            state = .waiting("Nothing is playing on the TV")
            return
        }
        let key = "\(sync.itemId)|\(sync.mediaSourceId ?? "")|\(sync.audioStreamIndex ?? -1)"
        if key != loadedKey {
            load(sync, key: key)
        }
    }

    func pong(_ pong: PFTimePong) {
        let now = Date().timeIntervalSince1970 * 1000
        let roundTrip = now - Double(pong.clientTimeMs)
        guard roundTrip >= 0 else { return }
        // The quickest answer gives the truest offset; let it age so a changed network can take over.
        bestRoundTripMs += 2
        if roundTrip <= bestRoundTripMs {
            bestRoundTripMs = roundTrip
            clockOffsetMs = Double(pong.serverTimeMs) - (Double(pong.clientTimeMs) + roundTrip / 2)
        }
    }

    // MARK: Playing

    private func load(_ sync: PFListenSync, key: String) {
        guard let url = audioURL(sync) else { return }
        loadedKey = key
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: item)
        state = .starting
        seek(to: target(sync))
    }

    /// The item's sound on its own as HLS (AAC stereo), the TV's audio track, transcoded by the server.
    private func audioURL(_ sync: PFListenSync) -> URL? {
        var components = URLComponents(url: api.client.configuration.url, resolvingAgainstBaseURL: false)
        let base = components?.path.hasSuffix("/") == true ? String(components!.path.dropLast()) : components?.path ?? ""
        components?.path = base + "/Audio/\(sync.itemId)/main.m3u8"
        var query = [
            URLQueryItem(name: "AudioCodec", value: "aac"),
            URLQueryItem(name: "TranscodingMaxAudioChannels", value: "2"),
            URLQueryItem(name: "AudioBitRate", value: "192000"),
            URLQueryItem(name: "SegmentContainer", value: "ts"),
            URLQueryItem(name: "BreakOnNonKeyFrames", value: "false"),
            URLQueryItem(name: "DeviceId", value: deviceID),
            URLQueryItem(name: "PlaySessionId", value: playSessionID),
            URLQueryItem(name: "api_key", value: api.accessToken),
        ]
        if let source = sync.mediaSourceId {
            query.append(URLQueryItem(name: "MediaSourceId", value: source))
        }
        if let audio = sync.audioStreamIndex {
            query.append(URLQueryItem(name: "AudioStreamIndex", value: "\(audio)"))
        }
        components?.queryItems = query
        return components?.url
    }

    /// Where the phone's player should be now, in seconds.
    private func target(_ sync: PFListenSync) -> Double {
        let serverNow = Date().timeIntervalSince1970 * 1000 + clockOffsetMs
        var seconds = Double(sync.positionTicks) / 10_000_000
        if !sync.isPaused {
            seconds += max(0, serverNow - Double(sync.serverTimeMs)) / 1000 * sync.rate
        }
        // Sound arrives late through the headphones: play that much ahead. The slider moves it further.
        let outputLatency = AVAudioSession.sharedInstance().outputLatency
        return seconds + outputLatency - nudgeMs / 1000
    }

    private func correct() {
        guard let sync = latest, !sync.stopped, player.currentItem != nil else { return }
        // No word from the TV for a while: hold.
        if Date().timeIntervalSince(latestArrivedAt) > 5 {
            player.pause()
            state = .waiting("Waiting for the TV…")
            return
        }

        let want = max(0, target(sync))
        let have = player.currentTime().seconds
        let gap = have.isFinite ? have - want : .infinity

        if sync.isPaused {
            player.pause()
            if abs(gap) > 0.3 { seek(to: want) }
            state = .playing
            return
        }

        if abs(gap) > 0.6 {
            // A seek takes a moment to settle; don't chase it.
            if Date().timeIntervalSince(lastSeekAt) > 2 { seek(to: want) }
            player.playImmediately(atRate: Float(sync.rate))
        } else if abs(gap) > 0.04 {
            // Ahead: slower; behind: faster (at most 5%).
            let adjust = min(max(-gap * 0.5, -0.05), 0.05)
            player.rate = Float(sync.rate * (1 + adjust))
        } else {
            player.rate = Float(sync.rate)
        }

        if player.timeControlStatus == .playing {
            state = .playing
        } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            state = .starting
        }
    }

    private func seek(to seconds: Double) {
        lastSeekAt = Date()
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
