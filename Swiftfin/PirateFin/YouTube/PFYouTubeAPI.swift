//
// PirateFin for iOS. The YouTube tab's server calls (PirateFin/YouTube/…), a port of web's utils/youtube.ts, and what
// they return. Data comes from the server (official YouTube API + RSS); playback is the server's HLS stream.
//

import Foundation
import Get
import JellyfinAPI

// MARK: - What the server returns

struct PFYTVideo: Decodable, Hashable, Identifiable, Sendable {

    var id = ""
    var title = ""
    var channelId = ""
    var channelTitle = ""
    var channelAvatarUrl: String?
    var thumbnailUrl: String?
    var posterUrl: String?
    var published: Date?
    var durationSeconds = 0
    var viewCount = 0
    var madeForKids = false
    var fromSubscription = false
    var positionSeconds = 0.0
    var watched = false
    var downloaded = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        id = values.pfValue("Id") ?? ""
        title = values.pfValue("Title") ?? ""
        channelId = values.pfValue("ChannelId") ?? ""
        channelTitle = values.pfValue("ChannelTitle") ?? ""
        channelAvatarUrl = values.pfValue("ChannelAvatarUrl")
        thumbnailUrl = values.pfValue("ThumbnailUrl")
        posterUrl = values.pfValue("PosterUrl")
        published = PFDate.parse(values.pfValue("PublishedUtc"))
        durationSeconds = values.pfValue("DurationSeconds") ?? 0
        viewCount = values.pfValue("ViewCount") ?? 0
        madeForKids = values.pfValue("MadeForKids") ?? false
        fromSubscription = values.pfValue("FromSubscription") ?? false
        positionSeconds = values.pfValue("PositionSeconds") ?? 0
        watched = values.pfValue("Watched") ?? false
        downloaded = values.pfValue("Downloaded") ?? false
    }

    /// 0…1 for the red bar under the thumbnail.
    var progress: Double {
        guard durationSeconds > 0, positionSeconds > 0 else { return 0 }
        return min(1, positionSeconds / Double(durationSeconds))
    }

    /// The tile's grey line: "Channel · 412K views · 2 days ago".
    var meta: String {
        var parts = ["\(PFYTFormat.count(viewCount)) views"]
        if let published { parts.append(PFYTFormat.age(published)) }
        return parts.joined(separator: " · ")
    }
}

struct PFYTChannel: Decodable, Hashable, Identifiable, Sendable {

    var id = ""
    var title = ""
    var avatarUrl: String?
    var subscriberCount: Int?
    var handle: String?
    var description: String?
    var bannerUrl: String?
    var videoCount: Int?
    var subscribed = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        id = values.pfValue("Id") ?? ""
        title = values.pfValue("Title") ?? ""
        avatarUrl = values.pfValue("AvatarUrl")
        subscriberCount = values.pfValue("SubscriberCount")
        handle = values.pfValue("Handle")
        description = values.pfValue("Description")
        bannerUrl = values.pfValue("BannerUrl")
        videoCount = values.pfValue("VideoCount")
        subscribed = values.pfValue("Subscribed") ?? false
    }
}

struct PFYTStatus: Decodable, Sendable {

    var enabled = false
    var linked = false
    var mode: String?
    var isKids = false
    var searchEnabled = true
    var kidsChannelCount = 0
    var channelTitle: String?
    var googleAvailable = false
    var channelIdAvailable = false
    var lastError: String?
    var hasNewVideos = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        enabled = values.pfValue("Enabled") ?? false
        linked = values.pfValue("Linked") ?? false
        mode = values.pfValue("Mode")
        isKids = values.pfValue("IsKids") ?? false
        searchEnabled = values.pfValue("SearchEnabled") ?? true
        kidsChannelCount = values.pfValue("KidsChannelCount") ?? 0
        channelTitle = values.pfValue("ChannelTitle")
        googleAvailable = values.pfValue("GoogleAvailable") ?? false
        channelIdAvailable = values.pfValue("ChannelIdAvailable") ?? false
        lastError = values.pfValue("LastError")
        hasNewVideos = values.pfValue("HasNewVideos") ?? false
    }
}

struct PFYTFeedPage: Decodable, Sendable {

    var items: [PFYTVideo] = []
    var hasMore = false
    var nextIndex = 0
    var refreshing = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        items = values.pfValue("Items") ?? []
        hasMore = values.pfValue("HasMore") ?? false
        nextIndex = values.pfValue("NextIndex") ?? 0
        refreshing = values.pfValue("Refreshing") ?? false
    }
}

struct PFYTVideoDetails: Decodable, Sendable {

    var video: PFYTVideo?
    var channel: PFYTChannel?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        video = values.pfValue("Video")
        channel = values.pfValue("Channel")
    }
}

struct PFYTSearchResult: Decodable, Sendable {

    var channel: PFYTChannel?
    var items: [PFYTVideo] = []
    var searchesLeft = 0
    var message: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        channel = values.pfValue("Channel")
        items = values.pfValue("Items") ?? []
        searchesLeft = values.pfValue("SearchesLeft") ?? 0
        message = values.pfValue("Message")
    }
}

struct PFYTChannelVideos: Decodable, Sendable {

    var items: [PFYTVideo] = []
    var nextPageToken: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        items = values.pfValue("Items") ?? []
        nextPageToken = values.pfValue("NextPageToken")
    }
}

struct PFYTKid: Decodable, Hashable, Identifiable, Sendable {

    var id = ""
    var name = ""
    var channelIds: [String] = []

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        id = values.pfValue("UserId") ?? ""
        name = values.pfValue("Name") ?? ""
        channelIds = values.pfValue("ChannelIds") ?? []
    }
}

struct PFYTDeviceCode: Decodable, Sendable {

    var userCode = ""
    var verificationUrl = ""
    var intervalSeconds = 5

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        userCode = values.pfValue("UserCode") ?? ""
        verificationUrl = values.pfValue("VerificationUrl") ?? "https://www.google.com/device"
        intervalSeconds = values.pfValue("IntervalSeconds") ?? 5
    }
}

private struct PFYTStream: Decodable, Sendable {

    var url = ""

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        url = values.pfValue("Url") ?? ""
    }
}

private struct PFYTState: Decodable, Sendable {

    var state = ""
    var subscribed = false
    var hasNewVideos = false
    var description = ""

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        state = values.pfValue("State") ?? ""
        subscribed = values.pfValue("Subscribed") ?? false
        hasNewVideos = values.pfValue("HasNewVideos") ?? false
        description = values.pfValue("Description") ?? ""
    }
}

private struct PFYTBody: Encodable, Sendable {

    var values: [String: PFYTValue]

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: PFCodingKey.self)
        for (key, value) in values {
            switch value {
            case let .bool(flag): try container.encode(flag, forKey: PFCodingKey(stringValue: key))
            case let .number(number): try container.encode(number, forKey: PFCodingKey(stringValue: key))
            case let .text(text): try container.encode(text, forKey: PFCodingKey(stringValue: key))
            }
        }
    }
}

private enum PFYTValue: Sendable {
    case bool(Bool)
    case number(Double)
    case text(String)
}

/// A started video: why it can't play, as the server says it.
struct PFYTStreamError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Calls

struct PFYouTubeAPI {

    let client: JellyfinClient

    static let pageSize = 24

    private func path(_ rest: String) -> String { "/PirateFin/YouTube/\(rest)" }

    private func get<T: Decodable & Sendable>(_ rest: String, _ query: [(String, String?)] = []) async throws -> T {
        try await client.send(Request<T>(path: path(rest), method: "GET", query: query)).value
    }

    private func post<T: Decodable & Sendable>(_ rest: String, query: [(String, String?)] = [], body: [String: PFYTValue]? = nil) async throws -> T {
        if let body {
            return try await client.send(Request<T>(path: path(rest), method: "POST", query: query, body: PFYTBody(values: body))).value
        }
        return try await client.send(Request<T>(path: path(rest), method: "POST", query: query)).value
    }

    private func send(_ method: String, _ rest: String, body: [String: PFYTValue]? = nil) async throws {
        if let body {
            _ = try await client.send(Request<Void>(path: path(rest), method: HTTPMethod(rawValue: method), body: PFYTBody(values: body)))
        } else {
            _ = try await client.send(Request<Void>(path: path(rest), method: HTTPMethod(rawValue: method)))
        }
    }

    func status() async throws -> PFYTStatus { try await get("Status") }

    func feed(startIndex: Int) async throws -> PFYTFeedPage {
        try await get("Feed", [("startIndex", "\(startIndex)"), ("limit", "\(Self.pageSize)")])
    }

    /// Tells the server the user is looking; whether new videos wait behind Refresh.
    func visit() async -> Bool {
        let result: PFYTState? = try? await post("Visit")
        return result?.hasNewVideos ?? false
    }

    func refresh() async throws { try await send("POST", "Refresh") }

    /// Pull to refresh: the server asks YouTube now (at most once a minute) and answers once the newest are in.
    func pullRefresh() async throws {
        _ = try await client.send(Request<Void>(path: path("Refresh"), method: .post, query: [("pull", "true")]))
    }

    func video(_ id: String) async throws -> PFYTVideoDetails { try await get("Videos/\(id)") }

    func upNext(_ video: PFYTVideo) async throws -> [PFYTVideo] {
        try await get("Videos/\(video.id)/UpNext", [("channelId", video.channelId)])
    }

    func description(_ id: String) async -> String {
        let result: PFYTState? = try? await get("Videos/\(id)/Description")
        return result?.description ?? ""
    }

    func search(_ query: String) async throws -> PFYTSearchResult {
        try await get("Search", [("query", query.trimmingCharacters(in: .whitespaces))])
    }

    func channel(_ id: String) async throws -> PFYTChannel { try await get("Channels/\(id)") }

    func channelVideos(_ id: String, pageToken: String?) async throws -> PFYTChannelVideos {
        try await get("Channels/\(id)/Videos", pageToken.map { [("pageToken", $0)] } ?? [])
    }

    /// Starts the stream and gives the address to play (the token in it is the permission).
    func startStream(_ id: String) async throws -> URL {
        do {
            let stream: PFYTStream = try await post("Videos/\(id)/Stream")
            guard let url = URL(string: stream.url, relativeTo: baseURL) else { throw PFYTStreamError(message: "This video can't be played.") }
            return url.absoluteURL
        } catch let APIError.unacceptableStatusCode(code) where code == 400 {
            throw PFYTStreamError(message: "This video can't be played right now.")
        }
    }

    /// The server's address with a trailing slash, so relative stream paths land under it.
    private var baseURL: URL {
        let url = client.configuration.url
        return url.absoluteString.hasSuffix("/") ? url : url.appendingPathComponent("")
    }

    func saveProgress(_ video: PFYTVideo, position: Double, duration: Double) async {
        try? await send("POST", "Videos/\(video.id)/Progress", body: [
            "PositionSeconds": .number(position),
            "DurationSeconds": .number(duration),
            "ChannelId": .text(video.channelId),
        ])
    }

    func setWatched(_ id: String, _ watched: Bool, position: Double = 0) async throws {
        try await send("POST", "Videos/\(id)/Watched", body: ["Watched": .bool(watched), "PositionSeconds": .number(position)])
    }

    /// Subscribes or unsubscribes in PirateFin (never the YouTube account); the new state.
    func setSubscribed(_ channelId: String, _ subscribed: Bool) async throws -> Bool {
        let result: PFYTState = try await client.send(Request<PFYTState>(
            path: path("Channels/\(channelId)/Subscription"),
            method: subscribed ? "POST" : "DELETE"
        )).value
        return result.subscribed
    }

    /// "Don't recommend channel"; whether it was subscribed (for Undo).
    func notRecommend(_ channelId: String, title: String) async throws -> Bool {
        let result: PFYTState = try await post("Channels/\(channelId)/NotRecommended", query: [("title", title)])
        return result.subscribed
    }

    func recommend(_ channelId: String) async throws { try await send("DELETE", "Channels/\(channelId)/NotRecommended") }

    func download(_ id: String) async throws { try await send("POST", "Videos/\(id)/Download") }

    func deleteDownload(_ id: String) async throws { try await send("DELETE", "Videos/\(id)/Download") }

    /// Kids profiles this user adds channels for (parents and admins).
    func kids() async -> [PFYTKid] { (try? await get("Kids", [("details", "false")])) ?? [] }

    func setKidChannel(kid: String, channel: String, _ add: Bool) async throws {
        try await send(add ? "POST" : "DELETE", "Kids/\(kid)/Channels/\(channel)")
    }

    // Linking

    func startGoogleLink() async throws -> PFYTDeviceCode { try await post("Link/Google") }

    /// pending, linked, denied or expired.
    func pollGoogleLink() async throws -> String {
        let result: PFYTState = try await post("Link/Google/Poll")
        return result.state
    }

    func linkChannel(_ channel: String) async throws { try await send("POST", "Link/Channel", body: ["Channel": .text(channel)]) }
}

// MARK: - Formats (as web)

enum PFYTFormat {

    /// 1234 → "1.2K", 3400000 → "3.4M".
    static func count(_ count: Int) -> String {
        for (size, suffix) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where Double(count) >= size {
            let value = Double(count) / size
            let text = value >= 10 ? String(Int(value)) : String(format: "%g", (value * 10).rounded(.down) / 10)
            return text + suffix
        }
        return String(max(0, count))
    }

    /// "3 days ago".
    static func age(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        for (size, name) in [(365 * 86400.0, "year"), (30 * 86400.0, "month"), (7 * 86400.0, "week"), (86400.0, "day"), (3600.0, "hour"), (60.0, "minute")]
            where seconds >= size
        {
            let value = Int(seconds / size)
            return "\(value) \(name)\(value == 1 ? "" : "s") ago"
        }
        return "just now"
    }

    /// 75 → "1:15", 3725 → "1:02:05".
    static func duration(_ total: Int) -> String {
        let s = max(0, total)
        let hours = s / 3600
        let minutes = s % 3600 / 60
        let seconds = s % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}
