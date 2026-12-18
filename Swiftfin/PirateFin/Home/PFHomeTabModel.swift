//
// PirateFin for iOS. Everything one Movies / Shows / Anime tab shows (port of Google TV's HomeTabModel):
// billboard slides, Recently Released (New for movies), Popular, Recently Added, Next Up, Continue Watching,
// three genre rows and Refresh.
//

import Foundation
import SwiftUI

struct PFHomeRow: Identifiable {

    let key: String
    let title: String
    var isContinue = false
    /// nil while loading.
    var items: [PFItem]?

    var id: String { key }
}

struct PFSlide: Identifiable {

    enum Kind: String {
        case resume = "Continue"
        case nextEpisode = "Next Episode"
        case newEpisode = "New Episode"
        case newest = ""
    }

    let kind: Kind
    /// The title (series or movie) the slide shows.
    let item: PFItem
    /// What Play starts (an episode for series).
    let playItem: PFItem
    let badge: String

    var id: String { item.id }
}

@MainActor
final class PFHomeTabModel: ObservableObject {

    let library: PFLibrary
    let libraryID: String
    let api: PFHomeAPI

    @Published
    private(set) var slides: [PFSlide]?
    @Published
    private(set) var rows: [PFHomeRow] = []
    @Published
    private(set) var canRefresh = false
    @Published
    private(set) var trailersEnabled = true

    private var popularSet = 0
    private var popularSets = 0
    private var genres: [PFNamedItem] = []
    private var ranking = PFGenreRanking()
    private var shownTop = Set<String>()
    private var shownDiscovery = Set<String>()
    private var loaded = false

    static let slideCount = 8
    private static let rowLimit = 24

    init(library: PFLibrary, libraryID: String, api: PFHomeAPI) {
        self.library = library
        self.libraryID = libraryID
        self.api = api

        var rows = [
            PFHomeRow(key: "newest", title: library.isMovies ? "New \(library.title)" : "Recently Released \(library.title)"),
            PFHomeRow(key: "popular", title: "Popular \(library.title)"),
            PFHomeRow(key: "recent", title: "Recently Added \(library.title)"),
            PFHomeRow(key: "nextUp", title: "Next Up", isContinue: true),
        ]
        if !library.isMovies {
            rows.append(PFHomeRow(key: "resume", title: "Continue Watching", isContinue: true))
        }
        self.rows = rows
    }

    // MARK: - Loading

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        load()
    }

    func load() {
        Task { await loadSlides() }
        Task { trailersEnabled = await api.heroTrailersEnabled() }
        loadRow("newest") { [api, library] in try await api.newest(library: library, limit: 20) }
        loadPopular()
        loadRow("recent") { [api, libraryID] in try await api.latest(libraryID: libraryID, limit: 16) }
        loadWatching()
        Task {
            async let genres = try? api.libraryGenres(libraryID: libraryID, itemType: library.itemType)
            async let ranking = try? api.genreRanking(library: library)
            self.genres = await genres ?? []
            self.ranking = await ranking ?? PFGenreRanking()
            pickGenreRows()
        }
    }

    /// After playback or a pull-to-refresh: what's being watched has changed.
    func reloadWatching() async {
        loadWatching()
        await loadSlides()
    }

    /// Refresh: the next 10 popular titles (looping) and the next genres down the ranking.
    func refresh() {
        if popularSets > 0 { popularSet = (popularSet + 1) % popularSets }
        loadPopular()
        pickGenreRows()
    }

    /// Removes a title from Continue Watching and Next Up (until it's played again).
    func hideFromContinueWatching(_ item: PFItem) {
        let titleID = item.titleId
        for index in rows.indices where rows[index].isContinue {
            rows[index].items = rows[index].items?.filter { $0.titleId != titleID }
        }
        slides = slides?.filter { $0.kind == .newest || $0.item.id != titleID }
        Task { [api] in try? await api.hideFromContinueWatching(itemID: item.id) }
    }

    private func setItems(_ key: String, _ items: [PFItem]) {
        guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
        rows[index].items = items
    }

    private func loadRow(_ key: String, fetch: @escaping () async throws -> [PFItem]) {
        Task {
            let items = (try? await fetch()) ?? []
            setItems(key, items)
        }
    }

    private func loadPopular() {
        let set = popularSet
        Task {
            if let result = try? await api.popular(library: library, set: set) {
                popularSets = result.totalRecordCount
                setItems("popular", result.items)
            } else {
                setItems("popular", [])
            }
            updateCanRefresh()
        }
    }

    private func loadWatching() {
        let limit = Self.rowLimit
        loadRow("nextUp") { [api, library, libraryID] in
            let hidden = await api.hiddenFromContinueWatching()
            let items = library.isMovies
                ? try await api.resume(libraryID: libraryID, limit: limit * 3)
                : try await api.nextUp(libraryID: libraryID, limit: limit, cutoffDays: 365, disableFirstEpisode: false)
            return Array(Self.onePerTitle(items.filter { !$0.isHidden(in: hidden) }).prefix(limit))
        }
        if !library.isMovies {
            loadRow("resume") { [api, libraryID] in
                let hidden = await api.hiddenFromContinueWatching()
                let items = try await api.resume(libraryID: libraryID, limit: limit * 3)
                return Array(Self.onePerTitle(items.filter { !$0.isHidden(in: hidden) }).prefix(limit))
            }
        }
    }

    private func pickGenreRows() {
        let picked = PFGenrePicker.pick(
            libraryGenres: genres,
            ranked: ranking.genres,
            discovery: ranking.discovery,
            shownTop: &shownTop,
            shownDiscovery: &shownDiscovery
        )
        rows.removeAll { $0.key.hasPrefix("genre-") }
        for genre in picked {
            let key = "genre-\(genre.id)"
            rows.append(PFHomeRow(key: key, title: genre.name))
            loadRow(key) { [api, libraryID, library] in
                try await api.items(
                    libraryID: libraryID,
                    itemType: library.itemType,
                    limit: Self.rowLimit,
                    extra: [("genreIds", genre.id), ("sortBy", "Random")]
                )
            }
        }
        updateCanRefresh()
    }

    private func updateCanRefresh() {
        canRefresh = rows.contains { $0.key.hasPrefix("genre-") } || popularSets >= 2
    }

    // MARK: - Billboard

    /// What the profile is watching (in progress, then next episodes), then new episodes of followed seasons,
    /// then the newest titles; one slide per title, up to 8.
    private func loadSlides() async {
        let isSeries = !library.isMovies
        let count = Self.slideCount
        async let resume = (try? api.resume(libraryID: libraryID, limit: count * 3)) ?? []
        async let nextUp: [PFItem] = isSeries
            ? ((try? api.nextUp(libraryID: libraryID, limit: count, cutoffDays: 30, disableFirstEpisode: true)) ?? [])
                .filter { !$0.isWaiting }
            : []
        async let newEpisodes: [PFItem] = isSeries ? ((try? api.newSubscribedEpisodes(library: library, limit: count)) ?? []) : []
        async let newest = (try? api.items(
            libraryID: libraryID,
            itemType: library.itemType,
            limit: count * 2,
            extra: [("imageTypes", "Backdrop"), ("sortBy", "DateCreated"), ("sortOrder", "Descending")]
        )) ?? []
        async let hidden = api.hiddenFromContinueWatching()

        let resumeItems = await resume
        let nextUpItems = await nextUp
        let newEpisodeItems = await newEpisodes
        let newestItems = await newest
        let hiddenIDs = await hidden

        let episodes = (resumeItems + nextUpItems + newEpisodeItems).filter(\.isEpisode)
        let seriesIDs = Array(Set(episodes.compactMap(\.seriesId)))
        let series = (try? await api.items(ids: seriesIDs)) ?? []
        let seriesByID = Dictionary(series.map { ($0.normalizedID, $0) }, uniquingKeysWith: { first, _ in first })

        var result: [PFSlide] = []
        var seen = Set<String>()

        func add(_ kind: PFSlide.Kind, _ playItem: PFItem) {
            guard result.count < count else { return }
            let titleKey = playItem.titleId.lowercased().replacingOccurrences(of: "-", with: "")
            guard !seen.contains(titleKey) else { return }
            let item: PFItem
            if playItem.isEpisode {
                guard let found = seriesByID[titleKey] else { return }
                item = found
            } else {
                item = playItem
            }
            seen.insert(titleKey)
            result.append(PFSlide(kind: kind, item: item, playItem: playItem, badge: Self.badge(kind, playItem)))
        }

        resumeItems.filter { !$0.isHidden(in: hiddenIDs) }.forEach { add(.resume, $0) }
        nextUpItems.filter { !$0.isHidden(in: hiddenIDs) }.forEach { add(.nextEpisode, $0) }
        newEpisodeItems.forEach { add(.newEpisode, $0) }
        newestItems.forEach { add(.newest, $0) }
        slides = result
    }

    // MARK: - Helpers

    /// Keeps the first item per title (sort before calling); movies stay as they are.
    nonisolated static func onePerTitle(_ items: [PFItem]) -> [PFItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.titleId).inserted }
    }

    /// The badge of a slide, e.g. "Continue · S1:E3 – Pilot · 23 min left".
    nonisolated static func badge(_ kind: PFSlide.Kind, _ playItem: PFItem) -> String {
        guard kind != .newest else { return "" }
        var parts = [kind.rawValue]
        if playItem.isEpisode {
            let number = playItem.episodeNumber
            let name = playItem.name.isEmpty ? "" : " – \(playItem.name)"
            parts.append(number.isEmpty ? playItem.name : number + name)
        }
        if kind == .resume { parts.append(playItem.timeLeft) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Picks a tab's genre rows (web genrePicker.pickGenres): two of the profile's most watched genres (weighted by
/// titles watched, from the next 4 not shown yet) and one discovery genre other profiles watch a lot. Without
/// enough history, random genres of the library.
enum PFGenrePicker {

    static func pick(
        libraryGenres: [PFNamedItem],
        ranked: [PFRankedGenre],
        discovery: [PFRankedGenre],
        shownTop: inout Set<String>,
        shownDiscovery: inout Set<String>
    ) -> [PFNamedItem] {
        let topRows = 2
        let window = 4
        var byName: [String: PFNamedItem] = [:]
        for genre in libraryGenres { byName[genre.name.lowercased()] = genre }

        func inLibrary(_ genres: [PFRankedGenre]) -> [(PFNamedItem, Int)] {
            genres.compactMap { ranked in byName[ranked.name.lowercased()].map { ($0, max(ranked.titles, 1)) } }
        }

        var picked: [PFNamedItem] = []

        let rankedOptions = inLibrary(ranked)
        var remaining = rankedOptions.filter { !shownTop.contains($0.0.id) }
        if remaining.count < topRows, rankedOptions.count >= topRows {
            shownTop.removeAll()
            remaining = rankedOptions
        }
        var candidates = Array(remaining.prefix(window))
        while picked.count < topRows, !candidates.isEmpty {
            let total = candidates.reduce(0) { $0 + $1.1 }
            var roll = Double.random(in: 0 ..< Double(max(total, 1)))
            var chosenIndex = candidates.count - 1
            for (index, candidate) in candidates.enumerated() {
                roll -= Double(candidate.1)
                if roll < 0 {
                    chosenIndex = index
                    break
                }
            }
            let choice = candidates.remove(at: chosenIndex)
            picked.append(choice.0)
            shownTop.insert(choice.0.id)
        }

        let discoveryOptions = inLibrary(discovery).map(\.0).filter { !picked.contains($0) }
        var nextDiscovery = discoveryOptions.first { !shownDiscovery.contains($0.id) }
        if nextDiscovery == nil, let first = discoveryOptions.first {
            shownDiscovery.removeAll()
            nextDiscovery = first
        }
        if let nextDiscovery {
            picked.append(nextDiscovery)
            shownDiscovery.insert(nextDiscovery.id)
        }

        while picked.count < topRows + 1 {
            let unused = libraryGenres.filter { !picked.contains($0) }
            let fresh = unused.filter { !shownTop.contains($0.id) && !shownDiscovery.contains($0.id) }
            guard let choice = (fresh.isEmpty ? unused : fresh).randomElement() else { break }
            picked.append(choice)
            shownDiscovery.insert(choice.id)
        }
        return picked
    }
}
