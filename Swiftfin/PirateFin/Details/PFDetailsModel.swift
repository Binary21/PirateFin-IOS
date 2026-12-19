//
// PirateFin for iOS. One title page (port of Google TV's DetailsModel, web: controllers/itemDetails). A series (or a
// season or episode opened from a row) gets the series page: Play, the season menu and that season's episodes, each
// with its PirateFin status. An episode opened from the list, or a movie, gets its own page whose Play follows the
// download until it can play, and lists releases to pick when the usual uploaders had nothing.
//

import Foundation
import SwiftUI

/// Play: ready, or waiting (label, red fill 0…1).
enum PFPlayButtonState: Equatable {
    case ready(String)
    case waiting(String, Double?)

    var label: String {
        switch self {
        case let .ready(label), let .waiting(label, _): label
        }
    }
}

struct PFMenuEntry: Identifiable {
    let id = UUID()
    let title: String
    var detail: String?
    var systemImage: String?
    var destructive = false
    let action: () -> Void
}

enum PFDetailsDialog: Identifiable {
    case message(title: String, text: String)
    case confirm(title: String, text: String, confirmText: String, action: () -> Void)
    case menu(title: String, entries: [PFMenuEntry])

    var id: String {
        switch self {
        case let .message(title, _), let .confirm(title, _, _, _), let .menu(title, _): title
        }
    }
}

@MainActor
final class PFDetailsModel: ObservableObject {

    @Published
    private(set) var item: PFItem?
    @Published
    private(set) var failed = false
    @Published
    private(set) var play: PFPlayButtonState?
    @Published
    var dialog: PFDetailsDialog?
    @Published
    var toast: String?
    @Published
    private(set) var busy = false

    // Series page
    @Published
    private(set) var seasons: [PFItem] = []
    @Published
    private(set) var selectedSeasonID: String?
    @Published
    private(set) var episodes: [String: [PFItem]] = [:]
    @Published
    private(set) var startEpisode: PFItem?

    // Episode / movie page
    @Published
    private(set) var moreItems: [PFItem] = []
    @Published
    private(set) var moreTitle = ""
    @Published
    private(set) var sources: [PFTorrentSource]?
    @Published
    private(set) var requestLabel: String?
    @Published
    private(set) var requestEnabled = false

    let api: PFHomeAPI
    let requestedID: String
    /// Show an episode on its own page; otherwise (Home rows) it opens its series on its season.
    let episodePage: Bool
    let isAdmin: Bool
    var isKids: Bool
    /// Plays an episode or movie (resuming unless fromStart).
    var playAction: (PFItem, Bool) -> Void = { _, _ in }
    /// Opens an episode or movie on its own page.
    var openAction: (String) -> Void = { _ in }
    var openSeriesAction: (String) -> Void = { _ in }
    var closeAction: () -> Void = {}

    private var preselectSeason: String?
    private var searchedFirst = Set<String>()
    private var followTask: Task<Void, Never>?
    private var followingID: String?
    private var watchTask: Task<Void, Never>?
    private var slowShown = false
    private var storageWarned = false

    init(api: PFHomeAPI, id: String, episodePage: Bool, isAdmin: Bool, isKids: Bool) {
        self.api = api
        self.requestedID = id
        self.episodePage = episodePage
        self.isAdmin = isAdmin
        self.isKids = isKids
    }

    var isSeriesPage: Bool { item?.type == "Series" }
    var selectedSeason: PFItem? { seasons.first { $0.id == selectedSeasonID } }
    var selectedEpisodes: [PFItem]? { selectedSeasonID.flatMap { episodes[$0] } }

    // MARK: - Loading

    func load() async {
        guard item == nil else {
            await reload()
            return
        }
        do {
            let requested = try await api.item(requestedID)
            let page: PFItem
            switch requested.type {
            case "Episode" where !episodePage && requested.seriesId != nil:
                preselectSeason = requested.seasonId
                page = try await api.item(requested.seriesId!)
            case "Season":
                preselectSeason = requested.id
                page = try await api.item(requested.seriesId ?? requested.id)
            default:
                page = requested
            }
            item = page
            if page.type == "Series" { await loadSeries(page) } else { await loadVideo(page, firstTime: true) }
            watchChanges()
        } catch {
            failed = true
        }
    }

    /// Back from the player or another page: watched state and downloads may have changed.
    func reload() async {
        guard let page = item else { return }
        if let fresh = try? await api.item(page.id) { item = fresh }
        if page.type == "Series" {
            await refreshSeasonsAndEpisodes()
            await updateStartEpisode()
        } else {
            updateVideoPlay()
            updateRequest()
        }
        watchChanges()
    }

    func stop() {
        followTask?.cancel()
        followTask = nil
        followingID = nil
        watchTask?.cancel()
    }

    // MARK: - Series page

    private func loadSeries(_ series: PFItem) async {
        async let startTask = api.startEpisode(seriesID: series.id)
        let list = (try? await api.seasons(seriesID: series.id)) ?? []
        let start = await startTask
        seasons = list
        let ids = Set(list.map(\.id))
        let selected = preselectSeason.flatMap { ids.contains($0) ? $0 : nil }
            ?? start?.seasonId.flatMap { ids.contains($0) ? $0 : nil }
            ?? list.first { ($0.indexNumber ?? 0) > 0 }?.id
            ?? list.first?.id
        if let selected { await selectSeason(selected) }
        useStartEpisode(start ?? firstEpisode(of: selected))
        moreTitle = "More Like This"
        moreItems = (try? await api.similar(series.id)) ?? []
    }

    /// Where Play starts when Jellyfin has no next episode: the season's first unwatched one, else its first.
    private func firstEpisode(of seasonID: String?) -> PFItem? {
        guard let seasonID, let list = episodes[seasonID] else { return nil }
        return list.first { !$0.isPlayed } ?? list.first
    }

    /// The season menu: the list below changes to that season's episodes.
    func selectSeason(_ seasonID: String) async {
        guard let series = item else { return }
        selectedSeasonID = seasonID
        // An internet series gets the season being looked at searched first (season-first).
        if series.isInternet, searchedFirst.insert(seasonID).inserted {
            Task { try? await api.searchFirst(seasonID) }
        }
        updateRequest()
        if episodes[seasonID] == nil, let list = try? await api.episodes(seriesID: series.id, seasonID: seasonID) {
            episodes[seasonID] = list
        }
        watchChanges()
    }

    private func refreshSeasonsAndEpisodes() async {
        guard let series = item else { return }
        if let list = try? await api.seasons(seriesID: series.id) { seasons = list }
        guard let seasonID = selectedSeasonID else { return }
        if let list = try? await api.episodes(seriesID: series.id, seasonID: seasonID) {
            // Other seasons are fetched again when picked.
            episodes = [seasonID: list]
        }
        updateRequest()
    }

    private func updateStartEpisode() async {
        guard let series = item else { return }
        let start = await api.startEpisode(seriesID: series.id)
        useStartEpisode(start ?? firstEpisode(of: selectedSeasonID))
    }

    private func useStartEpisode(_ episode: PFItem?) {
        let changed = startEpisode?.id != episode?.id
        startEpisode = episode
        if changed { stopFollowing() }
        guard let episode else {
            play = nil
            return
        }
        let label = "\(episode.isResumable ? "Resume" : "Play") \(episode.episodeNumber)".trimmingCharacters(in: .whitespaces)
        if episode.isAwaitingRelease {
            play = .waiting(seriesWaitText(episode), nil)
        } else if episode.isDownloadingVideo {
            if followingID != episode.id { follow(episode.id, label: label) }
            if changed || play == nil { play = .waiting(label, 0) }
        } else {
            play = .ready(label)
        }
    }

    private func seriesWaitText(_ episode: PFItem) -> String {
        if episode.releaseStatus == "Unaired", let air = episode.airDate {
            return "\(episode.episodeNumber) airs \(PFDate.airTime(air))"
        }
        return episode.statusText() ?? "Play"
    }

    func playTapped() {
        guard let page = item else { return }
        if page.type == "Series" {
            guard let episode = startEpisode else { return }
            if case .ready = play { playAction(episode, false) } else { openAction(episode.id) }
        } else if case .ready = play {
            playAction(page, false)
        }
    }

    func playFromStart() {
        guard let page = item else { return }
        playAction(page, true)
    }

    /// A tap on an episode in the list: plays it when it can, else opens its page (status, release picker).
    func episodeTapped(_ episode: PFItem) {
        if !episode.isAwaitingRelease, !episode.isDownloadingVideo {
            playAction(episode, false)
        } else {
            openAction(episode.id)
        }
    }

    func episodeMenu(_ episode: PFItem) -> [PFMenuEntry] {
        let playable = !episode.isAwaitingRelease && !episode.isDownloadingVideo
        var entries = [PFMenuEntry(title: "Episode details", systemImage: "info.circle") { [weak self] in self?.openAction(episode.id) }]
        if playable, episode.isResumable {
            entries.append(PFMenuEntry(title: "Play from the beginning", systemImage: "backward.end") { [weak self] in
                self?.playAction(episode, true)
            })
        }
        if playable || episode.isPlayed {
            entries.append(PFMenuEntry(title: episode.isPlayed ? "Mark as unwatched" : "Mark as watched",
                                       systemImage: episode.isPlayed ? "eye.slash" : "checkmark.circle") { [weak self] in
                    self?.setPlayed(episode, !episode.isPlayed)
                })
        }
        if episode.isPirateFinTv {
            entries.append(PFMenuEntry(title: "Research candidates", systemImage: "arrow.clockwise") { [weak self] in
                self?.researchCandidates(episode)
            })
        }
        if canDelete(episode) {
            entries.append(PFMenuEntry(title: "Delete episode", systemImage: "trash", destructive: true) { [weak self] in
                self?.deleteFromLibrary(episode)
            })
        }
        return entries
    }

    // MARK: - Subscribe (seasons)

    func canSubscribe(_ season: PFItem?) -> Bool {
        guard let season else { return false }
        return season.isSubscribed != nil && season.isInternet && !isKids
    }

    func toggleSubscription() {
        guard let season = selectedSeason else { return }
        let subscribed = season.isSubscribed == true
        guard season.isAnime == true else {
            setSubscribed(season, !subscribed, language: nil)
            return
        }
        Task {
            var current = season.subscriptionLanguage ?? ""
            if current.isEmpty { current = await api.defaultSubscriptionLanguage() }
            var entries = [
                PFMenuEntry(title: "Dub if available", detail: "Downloads the sub until the dub is out, then swaps it in") { [weak self] in
                    if !subscribed || current != "Dub" || season.subscriptionLanguage == nil { self?.setSubscribed(season, true, language: "Dub") }
                },
                PFMenuEntry(title: "Sub", detail: "Original audio with subtitles") { [weak self] in
                    if !subscribed || current != "Sub" || season.subscriptionLanguage == nil { self?.setSubscribed(season, true, language: "Sub") }
                },
            ]
            if subscribed {
                entries.append(PFMenuEntry(title: "Unsubscribe", detail: "Stop downloading new episodes", destructive: true) { [weak self] in
                    self?.setSubscribed(season, false, language: nil)
                })
            }
            let currentLabel = current == "Dub" ? "Dub if available" : "Sub"
            dialog = .menu(title: subscribed ? "Change subscription · \(currentLabel)" : "Subscribe to \(season.name)", entries: entries)
        }
    }

    private func setSubscribed(_ season: PFItem, _ subscribed: Bool, language: String?) {
        Task {
            do {
                try await api.setSubscribed(season.id, subscribed, language: language)
                if let index = seasons.firstIndex(where: { $0.id == season.id }) {
                    seasons[index].isSubscribed = subscribed
                    seasons[index].subscriptionLanguage = language
                }
                var warned = false
                if subscribed { warned = await warnIfStoragePaused(season.id) }
                if !warned {
                    toast = subscribed ? "Subscribed to \(season.name)" : "Unsubscribed from \(season.name)"
                }
                await refreshSeasonsAndEpisodes()
            } catch {
                toast = "Couldn't change the subscription"
            }
        }
    }

    // MARK: - Find missing seasons and episodes

    func refreshFromInternet() {
        guard let page = item, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await api.refreshFromInternet(page.id)
                var added: [String] = []
                if result.seasonsAdded > 0 { added.append("\(result.seasonsAdded) season\(result.seasonsAdded == 1 ? "" : "s")") }
                if result.episodesAdded > 0 { added.append("\(result.episodesAdded) episode\(result.episodesAdded == 1 ? "" : "s")") }
                toast = added.isEmpty ? "Nothing was missing" : "Added \(added.joined(separator: " and "))"
                await refreshSeasonsAndEpisodes()
                await updateStartEpisode()
            } catch {
                toast = "Couldn't find this series on Trakt / AniList."
            }
        }
    }

    // MARK: - Requests

    /// What Request asks for: an episode nothing was found for, or the selected PirateFin season.
    private var requestTarget: PFItem? {
        guard !isKids, let page = item else { return nil }
        if page.type == "Episode", page.releaseStatus == "NotFound" { return page }
        if page.type == "Series", let season = selectedSeason, season.isInternet { return season }
        return nil
    }

    private func updateRequest() {
        guard let target = requestTarget else {
            requestLabel = nil
            return
        }
        Task {
            let mine = await api.myRequests()
            guard requestTarget?.id == target.id else { return }
            if mine?.requests.contains(where: { $0.status == "Open" && $0.itemId == target.id }) == true {
                requestLabel = "Requested"
                requestEnabled = false
            } else if mine?.remaining == 0 {
                requestLabel = "No requests left"
                requestEnabled = false
            } else if let remaining = mine?.remaining, remaining > 0 {
                requestLabel = "Request download (\(remaining) left)"
                requestEnabled = true
            } else {
                requestLabel = "Request download"
                requestEnabled = true
            }
        }
    }

    func requestFromAdmin() {
        guard let target = requestTarget, requestEnabled else {
            if requestLabel == "No requests left" {
                toast = "No requests left until an admin closes one (or you cancel one)."
            }
            return
        }
        let series = item?.seriesName ?? item?.name ?? ""
        let what = target.type == "Season" ? "the missing episodes of \(series) \(target.name)" : "\(series) \(target.name)"
        dialog = .confirm(
            title: "Request download",
            text: "Ask an admin to find \(what)? It counts as one of your requests until an admin closes it.",
            confirmText: "Request"
        ) { [weak self] in
            guard let self else { return }
            Task {
                do {
                    try await self.api.createRequest(target.id)
                    self.toast = "Sent to the admins."
                } catch {
                    self.toast = "Couldn't send the request."
                }
                self.updateRequest()
            }
        }
    }

    // MARK: - Episode / movie page

    private func loadVideo(_ video: PFItem, firstTime: Bool) async {
        updateVideoPlay()
        updateRequest()
        if video.releaseStatus == "ChooseSource" { await loadSources(video) }
        if video.type == "Episode", let seriesID = video.seriesId, let seasonID = video.seasonId {
            moreTitle = video.seasonName.map { "More from \($0)" } ?? "More Episodes"
            moreItems = (try? await api.episodes(seriesID: seriesID, seasonID: seasonID)) ?? []
        } else {
            moreTitle = "More Like This"
            moreItems = (try? await api.similar(video.id)) ?? []
        }
        // Opening a ready item starts its download; when storage is full it waits instead, so say so (once).
        if firstTime, video.releaseStatus == "Available", !storageWarned {
            storageWarned = true
            _ = await warnIfStoragePaused(video.id)
        }
    }

    private func updateVideoPlay() {
        guard let video = item else { return }
        let label = video.isResumable ? "Resume" : "Play"
        if video.isAwaitingRelease {
            stopFollowing()
            play = nil
        } else if video.isDownloadingVideo {
            if followingID != video.id { follow(video.id, label: label) }
            if case .waiting = play {} else { play = .waiting(label, 0) }
        } else {
            play = .ready(label)
        }
    }

    /// Follows the download Play starts until it can play (a check every 3 s).
    private func follow(_ id: String, label: String) {
        stopFollowing()
        followingID = id
        followTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let status = try? await self.api.downloadStatus(id) {
                    self.onDownloadStatus(status, label: label)
                    if status.playable { return }
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stopFollowing() {
        followTask?.cancel()
        followTask = nil
        followingID = nil
    }

    private func onDownloadStatus(_ status: PFDownloadProgress, label: String) {
        if status.playable {
            followTask = nil
            followingID = nil
            play = .ready(label)
        } else {
            play = .waiting(status.stateText ?? label, status.playableFill)
        }
        if status.slow, !status.playable, !slowShown {
            slowShown = true
            dialog = .message(
                title: "This may take a while",
                text: "This download is slower than usual. Come back later: you'll get a notification (and an email, if you have one) when it's ready to watch."
            )
        }
    }

    func setPlayed(_ target: PFItem, _ played: Bool) {
        Task {
            do {
                try await api.setPlayed(target.id, played)
                if target.id == item?.id, let fresh = try? await api.item(target.id) { item = fresh }
                if isSeriesPage {
                    await refreshSeasonsAndEpisodes()
                    await updateStartEpisode()
                } else {
                    updateVideoPlay()
                }
            } catch {
                toast = "Couldn't change the watched state"
            }
        }
    }

    // MARK: - Pick a release

    private func loadSources(_ target: PFItem) async {
        sources = (try? await api.sources(target.id)) ?? []
    }

    func selectSource(_ source: PFTorrentSource) {
        guard let target = item else { return }
        Task {
            do {
                try await api.selectSource(target.id, index: source.index)
                let warned = await warnIfStoragePaused(target.id)
                if !warned { toast = "Download started" }
                sources = nil
                await reloadPage()
            } catch {
                toast = "Couldn't start the download"
            }
        }
    }

    // MARK: - ⋮ menu

    var moreMenu: [PFMenuEntry] {
        guard let page = item else { return [] }
        let season = selectedSeason
        var entries: [PFMenuEntry] = []
        if page.type == "Episode" {
            entries.append(PFMenuEntry(title: page.isPlayed ? "Mark as unwatched" : "Mark as watched",
                                       systemImage: page.isPlayed ? "eye.slash" : "checkmark.circle") { [weak self] in
                    self?.setPlayed(page, !page.isPlayed)
                })
            if let seriesID = page.seriesId {
                entries.append(PFMenuEntry(title: "Go to series", systemImage: "list.bullet") { [weak self] in
                    self?.openSeriesAction(seriesID)
                })
            }
        }
        if page.isPirateFinTv {
            entries.append(PFMenuEntry(title: "Research candidates", detail: researchDetail(page), systemImage: "arrow.clockwise") { [weak self] in
                self?.researchCandidates(page)
            })
        }
        if page.type == "Series", let season, season.isPirateFinTv {
            entries.append(PFMenuEntry(title: "Research \(season.name)", detail: "Search this season's episodes again",
                                       systemImage: "arrow.clockwise") { [weak self] in self?.researchCandidates(season) })
        }
        if page.type == "Series", page.isInternet {
            entries.append(PFMenuEntry(title: "Find missing episodes", detail: "Look the series up on Trakt / AniList",
                                       systemImage: "magnifyingglass") { [weak self] in self?.refreshFromInternet() })
        }
        if canDelete(page) {
            entries.append(PFMenuEntry(title: "Delete \(kind(of: page))", systemImage: "trash", destructive: true) { [weak self] in
                self?.deleteFromLibrary(page)
            })
        }
        if page.type == "Series", let season, canDelete(season) {
            entries.append(PFMenuEntry(title: "Delete \(season.name)", systemImage: "trash", destructive: true) { [weak self] in
                self?.deleteFromLibrary(season)
            })
        }
        return entries
    }

    private func researchDetail(_ target: PFItem) -> String {
        target.type == "Episode" ? "Search for a new release" : "Search this \(kind(of: target))'s episodes again"
    }

    private func researchCandidates(_ target: PFItem) {
        if target.type == "Episode" {
            let status = target.releaseStatus
            if status == "Downloaded" || status == "Downloading" {
                dialog = .confirm(
                    title: "Research candidates",
                    text: status == "Downloaded" ? "This deletes the downloaded file, then searches for a new release."
                        : "This cancels the download and deletes what was downloaded, then searches for a new release.",
                    confirmText: "Delete and search"
                ) { [weak self] in self?.research(target, replaceDownloaded: true) }
            } else {
                research(target, replaceDownloaded: false)
            }
            return
        }
        let kind = kind(of: target)
        dialog = .menu(title: "Search this \(kind)'s episodes again?", entries: [
            PFMenuEntry(title: "Episodes not downloaded", detail: "Downloaded and downloading episodes are kept") { [weak self] in
                self?.research(target, replaceDownloaded: false)
            },
            PFMenuEntry(title: "All episodes", detail: "Deletes downloaded files and cancels downloads", destructive: true) { [weak self] in
                // Asked after the menu has closed.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    self?.dialog = .confirm(
                        title: "Research all episodes",
                        text: "Every downloaded episode of this \(kind) is deleted and every download cancelled before searching again.",
                        confirmText: "Delete and search"
                    ) { self?.research(target, replaceDownloaded: true) }
                }
            },
        ])
    }

    private func research(_ target: PFItem, replaceDownloaded: Bool) {
        Task {
            do {
                let result = try await api.research(target.id, replaceDownloaded: replaceDownloaded)
                var parts = ["Searching \(result.searching) episode\(result.searching == 1 ? "" : "s") again"]
                if result.replaced > 0 { parts.append("\(result.replaced) downloaded replaced") }
                if result.skippedDownloading > 0 { parts.append("\(result.skippedDownloading) downloading left alone") }
                toast = parts.joined(separator: " · ")
                await reloadPage()
            } catch {
                toast = "Couldn't search again"
            }
        }
    }

    // MARK: - Delete (admins)

    private func canDelete(_ target: PFItem) -> Bool {
        isAdmin && !target.canDelete && target.isPirateFinTv
    }

    private func deleteFromLibrary(_ target: PFItem) {
        let kind = kind(of: target)
        let text = switch kind {
        case "series": "Deletes this series with all its downloaded files and downloads. Search for it to add it again."
        case "season": "Deletes this season with its downloaded files and downloads. Refreshing the series adds it back."
        default: "Deletes this episode and cancels its download. A refresh or the weekly schedule adds it back."
        }
        dialog = .confirm(title: "Delete \(kind)", text: text, confirmText: "Delete") { [weak self] in
            guard let self else { return }
            Task {
                do {
                    try await self.api.deleteFromLibrary(target.id)
                    self.toast = "Deleted"
                    if target.id == self.item?.id {
                        self.closeAction()
                    } else {
                        if target.type == "Season" { self.selectedSeasonID = nil }
                        await self.refreshSeasonsAndEpisodes()
                        if self.selectedSeasonID == nil, let first = self.seasons.first { await self.selectSeason(first.id) }
                        await self.updateStartEpisode()
                    }
                } catch {
                    self.toast = "Couldn't delete the \(kind)"
                }
            }
        }
    }

    // MARK: - Storage

    /// When the library's storage is full the download waits: says so. Whether it did.
    private func warnIfStoragePaused(_ id: String) async -> Bool {
        guard await api.isStoragePaused(id) else { return false }
        dialog = .message(
            title: "Downloads paused",
            text: "Library storage is nearly full so downloads have been paused. Please contact your administrator to expand the storage on the server."
        )
        return true
    }

    // MARK: - Changes on the server (PirateFin keeps adding images, seasons and episodes after a title opens)

    private func reloadPage() async {
        guard let page = item, let fresh = try? await api.item(page.id) else { return }
        item = fresh
        if fresh.type == "Series" {
            await refreshSeasonsAndEpisodes()
            await updateStartEpisode()
        } else {
            updateVideoPlay()
            updateRequest()
            if fresh.releaseStatus == "ChooseSource" { await loadSources(fresh) } else { sources = nil }
        }
    }

    private func watchChanges() {
        watchTask?.cancel()
        guard let page = item, page.isInternet || page.releaseStatus != nil else { return }
        let seasonID = page.type == "Series" ? selectedSeasonID : nil
        watchTask = Task { [weak self] in
            guard let api = self?.api else { return }
            var pageToken = try? await api.changeToken(page.id)
            var seasonToken: PFChangeToken?
            if let seasonID { seasonToken = try? await api.changeToken(seasonID) }
            var wait = 3.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                let newPage = try? await api.changeToken(page.id)
                var newSeason: PFChangeToken?
                if let seasonID { newSeason = try? await api.changeToken(seasonID) }
                let itemChanged = newPage != nil && pageToken != nil && newPage?.item != pageToken?.item
                let childrenChanged = (newPage != nil && pageToken != nil && newPage?.children != pageToken?.children)
                    || (newSeason != nil && seasonToken != nil && newSeason != seasonToken)
                if newPage != nil { pageToken = newPage }
                if newSeason != nil { seasonToken = newSeason }
                wait = itemChanged || childrenChanged ? 3 : min(wait * 2, 30)

                if itemChanged, let fresh = try? await api.item(page.id) {
                    self.item = fresh
                    if fresh.type != "Series" {
                        self.updateVideoPlay()
                        self.updateRequest()
                    }
                }
                if childrenChanged, page.type == "Series" {
                    await self.refreshSeasonsAndEpisodes()
                    await self.updateStartEpisode()
                }
            }
        }
    }
}

private func kind(of item: PFItem) -> String {
    switch item.type {
    case "Series": "series"
    case "Season": "season"
    case "Movie": "movie"
    default: "episode"
    }
}
