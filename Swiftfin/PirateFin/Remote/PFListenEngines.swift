//
// PirateFin for iOS. The players private listening can use, so they can be compared one by one (2026-12-22):
// AVPlayer (the original) or mpv (the video player Swiftfin uses, here with no picture). Both are driven the same way by
// PFPrivateListener: open, seek, load ahead, start at an exact moment, nudge the speed.
//

import AVFoundation
import Foundation
import MPVUI

/// The private-listening settings, remembered on this phone (Remote → Private listening → Test settings).
enum PFListenSettings {

    enum Player: String, CaseIterable, Identifiable {
        case avPlayer
        case mpv

        var id: String { rawValue }
        var title: String { self == .avPlayer ? "AVPlayer" : "mpv" }
    }

    enum Stream: String, CaseIterable, Identifiable {
        /// Stereo AAC in MP4 HLS pieces, made by the server.
        case converted
        /// The untouched file (picture included; the phone throws the picture away).
        case original

        var id: String { rawValue }
        var title: String { self == .converted ? "Converted" : "Original" }
    }

    enum Timing: String, CaseIterable, Identifiable {
        /// Keeps following the TV: speed fixes and restarts while playing.
        case tv
        /// Lines up with the TV, then plays on the phone's own clock like a normal video.
        case phone

        var id: String { rawValue }
        var title: String { self == .tv ? "Follow TV" : "Phone" }
    }

    static var player: Player {
        get { Player(rawValue: UserDefaults.standard.string(forKey: "pf.remote.listen.player") ?? "") ?? .avPlayer }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "pf.remote.listen.player") }
    }

    static var stream: Stream {
        get { Stream(rawValue: UserDefaults.standard.string(forKey: "pf.remote.listen.stream") ?? "") ?? .converted }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "pf.remote.listen.stream") }
    }

    static var timing: Timing {
        get { Timing(rawValue: UserDefaults.standard.string(forKey: "pf.remote.listen.timing") ?? "") ?? .tv }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "pf.remote.listen.timing") }
    }
}

@MainActor
protocol PFListenEngine: AnyObject, Sendable {

    /// Opened, and able to seek and play.
    var isReady: Bool { get }
    /// Why it can't play, once it has given up.
    var failure: String? { get }
    /// The speed it is playing at; 0 while paused, waiting to start or stalled.
    var rate: Float { get }
    /// Where the sound is now, in seconds; nil before it opens.
    var position: Double? { get }
    /// True when `position` doesn't allow for the output's own delay (Bluetooth, AirPlay), so the listener must.
    var needsOutputLatency: Bool { get }

    /// `audioMpvTrack`: which of the file's audio tracks to play (1 = first), for the original file; nil = the stream's own.
    func load(_ url: URL, audioMpvTrack: Int?)
    func pause()
    func setRate(_ rate: Float)
    /// Exact seek. False if it failed or was overtaken.
    func seek(to seconds: Double) async -> Bool
    /// Load sound ahead of the current spot so a start is instant.
    func preroll(rate: Float) async
    /// Start from the current spot at `rate`, `wait` seconds from now.
    func start(rate: Float, after wait: Double) async
    /// Start at once from wherever the TV is: `target(ahead)` is the spot `ahead` seconds from now.
    func startFromTarget(rate: Float, target: @MainActor (Double) -> Double) async
    func clear()
}

// MARK: - AVPlayer

@MainActor
final class PFAVListenEngine: PFListenEngine {

    private let player = AVPlayer()

    init() {
        // Needed to start at an exact moment (setRate(_:time:atHostTime:)); stalls are caught by the listener.
        player.automaticallyWaitsToMinimizeStalling = false
    }

    var isReady: Bool {
        player.currentItem?.status == .readyToPlay && player.status == .readyToPlay
    }

    var failure: String? {
        guard let item = player.currentItem else { return nil }
        guard item.status == .failed || player.status == .failed else { return nil }
        let reason = item.error?.localizedDescription ?? player.error?.localizedDescription
        return "AVPlayer couldn't open the sound" + (reason.map { ": \($0)" } ?? "")
    }

    var rate: Float { player.rate }

    var position: Double? {
        guard player.currentItem != nil else { return nil }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : nil
    }

    var needsOutputLatency: Bool { true }

    func load(_ url: URL, audioMpvTrack: Int?) {
        let item = AVPlayerItem(url: url)
        // Best quality for the small speed changes that keep it in sync.
        item.audioTimePitchAlgorithm = .spectral
        item.preferredForwardBufferDuration = 30
        player.pause()
        player.replaceCurrentItem(with: item)
    }

    func pause() {
        player.pause()
    }

    func setRate(_ rate: Float) {
        if player.rate != rate { player.rate = rate }
    }

    func seek(to seconds: Double) async -> Bool {
        await player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func preroll(rate: Float) async {
        _ = await player.preroll(atRate: rate)
    }

    func start(rate: Float, after wait: Double) async {
        let hostStart = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: wait, preferredTimescale: 1_000_000_000))
        player.setRate(rate, time: .invalid, atHostTime: hostStart)
    }

    func startFromTarget(rate: Float, target: @MainActor (Double) -> Double) async {
        let soon = 0.1
        let hostStart = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: soon, preferredTimescale: 1_000_000_000))
        let at = CMTime(seconds: max(0, target(soon)), preferredTimescale: 600)
        player.setRate(rate, time: at, atHostTime: hostStart)
    }

    func clear() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

// MARK: - mpv

/// mpv with no video view attached: MPVUI then turns the picture off (vid=no, vo=null) and only decodes the sound.
/// Its position already allows for the output's delay (MPVUI's AVFoundation audio output uses a render synchronizer
/// that owns the device clock and latency), so the listener doesn't add it again.
@MainActor
final class PFMPVListenEngine: PFListenEngine {

    private let player = MPVPlayer(configuration: .init(
        additionalOptions: ["hr-seek": "yes"],
        audio: .init(audioSession: .hostManaged),
        automaticallyPlays: false
    ))
    private var timing: Task<Void, Never>?
    private var trackTask: Task<Void, Never>?
    private var loaded = false
    /// The last position mpv reported and when, so it can be read between reports.
    private var lastPosition: Double?
    private var lastPositionAt = Date.distantPast

    init() {
        let stream = player.makeTimingStream()
        timing = Task { [weak self] in
            for await tick in stream {
                guard let self else { return }
                self.lastPosition = Self.seconds(tick.position)
                self.lastPositionAt = Date()
            }
        }
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    var isReady: Bool {
        guard loaded, player.isSeekable else { return false }
        switch player.state {
        case .idle, .loading, .failed, .stopped: return false
        default: return true
        }
    }

    var failure: String? {
        if case let .failed(error) = player.state { return "mpv couldn't play the sound: \(error)" }
        return nil
    }

    var rate: Float {
        guard !player.isPaused else { return 0 }
        switch player.state {
        case .playing, .ready, .seeking: return Float(player.playbackRate)
        default: return 0
        }
    }

    var position: Double? {
        guard let lastPosition else { return nil }
        // mpv reports now and then; between reports, run the clock on (at most half a second).
        guard rate > 0 else { return lastPosition }
        return lastPosition + min(Date().timeIntervalSince(lastPositionAt), 0.5) * Double(rate)
    }

    var needsOutputLatency: Bool { false }

    func load(_ url: URL, audioMpvTrack: Int?) {
        trackTask?.cancel()
        lastPosition = nil
        loaded = true
        player.load(url, playAutomatically: false, startTime: nil)
        player.disableTrack(.video)
        guard let audioMpvTrack else { return }
        // The file's tracks are known only once it opens: then pick the TV's audio track.
        trackTask = Task { [weak self] in
            for _ in 0 ..< 60 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                if let track = self.player.audioTracks.first(where: { $0.mpvID == audioMpvTrack }) {
                    if !track.isSelected { self.player.selectTrack(track.id) }
                    return
                }
            }
        }
    }

    func pause() {
        if !player.isPaused { player.pause() }
    }

    func setRate(_ rate: Float) {
        guard rate > 0 else {
            pause()
            return
        }
        if player.playbackRate != Double(rate) { player.setPlaybackRate(Double(rate)) }
        if player.isPaused { player.play() }
    }

    func seek(to seconds: Double) async -> Bool {
        do {
            let result = try await player.seekAndWait(to: .milliseconds(Int64(max(0, seconds) * 1000)))
            lastPosition = Self.seconds(result.position)
            lastPositionAt = Date()
            return true
        } catch {
            return false
        }
    }

    func preroll(rate: Float) async {
        if player.playbackRate != Double(rate) { player.setPlaybackRate(Double(rate)) }
        // Wait (up to 5 s) until a second of sound is downloaded ahead.
        for _ in 0 ..< 50 {
            let buffer = player.bufferStatus
            if !buffer.isBuffering, buffer.bufferedDurationAhead >= .seconds(1) { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func start(rate: Float, after wait: Double) async {
        if player.playbackRate != Double(rate) { player.setPlaybackRate(Double(rate)) }
        if wait > 0 { try? await Task.sleep(for: .milliseconds(Int64(wait * 1000))) }
        player.play()
    }

    func startFromTarget(rate: Float, target: @MainActor (Double) -> Double) async {
        // A seek takes a moment: aim for where the TV will be in 0.6 s, then start exactly then.
        let lead = 0.6
        let startAt = Date().addingTimeInterval(lead)
        _ = await seek(to: target(lead))
        await start(rate: rate, after: startAt.timeIntervalSinceNow)
    }

    func clear() {
        trackTask?.cancel()
        timing?.cancel()
        player.stop()
        loaded = false
    }
}
