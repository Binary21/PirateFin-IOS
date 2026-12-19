//
// PirateFin for iOS. Private listening: the TV keeps the picture, this phone plays the sound in sync.
//
// The TV sends its position about once a second through the server, which stamps each with its clock. The phone lines
// its clock up with the server's (ping / pong, keeping the quickest answer) and works out where the TV is now.
//
// A report can only arrive late, never early, so of the last few reports the one that puts the TV furthest along is
// the truest; using it keeps the estimate steady instead of jumping with every network hiccup. A big gap is closed by
// pausing, loading a moment ahead of the TV and starting exactly when the TV gets there (no chasing). A small one, over
// 25 ms, is closed by playing up to 2% faster or slower. The sound is MP4 (fMP4) HLS: AAC in TS segments clicks and
// wobbles on iPhone even though the player runs smoothly (found 2026-12-19). The sync slider moves the phone's sound
// earlier or later by up to half a second, remembered per output (speaker, Bluetooth…); headphone delay is allowed for.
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
    /// The sync slider, remembered separately for each kind of output (speaker, Bluetooth, wired, AirPlay).
    @Published
    var nudgeMs: Double {
        didSet { UserDefaults.standard.set(nudgeMs, forKey: Self.nudgeKey(output)) }
    }

    /// Where the sound is going now, for the panel ("Bluetooth", "Phone speaker", …).
    @Published
    private(set) var output: String

    private static let oldNudgeKey = "pf.remote.listenNudgeMs"

    private static func nudgeKey(_ output: String) -> String {
        "pf.remote.listenNudgeMs.\(output)"
    }

    private static func savedNudge(_ output: String) -> Double {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: nudgeKey(output)) != nil { return defaults.double(forKey: nudgeKey(output)) }
        return defaults.double(forKey: oldNudgeKey)
    }

    private static func currentOutput() -> String {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        if ports.contains(where: { ([.bluetoothA2DP, .bluetoothLE, .bluetoothHFP] as [AVAudioSession.Port]).contains($0) }) { return "Bluetooth" }
        if ports.contains(where: { ([.headphones, .usbAudio, .lineOut] as [AVAudioSession.Port]).contains($0) }) { return "Wired" }
        if ports.contains(.airPlay) { return "AirPlay" }
        if ports.contains(.HDMI) { return "HDMI" }
        return "Phone speaker"
    }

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

    /// Recent reports as "position minus server time" (ms); the largest is the least delayed.
    private var anchors: [Double] = []
    private var anchorsKey: String?
    private var lowAnchors = 0
    private var resyncing = false
    private var resyncGeneration = 0
    private var lastResyncAt = Date.distantPast
    private var correcting = false
    private var holdUntil = Date.distantPast
    private var recentGaps: [Double] = []
    private var clockOffsetGoalMs: Double = 0
    private var clockSettled = false
    private var started = false

    /// What the phone is doing, for the sync panel: how far off it is, speed fixes and restarts so far.
    @Published
    private(set) var diagnostics = ""
    private var speedFixes = 0
    private var restarts = 0
    private var lastDiagnosticsAt = Date.distantPast

    private var routeObserver: NSObjectProtocol?

    init(api: PFHomeAPI, deviceID: String) {
        self.api = api
        self.deviceID = deviceID
        let output = Self.currentOutput()
        self.output = output
        self.nudgeMs = Self.savedNudge(output)
        // Needed to start at an exact moment (setRate(_:time:atHostTime:)); stalls are caught by correct().
        player.automaticallyWaitsToMinimizeStalling = false
    }

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        state = .starting
        outputChanged()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.outputChanged() }
        }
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
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadedKey = nil
        latest = nil
        anchors = []
        resyncGeneration += 1
        resyncing = false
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
        remember(sync, key: key)
    }

    /// Keeps the last few playing reports. A TV seek (or pause, speed or title change) starts afresh.
    private func remember(_ sync: PFListenSync, key: String) {
        guard !sync.isPaused else {
            anchors = []
            anchorsKey = nil
            return
        }
        let anchor = Double(sync.positionTicks) / 10000 - Double(sync.serverTimeMs) * sync.rate
        let runKey = "\(key)|\(sync.rate)"
        if runKey != anchorsKey {
            anchors = []
            anchorsKey = runKey
        }
        if let best = anchors.max() {
            let difference = anchor - best
            if difference > 700 {
                // Further along than any delay explains: the TV skipped forward.
                anchors = []
            } else if difference < -700 {
                // Behind: one late report, or the TV skipped back. A big drop or two in a row is a skip.
                lowAnchors += 1
                if difference < -3000 || lowAnchors >= 2 { anchors = [] } else { return }
            }
        }
        lowAnchors = 0
        anchors.append(anchor)
        if anchors.count > 8 { anchors.removeFirst(anchors.count - 8) }
    }

    func pong(_ pong: PFTimePong) {
        let now = Date().timeIntervalSince1970 * 1000
        let roundTrip = now - Double(pong.clientTimeMs)
        guard roundTrip >= 0 else { return }
        // The quickest answer gives the truest offset; let it age so a changed network can take over.
        bestRoundTripMs += 2
        if roundTrip <= bestRoundTripMs {
            bestRoundTripMs = roundTrip
            clockOffsetGoalMs = Double(pong.serverTimeMs) - (Double(pong.clientTimeMs) + roundTrip / 2)
            // Before the sound starts, take it straight away; after, glide to it (see correct()) so it can't jolt.
            if !started || !clockSettled {
                clockOffsetMs = clockOffsetGoalMs
                clockSettled = true
            }
        }
    }

    // MARK: Playing

    private func load(_ sync: PFListenSync, key: String) {
        guard let url = audioURL(sync) else { return }
        loadedKey = key
        let item = AVPlayerItem(url: url)
        // Best quality for the small speed changes that keep it in sync.
        item.audioTimePitchAlgorithm = .spectral
        item.preferredForwardBufferDuration = 30
        resyncGeneration += 1
        resyncing = false
        lastResyncAt = .distantPast
        player.pause()
        player.replaceCurrentItem(with: item)
        state = .starting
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
            URLQueryItem(name: "SegmentContainer", value: "mp4"),
            URLQueryItem(name: "BreakOnNonKeyFrames", value: "false"),
            URLQueryItem(name: "DeviceId", value: deviceID),
            URLQueryItem(name: "PlaySessionId", value: playSessionID),
            URLQueryItem(name: "ApiKey", value: api.accessToken),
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

    /// Where the phone's player should be, in seconds, `ahead` seconds from now.
    private func target(_ sync: PFListenSync, ahead: Double = 0) -> Double {
        let serverNow = Date().timeIntervalSince1970 * 1000 + clockOffsetMs + ahead * 1000
        var milliseconds = Double(sync.positionTicks) / 10000
        if !sync.isPaused {
            if let best = anchors.max() {
                milliseconds = best + serverNow * sync.rate
            } else {
                milliseconds += max(0, serverNow - Double(sync.serverTimeMs)) * sync.rate
            }
        }
        // Sound arrives late through the headphones: play that much ahead. The slider moves it further.
        let outputLatency = AVAudioSession.sharedInstance().outputLatency
        return milliseconds / 1000 + outputLatency - nudgeMs / 1000
    }

    private func correct() {
        guard let sync = latest, !sync.stopped, let item = player.currentItem else { return }
        if item.status == .failed {
            state = .waiting("Couldn't load the TV's sound")
            return
        }
        // No word from the TV for a while: hold.
        if Date().timeIntervalSince(latestArrivedAt) > 5 {
            player.pause()
            state = .waiting("Waiting for the TV…")
            return
        }
        if resyncing {
            if case .waiting = state {} else { state = .starting }
            return
        }
        // A start is booked for an exact moment: touching the speed now would start it early.
        if Date() < holdUntil, !sync.isPaused { return }

        let want = max(0, target(sync))
        let have = player.currentTime().seconds
        let gap = have.isFinite ? have - want : .infinity

        if sync.isPaused {
            if player.rate != 0 { player.pause() }
            if abs(gap) > 0.3, item.status == .readyToPlay, Date().timeIntervalSince(lastSeekAt) > 1 {
                lastSeekAt = Date()
                player.seek(to: CMTime(seconds: want, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            state = .playing
            return
        }

        // Not started yet, stalled, or well out: line up afresh (not more than every 3 s).
        if player.rate == 0 || abs(gap) > 0.75 {
            if Date().timeIntervalSince(lastResyncAt) > 3 || player.rate == 0 {
                resync()
                return
            }
        }

        // Glide the clock to its newest reading, 2 ms a tick at most.
        let clockStep = min(max(clockOffsetGoalMs - clockOffsetMs, -2), 2)
        clockOffsetMs += clockStep

        // Judge drift on the middle of the last second's readings, so one odd reading can't set off a fix.
        recentGaps.append(gap)
        if recentGaps.count > 4 { recentGaps.removeFirst(recentGaps.count - 4) }
        let drift = recentGaps.sorted()[recentGaps.count / 2]

        // Over 25 ms out: play a little faster or slower (0.5% steps, at most 2%) until within 8 ms or past it.
        let base = Float(sync.rate)
        var rate = base
        if !correcting, abs(drift) > 0.025 {
            correcting = true
            speedFixes += 1
        } else if correcting, abs(drift) < 0.008 || (drift > 0) != (player.rate < base) && player.rate != base {
            correcting = false
        }
        if correcting {
            let step = (min(max(-drift * 0.25, -0.02), 0.02) / 0.005).rounded() * 0.005
            let nudge = step == 0 ? (drift > 0 ? -0.005 : 0.005) : step
            rate = base * Float(1 + nudge)
        }
        if player.rate != rate {
            player.rate = rate
        }
        state = .playing
        report(drift)
    }

    private func report(_ drift: Double) {
        guard Date().timeIntervalSince(lastDiagnosticsAt) >= 1 else { return }
        lastDiagnosticsAt = Date()
        diagnostics = String(format: "%+.0f ms · %d speed fixes · %d restarts", drift * 1000, speedFixes, restarts)
    }

    /// Pause, load a moment ahead of the TV, then start exactly when the TV gets there.
    private func resync() {
        guard !resyncing, let item = player.currentItem else { return }
        resyncing = true
        correcting = false
        recentGaps = []
        restarts += 1
        resyncGeneration += 1
        let generation = resyncGeneration
        player.pause()
        state = .starting
        Task { [weak self] in
            await self?.runResync(item: item, generation: generation)
        }
    }

    private func runResync(item: AVPlayerItem, generation: Int) async {
        defer {
            if generation == resyncGeneration {
                resyncing = false
                lastResyncAt = Date()
            }
        }
        // Wait for the stream to open (up to 15 s).
        var tries = 0
        while item.status == .unknown || player.status == .unknown, tries < 60 {
            try? await Task.sleep(for: .milliseconds(250))
            guard generation == resyncGeneration else { return }
            tries += 1
        }
        if item.status == .failed || player.status == .failed {
            state = .waiting("Couldn't load the TV's sound")
            return
        }
        guard item.status == .readyToPlay, player.status == .readyToPlay,
              let sync = latest, !sync.stopped, !sync.isPaused else { return }

        // Loading takes a moment: aim a second ahead so the phone waits for the TV, not the other way round.
        let lead = 1.0
        let start = max(0, target(sync, ahead: lead))
        lastSeekAt = Date()
        let seeked = await player.seek(
            to: CMTime(seconds: start, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        guard seeked, generation == resyncGeneration, player.currentItem === item else { return }
        _ = await player.preroll(atRate: Float(sync.rate))
        guard generation == resyncGeneration, player.currentItem === item, let now = latest, !now.isPaused else { return }

        // How long until the TV reaches the loaded spot. Too late already: start from where the TV is now.
        let wait = (start - target(now)) / now.rate
        let hostNow = CMClockGetTime(CMClockGetHostTimeClock())
        started = true
        if wait > 0.02 {
            let hostStart = CMTimeAdd(hostNow, CMTime(seconds: wait, preferredTimescale: 1_000_000_000))
            player.setRate(Float(now.rate), time: .invalid, atHostTime: hostStart)
            holdUntil = Date().addingTimeInterval(wait + 0.3)
        } else {
            let soon = 0.1
            let hostStart = CMTimeAdd(hostNow, CMTime(seconds: soon, preferredTimescale: 1_000_000_000))
            let at = CMTime(seconds: max(0, target(now, ahead: soon)), preferredTimescale: 600)
            player.setRate(Float(now.rate), time: at, atHostTime: hostStart)
            holdUntil = Date().addingTimeInterval(soon + 0.3)
        }
    }

    /// Headphones in or out: use that output's own sync setting.
    private func outputChanged() {
        let now = Self.currentOutput()
        guard now != output else { return }
        output = now
        nudgeMs = Self.savedNudge(now)
    }
}
