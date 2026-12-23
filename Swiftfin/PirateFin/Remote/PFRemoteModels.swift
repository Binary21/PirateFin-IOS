//
// PirateFin for iOS. What the phone remote reads: the TVs it can control (server RemoteRelay), what a TV is playing
// (Jellyfin's session), and the relay's socket messages.
//

import Foundation

/// A TV with PirateFin open and signed in to this profile (GET /PirateFin/Remote/Tvs).
struct PFRemoteTV: Decodable, Hashable, Identifiable, Sendable {

    var sessionId = ""
    var deviceId = ""
    var name = ""
    var kind = ""
    var listeners = 0
    /// What the TV plays in its own player rather than as a Jellyfin item (a YouTube video), as of the listing.
    var nowPlaying: PFRemoteNowPlaying?

    var id: String { deviceId }

    /// "Google TV" or "Samsung".
    var kindLabel: String {
        kind == "GoogleTv" ? "Google TV" : "Samsung"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        sessionId = values.pfValue("SessionId") ?? ""
        deviceId = values.pfValue("DeviceId") ?? ""
        name = values.pfValue("Name") ?? ""
        kind = values.pfValue("Kind") ?? ""
        listeners = values.pfValue("Listeners") ?? 0
        nowPlaying = values.pfValue("NowPlaying")
    }
}

/// A YouTube video playing on the TV (the server's RemoteNowPlaying). YouTube videos aren't Jellyfin items, so the
/// TV's Jellyfin session doesn't show them; the TV tells the server instead.
struct PFRemoteNowPlaying: Decodable, Hashable, Sendable {

    var kind = ""
    var videoId = ""
    var title = ""
    var channel: String?
    var imageUrl: String?
    var runTimeTicks: Int64 = 0
    var positionTicks: Int64 = 0
    var isPaused = false
    var streamUrl: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        kind = values.pfValue("Kind") ?? ""
        videoId = values.pfValue("VideoId") ?? ""
        title = values.pfValue("Title") ?? ""
        channel = values.pfValue("Channel")
        imageUrl = values.pfValue("ImageUrl")
        runTimeTicks = values.pfValue("RunTimeTicks") ?? 0
        positionTicks = values.pfValue("PositionTicks") ?? 0
        isPaused = values.pfValue("IsPaused") ?? false
        streamUrl = values.pfValue("StreamUrl")
    }
}

/// An audio or subtitle track of what the TV plays.
struct PFMediaStream: Decodable, Hashable, Sendable {

    var index = 0
    var type = ""
    var displayTitle = ""
    var language: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        index = values.pfValue("Index") ?? 0
        type = values.pfValue("Type") ?? ""
        displayTitle = values.pfValue("DisplayTitle") ?? values.pfValue("Language") ?? "Track \(index)"
        language = values.pfValue("Language")
    }
}

/// The TV's Jellyfin session: what plays and where (GET /Sessions?deviceId=).
struct PFRemoteSession: Decodable, Sendable {

    var id = ""
    var nowPlaying: PFItem?
    var streams: [PFMediaStream] = []
    var positionTicks: Int64 = 0
    var isPaused = false
    var audioStreamIndex: Int?
    var subtitleStreamIndex: Int?
    var mediaSourceId: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        id = values.pfValue("Id") ?? ""
        nowPlaying = values.pfValue("NowPlayingItem")
        streams = (values.pfValue("NowPlayingItem") as PFStreamsHolder?)?.streams ?? []
        if let state: PFPlayState = values.pfValue("PlayState") {
            positionTicks = state.positionTicks
            isPaused = state.isPaused
            audioStreamIndex = state.audioStreamIndex
            subtitleStreamIndex = state.subtitleStreamIndex
            mediaSourceId = state.mediaSourceId
        }
    }

    /// A YouTube video on the TV, shown as a session: no tracks, no previous or next.
    init(youTube: PFRemoteNowPlaying, sessionID: String) {
        id = sessionID
        nowPlaying = PFItem(youTube: youTube)
        positionTicks = youTube.positionTicks
        isPaused = youTube.isPaused
    }

    var isYouTube: Bool { nowPlaying?.isYouTube == true }

    var audioStreams: [PFMediaStream] { streams.filter { $0.type == "Audio" } }
    var subtitleStreams: [PFMediaStream] { streams.filter { $0.type == "Subtitle" } }
}

private struct PFStreamsHolder: Decodable {

    var streams: [PFMediaStream] = []

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        streams = values.pfValue("MediaStreams") ?? []
    }
}

private struct PFPlayState: Decodable {

    var positionTicks: Int64 = 0
    var isPaused = false
    var audioStreamIndex: Int?
    var subtitleStreamIndex: Int?
    var mediaSourceId: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        positionTicks = values.pfValue("PositionTicks") ?? 0
        isPaused = values.pfValue("IsPaused") ?? false
        audioStreamIndex = values.pfValue("AudioStreamIndex")
        subtitleStreamIndex = values.pfValue("SubtitleStreamIndex")
        mediaSourceId = values.pfValue("MediaSourceId")
    }
}

// MARK: - Socket messages from the relay

/// The TV's focused text box.
struct PFRemoteInput: Decodable, Equatable, Sendable {

    var sessionId: String?
    var focused = false
    var text = ""
    var label: String?
    var isPassword = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        sessionId = values.pfValue("SessionId")
        focused = values.pfValue("Focused") ?? false
        text = values.pfValue("Text") ?? ""
        label = values.pfValue("Label")
        isPassword = values.pfValue("IsPassword") ?? false
    }
}

/// Who listens privately to a TV.
struct PFRemoteListeners: Decodable, Sendable {

    var sessionId = ""
    var count = 0
    var names: [String] = []

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        sessionId = values.pfValue("SessionId") ?? ""
        count = values.pfValue("Count") ?? 0
        names = values.pfValue("Names") ?? []
    }
}

/// The TV's playback position for private listening, with the server's clock when it arrived.
struct PFListenSync: Decodable, Sendable {

    var sessionId: String?
    var itemId = ""
    var mediaSourceId: String?
    var audioStreamIndex: Int?
    var positionTicks: Int64 = 0
    var isPaused = false
    var rate = 1.0
    var stopped = false
    var serverTimeMs: Int64 = 0
    /// A YouTube video: the stream the TV plays (relative to the server); `itemId` is then empty.
    var videoId: String?
    var streamUrl: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        sessionId = values.pfValue("SessionId")
        itemId = values.pfValue("ItemId") ?? ""
        mediaSourceId = values.pfValue("MediaSourceId")
        audioStreamIndex = values.pfValue("AudioStreamIndex")
        positionTicks = values.pfValue("PositionTicks") ?? 0
        isPaused = values.pfValue("IsPaused") ?? false
        rate = values.pfValue("Rate") ?? 1
        stopped = values.pfValue("Stopped") ?? false
        serverTimeMs = values.pfValue("ServerTimeMs") ?? 0
        videoId = values.pfValue("VideoId")
        streamUrl = values.pfValue("StreamUrl")
    }
}

struct PFTimePong: Decodable, Sendable {

    var clientTimeMs: Int64 = 0
    var serverTimeMs: Int64 = 0

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        clientTimeMs = values.pfValue("ClientTimeMs") ?? 0
        serverTimeMs = values.pfValue("ServerTimeMs") ?? 0
    }
}

/// The phone's keys, as the TV apps know them.
enum PFRemoteKey: String, Sendable {
    case up = "Up"
    case down = "Down"
    case left = "Left"
    case right = "Right"
    case select = "Select"
    case back = "Back"
    case home = "Home"
    case volumeUp = "VolumeUp"
    case volumeDown = "VolumeDown"
    case toggleMute = "ToggleMute"
    case skipIntro = "SkipIntro"
}

extension PFItem {

    /// A YouTube video playing on the TV, as an item for the now-playing strip and controls (the channel stands where
    /// a series name would).
    init(youTube: PFRemoteNowPlaying) {
        id = youTube.videoId
        name = youTube.title
        type = PFItem.youTubeType
        seriesName = youTube.channel
        runTimeTicks = youTube.runTimeTicks > 0 ? youTube.runTimeTicks : nil
        backupImageUrl = youTube.imageUrl
        isInternet = true
    }

    static let youTubeType = "PirateFinYouTubeVideo"

    var isYouTube: Bool { type == PFItem.youTubeType }
}
