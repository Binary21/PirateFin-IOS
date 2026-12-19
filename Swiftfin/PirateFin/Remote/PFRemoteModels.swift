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
