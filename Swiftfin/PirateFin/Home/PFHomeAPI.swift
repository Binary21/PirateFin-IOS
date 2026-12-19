//
// PirateFin for iOS. The requests behind a Movies / Shows / Anime tab (port of Google TV's HomeApi and web
// pirateFinTab.ts / hero.ts).
//

import Foundation
import Get
import JellyfinAPI

/// The libraries behind the home tabs, matched to the server's libraries by name.
enum PFLibrary: String, CaseIterable, Identifiable, Sendable {
    case movies = "Movies"
    case shows = "Shows"
    case anime = "Anime"

    var id: String { rawValue }
    var title: String { rawValue }
    var isMovies: Bool { self == .movies }
    var itemType: String { isMovies ? "Movie" : "Series" }
}

struct PFHomeAPI {

    let client: JellyfinClient
    let userID: String
    let accessToken: String

    static let fields = "Overview,Genres,ChildCount,PrimaryImageAspectRatio,LocalTrailerCount,DateCreated,MediaSourceCount"
    static let imageTypes = "Primary,Backdrop,Thumb,Logo"

    // MARK: - Plumbing

    private func get<T: Decodable & Sendable>(_ path: String, _ query: [(String, String?)] = []) async throws -> T {
        try await client.send(Request<T>(path: path, method: "GET", query: query)).value
    }

    // MARK: - Tabs

    /// Which of Movies / Shows / Anime this profile can open, with each library's id.
    func libraries() async throws -> [(PFLibrary, String)] {
        let views: PFNamedItemsResult = try await get("/UserViews", [("userId", userID)])
        return PFLibrary.allCases.compactMap { library in
            guard let view = views.items.first(where: { $0.name.caseInsensitiveCompare(library.title) == .orderedSame })
            else { return nil }
            return (library, view.id)
        }
    }

    // MARK: - Rows

    /// Episodes and movies the profile stopped part way through, most recently played first.
    func resume(libraryID: String, limit: Int) async throws -> [PFItem] {
        let result: PFItemsResult = try await get("/UserItems/Resume", [
            ("userId", userID), ("parentId", libraryID), ("mediaTypes", "Video"), ("limit", "\(limit)"),
            ("fields", Self.fields), ("imageTypeLimit", "1"), ("enableImageTypes", Self.imageTypes),
            ("enableTotalRecordCount", "false"),
        ])
        return result.items.sorted { ($0.userData?.lastPlayedDate ?? .distantPast) > ($1.userData?.lastPlayedDate ?? .distantPast) }
    }

    func nextUp(libraryID: String, limit: Int, cutoffDays: Int, disableFirstEpisode: Bool) async throws -> [PFItem] {
        let cutoff = Date().addingTimeInterval(-Double(cutoffDays) * 86400)
        let result: PFItemsResult = try await get("/Shows/NextUp", [
            ("userId", userID), ("parentId", libraryID), ("limit", "\(limit)"), ("fields", Self.fields),
            ("imageTypeLimit", "1"), ("enableImageTypes", Self.imageTypes), ("enableTotalRecordCount", "false"),
            ("disableFirstEpisode", disableFirstEpisode ? "true" : "false"),
            ("nextUpDateCutoff", PFDate.iso(cutoff)), ("enableResumable", "false"), ("enableRewatching", "false"),
        ])
        return result.items
    }

    /// Movies or series of the library, e.g. by genre or newest first.
    func items(libraryID: String, itemType: String, limit: Int, extra: [(String, String?)]) async throws -> [PFItem] {
        let result: PFItemsResult = try await get("/Items", [
            ("userId", userID), ("parentId", libraryID), ("recursive", "true"), ("includeItemTypes", itemType),
            ("limit", "\(limit)"), ("fields", Self.fields), ("imageTypeLimit", "1"),
            ("enableImageTypes", Self.imageTypes), ("enableTotalRecordCount", "false"),
        ] + extra)
        return result.items
    }

    func items(ids: [String]) async throws -> [PFItem] {
        guard !ids.isEmpty else { return [] }
        let result: PFItemsResult = try await get("/Items", [
            ("userId", userID), ("ids", ids.joined(separator: ",")), ("fields", Self.fields),
            ("enableImageTypes", Self.imageTypes),
        ])
        return result.items
    }

    /// Recently Added: the newest additions, episodes grouped into their series.
    func latest(libraryID: String, limit: Int) async throws -> [PFItem] {
        try await get("/Items/Latest", [
            ("userId", userID), ("parentId", libraryID), ("limit", "\(limit)"), ("fields", Self.fields),
            ("imageTypeLimit", "1"), ("enableImageTypes", Self.imageTypes), ("groupItems", "true"),
        ])
    }

    /// Recently Released / New: aired or released lately, with PirateFin's status.
    func newest(library: PFLibrary, limit: Int) async throws -> [PFItem] {
        let offsetMinutes = TimeZone.current.secondsFromGMT() / 60
        return try await get("/PirateFin/Newest", [
            ("library", library.title), ("limit", "\(limit)"), ("utcOffsetMinutes", "\(offsetMinutes)"),
            ("fields", "PrimaryImageAspectRatio,Overview"),
        ])
    }

    /// One set of 10 of the Popular row; totalRecordCount is how many sets there are.
    func popular(library: PFLibrary, set: Int) async throws -> PFItemsResult {
        try await get("/PirateFin/Popular", [
            ("library", library.title), ("set", "\(set)"), ("setSize", "10"), ("fields", Self.fields),
        ])
    }

    /// The newest unwatched, playable episode of each followed series that aired in the last 7 days.
    func newSubscribedEpisodes(library: PFLibrary, limit: Int) async throws -> [PFItem] {
        try await get("/PirateFin/NewSubscribedEpisodes", [
            ("library", library.title), ("fields", Self.fields), ("limit", "\(limit)"),
        ])
    }

    func genreRanking(library: PFLibrary) async throws -> PFGenreRanking {
        try await get("/PirateFin/Users/\(userID)/Genres", [("library", library.title)])
    }

    /// The library's genres that have titles of `itemType`.
    func libraryGenres(libraryID: String, itemType: String) async throws -> [PFNamedItem] {
        let result: PFNamedItemsResult = try await get("/Genres", [
            ("userId", userID), ("parentId", libraryID), ("includeItemTypes", itemType), ("sortBy", "SortName"),
        ])
        return result.items
    }

    /// Titles the profile removed from Continue Watching (by item or series id).
    func hiddenFromContinueWatching() async -> Set<String> {
        let ids: [String]? = try? await get("/PirateFin/Users/Me/ContinueWatching/Hidden")
        return Set((ids ?? []).map { $0.lowercased().replacingOccurrences(of: "-", with: "") })
    }

    /// Removes a movie or series (or an episode's series) from Continue Watching and Next Up until played again.
    func hideFromContinueWatching(itemID: String) async throws {
        let request = Request<Void>(
            path: "/PirateFin/Users/Me/ContinueWatching/Hide",
            method: "POST",
            body: PFHideBody(itemId: itemID)
        )
        _ = try await client.send(request)
    }

    // MARK: - Billboard trailers

    /// The first local trailer of a title (PirateFin saves one next to downloaded titles), or nil.
    func localTrailerID(itemID: String) async -> String? {
        let trailers: [PFItem]? = try? await get("/Users/\(userID)/Items/\(itemID)/LocalTrailers")
        return trailers?.first?.id
    }

    /// The trailer file as is, signed so the player can fetch it.
    func trailerURL(trailerID: String) -> URL? {
        url("/Videos/\(trailerID)/stream.mp4", [
            URLQueryItem(name: "Static", value: "true"),
            URLQueryItem(name: "api_key", value: accessToken),
        ])
    }

    /// Whether the profile wants billboard trailers (web userSettings.enableHeroTrailers, on by default).
    func heroTrailersEnabled() async -> Bool {
        guard let prefs: PFDisplayPreferences = try? await get(
            "/DisplayPreferences/usersettings",
            [("userId", userID), ("client", "emby")]
        ) else { return true }
        guard let value = prefs.customPrefs["enableHeroTrailers"] ?? nil else { return true }
        return value.caseInsensitiveCompare("true") == .orderedSame
    }

    // MARK: - Images

    private func url(_ path: String, _ query: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: client.configuration.url, resolvingAgainstBaseURL: false) else { return nil }
        let base = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = base + path
        components.queryItems = query
        return components.url
    }

    private func image(_ id: String, _ type: String, _ tag: String, maxWidth: Int) -> URL? {
        url("/Items/\(id)/Images/\(type)", [
            URLQueryItem(name: "tag", value: tag),
            URLQueryItem(name: "quality", value: "90"),
            URLQueryItem(name: "maxWidth", value: "\(maxWidth)"),
        ])
    }

    /// Wide card art: the title's thumb or backdrop, an episode's own still, else its series' backdrop,
    /// else the poster, else PirateFin's backup image.
    func cardImage(_ item: PFItem) -> URL? {
        if let tag = item.imageTags["Thumb"] { return image(item.id, "Thumb", tag, maxWidth: 640) }
        if let tag = item.backdropImageTags.first { return image(item.id, "Backdrop", tag, maxWidth: 640) }
        if item.isEpisode, let tag = item.imageTags["Primary"] { return image(item.id, "Primary", tag, maxWidth: 640) }
        if item.isEpisode, let seriesID = item.seriesId { return url("/Items/\(seriesID)/Images/Backdrop/0", [
            URLQueryItem(name: "maxWidth", value: "640"),
        ]) }
        if let tag = item.imageTags["Primary"] { return image(item.id, "Primary", tag, maxWidth: 640) }
        return item.backupImageUrl.flatMap { URL(string: $0) }
    }

    /// Billboard art: the series' backdrop, else its thumb, else the episode's still.
    func backdrop(_ item: PFItem, playItem: PFItem) -> URL? {
        if let tag = item.backdropImageTags.first { return image(item.id, "Backdrop", tag, maxWidth: 1280) }
        if let tag = item.imageTags["Thumb"] { return image(item.id, "Thumb", tag, maxWidth: 1280) }
        if playItem.id != item.id, let tag = playItem.imageTags["Primary"] {
            return image(playItem.id, "Primary", tag, maxWidth: 1280)
        }
        return item.backupImageUrl.flatMap { URL(string: $0) }
    }

    /// Poster art (2:3): the movie's or series' poster; an episode shows its series' poster.
    func poster(_ item: PFItem, maxWidth: Int = 320) -> URL? {
        if item.isEpisode, let seriesID = item.seriesId {
            if let tag = item.seriesPrimaryImageTag { return image(seriesID, "Primary", tag, maxWidth: maxWidth) }
            return url("/Items/\(seriesID)/Images/Primary", [URLQueryItem(name: "maxWidth", value: "\(maxWidth)")])
        }
        if let tag = item.imageTags["Primary"] { return image(item.id, "Primary", tag, maxWidth: maxWidth) }
        return item.backupImageUrl.flatMap { URL(string: $0) }
    }

    func logo(_ item: PFItem) -> URL? {
        if let tag = item.imageTags["Logo"] { return image(item.id, "Logo", tag, maxWidth: 600) }
        if let tag = item.parentLogoImageTag, let id = item.parentLogoItemId { return image(id, "Logo", tag, maxWidth: 600) }
        return nil
    }
}

private struct PFHideBody: Encodable, Sendable {

    let itemId: String

    enum CodingKeys: String, CodingKey {
        case itemId = "ItemId"
    }
}

private struct PFDisplayPreferences: Decodable, Sendable {

    var customPrefs: [String: String?] = [:]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        customPrefs = values.pfValue("CustomPrefs") ?? [:]
    }
}

extension PFItem {

    /// Ids from the server come with or without dashes; compare them this way.
    var normalizedID: String { id.lowercased().replacingOccurrences(of: "-", with: "") }

    var normalizedSeriesID: String? { seriesId?.lowercased().replacingOccurrences(of: "-", with: "") }

    func isHidden(in hidden: Set<String>) -> Bool {
        hidden.contains(normalizedID) || (normalizedSeriesID.map { hidden.contains($0) } ?? false)
    }
}
