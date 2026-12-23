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
// Test settings (2026-12-22, to find the glitches one difference at a time; see PFListenSettings):
// - Player: AVPlayer or mpv (no picture).
// - Stream: converted (stereo AAC HLS) or the original file untouched (picture and all, which the phone throws away).
// - Timing: follow the TV (above), or phone: line up once, then play on the phone's own clock with no speed fixes and
//   no restarts, like a normal video. It lines up again after a TV pause, skip, speed or title change, a stall, a
//   sync-slider change, or "Re-sync now".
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
        didSet {
            UserDefaults.standard.set(nudgeMs, forKey: Self.nudgeKey(output))
            // On phone timing nothing follows the TV once lined up: line up again with the new setting.
            lockedIn = false
        }
    }

    /// Where the sound is going now, for the panel ("Bluetooth", "Phone speaker", …).
    @Published
    private(set) var output: String

    // MARK: Test settings

    @Published
    var playerChoice: PFListenSettings.Player {
        didSet {
            guard playerChoice != oldValue else { return }
            PFListenSettings.player = playerChoice
            reloadEngine()
        }
    }

    @Published
    var streamChoice: PFListenSettings.Stream {
        didSet {
            guard streamChoice != oldValue else { return }
            PFListenSettings.stream = streamChoice
            reloadEngine()
        }
    }

    @Published
    var timingChoice: PFListenSettings.Timing {
        didSet {
            guard timingChoice != oldValue else { return }
            PFListenSettings.timing = timingChoice
            lockedIn = false
            correcting = false
            recentGaps = []
        }
    }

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

    private static func makeEngine(_ choice: PFListenSettings.Player) -> any PFListenEngine {
        switch choice {
        case .avPlayer: PFAVListenEngine()
        case .mpv: PFMPVListenEngine()
        }
    }

    private let api: PFHomeAPI
    private let deviceID: String
    private var engine: any PFListenEngine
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

    /// Phone timing: lined up and now running on the phone's own clock.
    private var lockedIn = false {
        didSet { if oldValue, !lockedIn { lineUpSince = Date() } }
    }
    private var lockedAt = Date.distantPast
    /// When lining up began (a start, or being let go of): after 8 s it settles for what it has.
    private var lineUpSince = Date()
    /// The TV skipped, changed speed or title: on phone timing, line up again.
    private var tvJumped = false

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
        let player = PFListenSettings.player
        self.playerChoice = player
        self.streamChoice = PFListenSettings.stream
        self.timingChoice = PFListenSettings.timing
        self.engine = Self.makeEngine(player)
    }

    func start() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setSupportsMultichannelContent(true)
        try? session.setActive(true)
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
        engine.clear()
        loadedKey = nil
        latest = nil
        anchors = []
        resyncGeneration += 1
        resyncing = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Line up with the TV again now (the panel's "Re-sync now").
    func resyncNow() {
        lockedIn = false
        lastResyncAt = .distantPast
        resync()
    }

    /// A different player or stream: start the sound again with it.
    private func reloadEngine() {
        engine.clear()
        engine = Self.makeEngine(playerChoice)
        loadedKey = nil
        resyncGeneration += 1
        resyncing = false
        correcting = false
        recentGaps = []
        lockedIn = false
        speedFixes = 0
        restarts = 0
        diagnostics = ""
        if let latest, !latest.stopped {
            received(latest)
        }
    }

    // MARK: From the socket

    func received(_ sync: PFListenSync) {
        latest = sync
        latestArrivedAt = Date()
        if sync.stopped {
            engine.pause()
            state = .waiting("Nothing is playing on the TV")
            return
        }
        let key = "\(sync.itemId)|\(sync.mediaSourceId ?? "")|\(sync.audioStreamIndex ?? -1)|\(sync.streamUrl ?? "")"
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
            tvJumped = true
        }
        if let best = anchors.max() {
            let difference = anchor - best
            if difference > 700 {
                // Further along than any delay explains: the TV skipped forward.
                anchors = []
                tvJumped = true
            } else if difference < -700 {
                // Behind: one late report, or the TV skipped back. A big drop or two in a row is a skip.
                lowAnchors += 1
                if difference < -3000 || lowAnchors >= 2 {
                    anchors = []
                    tvJumped = true
                } else {
                    return
                }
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
        resyncGeneration += 1
        resyncing = false
        lastResyncAt = .distantPast
        engine.pause()
        state = .starting
        let engine = engine
        if streamChoice == .original, playerChoice == .mpv, sync.audioStreamIndex != nil {
            // The whole file has every audio track: find which one the TV plays, then open it.
            Task { [weak self] in
                let track = await self?.mpvAudioTrack(sync)
                guard let self, self.loadedKey == key, self.engine === engine else { return }
                engine.load(url, audioMpvTrack: track)
            }
        } else {
            engine.load(url, audioMpvTrack: nil)
        }
    }

    private func audioURL(_ sync: PFListenSync) -> URL? {
        if let stream = sync.streamUrl, !stream.isEmpty {
            // A YouTube video: the TV's own stream (a second one would stop the TV's: one per profile). listen.m3u8
            // is its sound alone when YouTube keeps it apart, else the whole stream; a downloaded video is its file.
            var path = "/" + String(stream.drop(while: { $0 == "/" }))
            if path.hasSuffix("/index.m3u8") {
                path = String(path.dropLast("index.m3u8".count)) + "listen.m3u8"
            }
            return api.url(path, [])
        }
        var query = [
            URLQueryItem(name: "DeviceId", value: deviceID),
            URLQueryItem(name: "PlaySessionId", value: playSessionID),
            URLQueryItem(name: "ApiKey", value: api.accessToken),
        ]
        if let source = sync.mediaSourceId {
            query.append(URLQueryItem(name: "MediaSourceId", value: source))
        }
        switch streamChoice {
        case .original:
            // The file as it is on the server, nothing converted.
            query.append(URLQueryItem(name: "static", value: "true"))
            return api.url("/Videos/\(sync.itemId)/stream", query)
        case .converted:
            // The item's sound on its own as HLS (AAC stereo, MP4 pieces), the TV's audio track, made by the server.
            query += [
                URLQueryItem(name: "AudioCodec", value: "aac"),
                URLQueryItem(name: "TranscodingMaxAudioChannels", value: "2"),
                URLQueryItem(name: "AudioBitRate", value: "192000"),
                URLQueryItem(name: "SegmentContainer", value: "mp4"),
                URLQueryItem(name: "BreakOnNonKeyFrames", value: "false"),
            ]
            if let audio = sync.audioStreamIndex {
                query.append(URLQueryItem(name: "AudioStreamIndex", value: "\(audio)"))
            }
            return api.url("/Audio/\(sync.itemId)/main.m3u8", query)
        }
    }

    /// mpv numbers a file's audio tracks 1, 2, 3… in file order; the TV names its track by the server's stream index.
    private func mpvAudioTrack(_ sync: PFListenSync) async -> Int? {
        guard let index = sync.audioStreamIndex else { return nil }
        let result: PFListenItems? = try? await api.get("/Items", [
            ("userId", api.userID), ("ids", sync.itemId), ("fields", "MediaSources,MediaStreams"),
        ])
        let sources = result?.items.first?.mediaSources ?? []
        let source = sources.first { $0.id == sync.mediaSourceId } ?? sources.first
        let audio = (source?.mediaStreams ?? [])
            .filter { $0.type == "Audio" && !$0.isExternal }
            .sorted { $0.index < $1.index }
        guard let ordinal = audio.firstIndex(where: { $0.index == index }) else { return nil }
        return ordinal + 1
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
        // Sound arrives late through the headphones: play that much ahead (unless the player already does).
        // The slider moves it further.
        let outputLatency = engine.needsOutputLatency ? AVAudioSession.sharedInstance().outputLatency : 0
        return milliseconds / 1000 + outputLatency - nudgeMs / 1000
    }

    private func correct() {
        guard let sync = latest, !sync.stopped else { return }
        if let failure = engine.failure {
            state = .waiting(failure)
            return
        }
        // No word from the TV for a while: hold.
        if Date().timeIntervalSince(latestArrivedAt) > 5 {
            engine.pause()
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
        let gap = engine.position.map { $0 - want } ?? .infinity

        if sync.isPaused {
            if engine.rate != 0 { engine.pause() }
            if abs(gap) > 0.3, engine.isReady, Date().timeIntervalSince(lastSeekAt) > 1 {
                lastSeekAt = Date()
                let engine = engine
                Task { _ = await engine.seek(to: want) }
            }
            lockedIn = false
            state = .playing
            return
        }

        if tvJumped {
            tvJumped = false
            lockedIn = false
        }

        // Glide the clock to its newest reading, 2 ms a tick at most.
        let clockStep = min(max(clockOffsetGoalMs - clockOffsetMs, -2), 2)
        clockOffsetMs += clockStep

        let base = Float(sync.rate)

        // Phone timing, lined up: leave it alone, like a normal video. Only a stall makes it line up again.
        if timingChoice == .phone, lockedIn {
            if engine.rate == 0 {
                lockedIn = false
                resync()
                return
            }
            engine.setRate(base)
            state = .playing
            report(gap)
            return
        }

        // Lining up on phone timing is stricter: anything over 0.1 s gets an exact restart, not a slow speed fix.
        let restartGap = timingChoice == .phone ? 0.1 : 0.75
        // Not started yet, stalled, or well out: line up afresh (not more than every 3 s).
        if engine.rate == 0 || abs(gap) > restartGap {
            if Date().timeIntervalSince(lastResyncAt) > 3 || engine.rate == 0 {
                resync()
                return
            }
        }

        // Judge drift on the middle of the last second's readings, so one odd reading can't set off a fix.
        recentGaps.append(gap)
        if recentGaps.count > 4 { recentGaps.removeFirst(recentGaps.count - 4) }
        let drift = recentGaps.sorted()[recentGaps.count / 2]

        // Phone timing: lined up once within 15 ms (or after 8 s of trying); from then on, hands off.
        if timingChoice == .phone {
            let settled = recentGaps.count >= 4 && abs(drift) < 0.015 && !correcting
            if settled || Date().timeIntervalSince(lineUpSince) > 8 {
                lockedIn = true
                lockedAt = Date()
                correcting = false
                engine.setRate(base)
                state = .playing
                report(drift)
                return
            }
        }

        // Over 25 ms out: play a little faster or slower (0.5% steps, at most 2%) until within 8 ms or past it.
        var rate = base
        let playing = engine.rate
        if !correcting, abs(drift) > 0.025 {
            correcting = true
            speedFixes += 1
        } else if correcting, abs(drift) < 0.008 || (drift > 0) != (playing < base) && playing != base {
            correcting = false
        }
        if correcting {
            let step = (min(max(-drift * 0.25, -0.02), 0.02) / 0.005).rounded() * 0.005
            let nudge = step == 0 ? (drift > 0 ? -0.005 : 0.005) : step
            rate = base * Float(1 + nudge)
        }
        engine.setRate(rate)
        state = .playing
        report(drift)
    }

    private func report(_ drift: Double) {
        guard Date().timeIntervalSince(lastDiagnosticsAt) >= 1 else { return }
        lastDiagnosticsAt = Date()
        let off = String(format: "%+.0f ms", drift * 1000)
        switch timingChoice {
        case .tv:
            diagnostics = "\(off) · \(speedFixes) speed fixes · \(restarts) restarts"
        case .phone:
            if lockedIn {
                let seconds = Int(Date().timeIntervalSince(lockedAt))
                let running = seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
                diagnostics = "\(off) · free-running \(running) · \(restarts) restarts"
            } else {
                diagnostics = "\(off) · lining up · \(restarts) restarts"
            }
        }
    }

    /// Pause, load a moment ahead of the TV, then start exactly when the TV gets there.
    private func resync() {
        guard !resyncing else { return }
        resyncing = true
        correcting = false
        recentGaps = []
        restarts += 1
        resyncGeneration += 1
        let generation = resyncGeneration
        engine.pause()
        state = .starting
        let engine = engine
        Task { [weak self] in
            await self?.runResync(engine: engine, generation: generation)
        }
    }

    private func runResync(engine: any PFListenEngine, generation: Int) async {
        defer {
            if generation == resyncGeneration {
                resyncing = false
                lastResyncAt = Date()
                lineUpSince = Date()
            }
        }
        // Wait for the stream to open (up to 15 s).
        var tries = 0
        while !engine.isReady, engine.failure == nil, tries < 60 {
            try? await Task.sleep(for: .milliseconds(250))
            guard generation == resyncGeneration else { return }
            tries += 1
        }
        if let failure = engine.failure {
            state = .waiting(failure)
            return
        }
        guard engine.isReady, let sync = latest, !sync.stopped, !sync.isPaused else { return }

        // Loading takes a moment: aim a second ahead so the phone waits for the TV, not the other way round.
        let lead = 1.0
        let start = max(0, target(sync, ahead: lead))
        lastSeekAt = Date()
        let seeked = await engine.seek(to: start)
        guard seeked, generation == resyncGeneration, self.engine === engine else { return }
        await engine.preroll(rate: Float(sync.rate))
        guard generation == resyncGeneration, self.engine === engine, let now = latest, !now.isPaused else { return }

        // How long until the TV reaches the loaded spot. Too late already: start from where the TV is now.
        let wait = (start - target(now)) / now.rate
        started = true
        if wait > 0.02 {
            holdUntil = Date().addingTimeInterval(wait + 0.3)
            await engine.start(rate: Float(now.rate), after: wait)
        } else {
            holdUntil = Date().addingTimeInterval(1.0)
            await engine.startFromTarget(rate: Float(now.rate)) { [weak self] ahead in
                guard let self, let sync = self.latest else { return 0 }
                return max(0, self.target(sync, ahead: ahead))
            }
            holdUntil = max(holdUntil, Date().addingTimeInterval(0.3))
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

/// Just enough of /Items to find the TV's audio track in the original file.
private struct PFListenItems: Decodable, Sendable {

    struct Stream: Decodable, Sendable {
        var index = -1
        var type = ""
        var isExternal = false

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PFCodingKey.self)
            index = values.pfValue("Index") ?? -1
            type = values.pfValue("Type") ?? ""
            isExternal = values.pfValue("IsExternal") ?? false
        }
    }

    struct Source: Decodable, Sendable {
        var id: String?
        var mediaStreams: [Stream] = []

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PFCodingKey.self)
            id = values.pfValue("Id")
            mediaStreams = values.pfValue("MediaStreams") ?? []
        }
    }

    struct Item: Decodable, Sendable {
        var mediaSources: [Source] = []

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PFCodingKey.self)
            mediaSources = values.pfValue("MediaSources") ?? []
        }
    }

    var items: [Item] = []

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        items = values.pfValue("Items") ?? []
    }
}
