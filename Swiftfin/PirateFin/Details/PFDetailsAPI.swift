//
// PirateFin for iOS. The requests behind the series / episode / movie pages and search (port of Google TV's DetailsApi
// and SearchApi). Items come back as PFItem, so PirateFin's fields (ReleaseStatus, BackupImageUrl…) are kept.
//

import Foundation
import Get
import JellyfinAPI

struct PFDownloadProgress: Decodable, Sendable {

    var playable = false
    var state = "None"
    var playableFill = 0.0
    var slow = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        playable = values.pfValue("Playable") ?? false
        state = values.pfValue("State") ?? "None"
        playableFill = values.pfValue("PlayableFill") ?? 0
        slow = values.pfValue("Slow") ?? false
    }

    /// What Play says while the download can't play yet; nil keeps its own label (web: getDownloadStateText).
    var stateText: String? {
        switch state {
        case "Queued": "Queued"
        case "Downloading": "Downloading"
        case "Stalled": "Stalled"
        case "Paused": "Paused"
        case "Failed": "Download failed"
        default: nil
        }
    }
}

struct PFChangeToken: Decodable, Equatable, Sendable {

    var item = ""
    var children = ""

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        item = values.pfValue("Item") ?? ""
        children = values.pfValue("Children") ?? ""
    }
}

struct PFRefreshResult: Decodable, Sendable {

    var seasonsAdded = 0
    var episodesAdded = 0

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        seasonsAdded = values.pfValue("SeasonsAdded") ?? 0
        episodesAdded = values.pfValue("EpisodesAdded") ?? 0
    }
}

struct PFResearchResult: Decodable, Sendable {

    var searching = 0
    var replaced = 0
    var skippedDownloading = 0

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        searching = values.pfValue("Searching") ?? 0
        replaced = values.pfValue("Replaced") ?? 0
        skippedDownloading = values.pfValue("SkippedDownloading") ?? 0
    }
}

/// A fallback release the user can pick when none of their release groups has the episode.
struct PFTorrentSource: Decodable, Hashable, Identifiable, Sendable {

    var index = 0
    var title = ""
    var seeders = 0
    var sizeBytes: Int64 = 0

    var id: Int { index }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        index = values.pfValue("Index") ?? 0
        title = values.pfValue("Title") ?? ""
        seeders = values.pfValue("Seeders") ?? 0
        sizeBytes = values.pfValue("SizeBytes") ?? 0
    }

    var sizeText: String? {
        guard sizeBytes > 0 else { return nil }
        let gb = Double(sizeBytes) / 1_073_741_824
        return gb >= 1 ? String(format: "%.1f GB", gb) : "\(Int((Double(sizeBytes) / 1_048_576).rounded())) MB"
    }
}

/// A Deep Search hit (Trakt / AniList / YTS); itemId is set when it's already in the library.
struct PFInternetResult: Decodable, Hashable, Identifiable, Sendable {

    var key = ""
    var library = ""
    var title = ""
    var year: Int?
    var overview: String?
    var imageUrl: String?
    var genres: [String] = []
    var itemId: String?

    var id: String { "deep-\(library)-\(key)" }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        key = values.pfValue("Key") ?? ""
        library = values.pfValue("Library") ?? ""
        title = values.pfValue("Title") ?? ""
        year = values.pfValue("Year")
        overview = values.pfValue("Overview")
        imageUrl = values.pfValue("ImageUrl")
        genres = values.pfValue("Genres") ?? []
        itemId = values.pfValue("ItemId")
    }
}

struct PFMyRequests: Decodable, Sendable {

    struct Entry: Decodable, Sendable {
        var itemId = ""
        var status = ""

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PFCodingKey.self)
            itemId = values.pfValue("ItemId") ?? ""
            status = values.pfValue("Status") ?? ""
        }
    }

    var requests: [Entry] = []
    var remaining: Int?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        requests = values.pfValue("Requests") ?? []
        remaining = values.pfValue("Remaining")
    }
}

private struct PFStorageStatus: Decodable, Sendable {

    var paused = false

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        paused = values.pfValue("Paused") ?? false
    }
}

private struct PFOpenResponse: Decodable, Sendable {

    var itemId = ""

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        itemId = values.pfValue("ItemId") ?? ""
    }
}

private struct PFOpenRequest: Encodable, Sendable {
    let library: String
    let key: String
    let query: String

    enum CodingKeys: String, CodingKey {
        case library = "Library"
        case key = "Key"
        case query = "Query"
    }
}

private struct PFCreateRequest: Encodable, Sendable {
    let itemId: String

    enum CodingKeys: String, CodingKey {
        case itemId = "ItemId"
    }
}

extension PFHomeAPI {

    static let detailFields = "Overview,Genres,ChildCount,PrimaryImageAspectRatio,LocalTrailerCount,MediaSourceCount,CanDelete,Taglines"

    private func send(_ method: String, _ path: String, query: [(String, String?)] = []) async throws {
        _ = try await client.send(Request<Void>(path: path, method: HTTPMethod(rawValue: method), query: query))
    }

    private func post<T: Decodable & Sendable>(_ path: String, query: [(String, String?)] = []) async throws -> T {
        try await client.send(Request<T>(path: path, method: "POST", query: query)).value
    }

    // MARK: - Items

    func item(_ id: String) async throws -> PFItem {
        try await get("/Users/\(userID)/Items/\(id)")
    }

    func seasons(seriesID: String) async throws -> [PFItem] {
        let result: PFItemsResult = try await get("/Shows/\(seriesID)/Seasons", [("userId", userID), ("fields", Self.detailFields)])
        return result.items
    }

    func episodes(seriesID: String, seasonID: String) async throws -> [PFItem] {
        let result: PFItemsResult = try await get("/Shows/\(seriesID)/Episodes", [
            ("userId", userID), ("seasonId", seasonID), ("fields", Self.detailFields),
        ])
        return result.items
    }

    func similar(_ id: String) async throws -> [PFItem] {
        let result: PFItemsResult = try await get("/Items/\(id)/Similar", [("userId", userID), ("limit", "12"), ("fields", Self.detailFields)])
        return result.items
    }

    /// Where Play starts on a series: the episode in progress, else the next one after the last watched.
    func startEpisode(seriesID: String) async -> PFItem? {
        let resume: PFItemsResult? = try? await get("/UserItems/Resume", [
            ("userId", userID), ("parentId", seriesID), ("mediaTypes", "Video"), ("limit", "5"),
            ("fields", Self.detailFields), ("enableTotalRecordCount", "false"),
        ])
        if let latest = resume?.items.max(by: { ($0.userData?.lastPlayedDate ?? .distantPast) < ($1.userData?.lastPlayedDate ?? .distantPast) }) {
            return latest
        }
        let next: PFItemsResult? = try? await get("/Shows/NextUp", [
            ("userId", userID), ("seriesId", seriesID), ("limit", "1"), ("fields", Self.detailFields),
            ("enableResumable", "true"), ("disableFirstEpisode", "false"), ("enableRewatching", "false"),
            ("enableTotalRecordCount", "false"),
        ])
        return next?.items.first
    }

    // MARK: - PirateFin

    func changeToken(_ id: String) async throws -> PFChangeToken { try await get("/PirateFin/Items/\(id)/ChangeToken") }

    func downloadStatus(_ id: String) async throws -> PFDownloadProgress { try await get("/PirateFin/Items/\(id)/DownloadStatus") }

    /// A season being looked at gets its episodes' sources searched next.
    func searchFirst(_ seasonID: String) async throws { try await send("POST", "/PirateFin/Items/\(seasonID)/SearchFirst") }

    /// Looks the series up on Trakt / AniList and adds the missing seasons and episodes.
    func refreshFromInternet(_ id: String) async throws -> PFRefreshResult { try await post("/PirateFin/Items/\(id)/Refresh") }

    func sources(_ id: String) async throws -> [PFTorrentSource] { try await get("/PirateFin/Items/\(id)/Sources") }

    func selectSource(_ id: String, index: Int) async throws { try await send("POST", "/PirateFin/Items/\(id)/Sources/\(index)") }

    /// Subscribes a season (anime: in Dub or Sub) or unsubscribes it.
    func setSubscribed(_ id: String, _ subscribed: Bool, language: String?) async throws {
        try await send(subscribed ? "POST" : "DELETE", "/PirateFin/Items/\(id)/Subscription",
                       query: subscribed ? [("language", language)] : [])
    }

    func defaultSubscriptionLanguage() async -> String {
        (try? await get("/PirateFin/Subscriptions/DefaultLanguage") as String) ?? "Sub"
    }

    func isStoragePaused(_ id: String) async -> Bool {
        let status: PFStorageStatus? = try? await get("/PirateFin/Items/\(id)/StorageStatus")
        return status?.paused ?? false
    }

    func myRequests() async -> PFMyRequests? { try? await get("/PirateFin/Requests/Mine") }

    func createRequest(_ id: String) async throws {
        _ = try await client.send(Request<Void>(path: "/PirateFin/Requests", method: "POST", body: PFCreateRequest(itemId: id)))
    }

    /// "Research Candidates": forgets the releases found so far and searches again.
    func research(_ id: String, replaceDownloaded: Bool) async throws -> PFResearchResult {
        try await post("/PirateFin/Items/\(id)/Research", query: [("replaceDownloaded", replaceDownloaded ? "true" : "false")])
    }

    /// Admins: deletes a PirateFin series, season or episode with its files and downloads.
    func deleteFromLibrary(_ id: String) async throws { try await send("DELETE", "/PirateFin/Items/\(id)/Library") }

    func setPlayed(_ id: String, _ played: Bool) async throws {
        try await send(played ? "POST" : "DELETE", "/UserPlayedItems/\(id)", query: [("userId", userID)])
    }

    // MARK: - Search

    /// Library shows, anime and movies matching the term; with none, 21 suggestions (favourites first, then random).
    func searchLibrary(_ term: String) async throws -> [PFItem] {
        let suggestions = term.isEmpty
        var query: [(String, String?)] = [
            ("userId", userID), ("includeItemTypes", "Series,Movie"), ("recursive", "true"),
            ("limit", suggestions ? "21" : "200"), ("imageTypeLimit", "1"), ("enableImageTypes", "Primary"),
            ("fields", "Genres"), ("enableTotalRecordCount", "false"),
        ]
        if suggestions { query.append(("sortBy", "IsFavoriteOrLiked,Random")) } else { query.append(("searchTerm", term)) }
        let result: PFItemsResult = try await get("/Items", query)
        return result.items
    }

    /// Deep Search in one library (Trakt / AniList / YTS).
    func deepSearch(library: String, query: String) async throws -> [PFInternetResult] {
        try await get("/PirateFin/Search", [("library", library), ("query", query)])
    }

    /// Adds a Deep Search result to the library (or completes it); its item id.
    func openSearchResult(_ result: PFInternetResult, query: String) async throws -> String {
        let response: PFOpenResponse = try await client.send(Request<PFOpenResponse>(
            path: "/PirateFin/Search/Open",
            method: "POST",
            body: PFOpenRequest(library: result.library, key: result.key, query: query)
        )).value
        return response.itemId
    }

    // MARK: - Images

    /// An episode's own still, else its series' backdrop, else PirateFin's backup image (placeholders).
    func still(_ item: PFItem) -> URL? {
        if let tag = item.imageTags["Primary"] { return image(item.id, "Primary", tag, maxWidth: 480) }
        if let tag = item.imageTags["Thumb"] { return image(item.id, "Thumb", tag, maxWidth: 480) }
        if let backup = item.backupImageUrl.flatMap(URL.init(string:)) { return backup }
        if let seriesID = item.seriesId { return url("/Items/\(seriesID)/Images/Backdrop/0", [URLQueryItem(name: "maxWidth", value: "480")]) }
        return nil
    }

    /// Page art: the item's backdrop, an episode's still or its series' backdrop, else the backup image.
    func pageBackdrop(_ item: PFItem) -> URL? {
        if let tag = item.backdropImageTags.first { return image(item.id, "Backdrop", tag, maxWidth: 1280) }
        if item.isEpisode, let tag = item.imageTags["Primary"] { return image(item.id, "Primary", tag, maxWidth: 1280) }
        if let id = item.parentBackdropItemId, let tag = item.parentBackdropImageTags.first { return image(id, "Backdrop", tag, maxWidth: 1280) }
        if let tag = item.imageTags["Thumb"] { return image(item.id, "Thumb", tag, maxWidth: 1280) }
        if let backup = item.backupImageUrl.flatMap(URL.init(string:)) { return backup }
        if let tag = item.imageTags["Primary"] { return image(item.id, "Primary", tag, maxWidth: 1280) }
        return nil
    }
}
