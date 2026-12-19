//
// PirateFin for iOS. The title pages (mockups T1, T2, T4, T5): a series page with Play, a small iOS season menu and the
// season's episodes (each with its PirateFin status, placeholders included); an episode or movie page whose Play fills
// red while it downloads, with "Pick a release" when the usual uploaders had nothing; ⋮ for research and admin delete.
//

import FactoryKit
import JellyfinAPI
import SwiftUI

extension NavigationRoute {

    /// A PirateFin title page. An episode opens on its own page only with `episodePage`; otherwise its series opens on
    /// its season (Home rows, Continue watching…).
    @MainActor
    static func pfItem(id: String, episodePage: Bool = false) -> NavigationRoute {
        NavigationRoute(id: "pf-item-\(id)-\(episodePage)") {
            PFDetailsPage(id: id, episodePage: episodePage)
        }
    }
}

struct PFDetailsPage: View {

    let id: String
    let episodePage: Bool

    @Injected(\.currentUserSession)
    private var userSession

    var body: some View {
        if let userSession {
            PFDetailsView(userSession: userSession, id: id, episodePage: episodePage)
        } else {
            PFColor.background.ignoresSafeArea()
        }
    }
}

struct PFDetailsView: View {

    let userSession: UserSession

    @StateObject
    private var model: PFDetailsModel
    @Router
    private var router
    @PlayMedia
    private var playMedia
    @Environment(\.dismiss)
    private var dismiss

    @State
    private var appeared = false
    @State
    private var opening = false
    @State
    private var showOverview = false

    init(userSession: UserSession, id: String, episodePage: Bool) {
        self.userSession = userSession
        let api = PFHomeAPI(client: userSession.client, userID: userSession.user.id, accessToken: userSession.user.accessToken)
        _model = StateObject(wrappedValue: PFDetailsModel(
            api: api,
            id: id,
            episodePage: episodePage,
            isAdmin: userSession.userData.policy?.isAdministrator == true,
            isKids: false
        ))
    }

    private var api: PFHomeAPI { model.api }

    var body: some View {
        ZStack {
            PFColor.background.ignoresSafeArea()
            if let item = model.item {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero(item)
                        if item.type == "Series" { seriesBody(item) } else { videoBody(item) }
                    }
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
            } else if model.failed {
                VStack(spacing: 12) {
                    Text("Couldn't open this title").font(.headline)
                    Button("Try again") { Task { await model.load() } }
                        .buttonStyle(.borderedProminent)
                        .tint(PFColor.red)
                }
            } else {
                ProgressView()
            }
            if opening {
                ProgressView()
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .foregroundStyle(.white)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let entries = model.moreMenu
                if !entries.isEmpty {
                    Menu {
                        PFMenuButtons(entries: entries)
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 32, height: 32)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .overlay(alignment: .bottom) { PFToast(text: $model.toast) }
        .modifier(PFDialogs(dialog: $model.dialog))
        .task {
            model.playAction = { item, fromStart in play(item, fromStart: fromStart) }
            model.openAction = { id in router.route(to: .pfItem(id: id, episodePage: true)) }
            model.openSeriesAction = { id in router.route(to: .pfItem(id: id)) }
            model.closeAction = { dismiss() }
            if !appeared {
                let profile = try? await userSession.client.send(PirateFinPaths.profile(userID: userSession.user.id)).value
                model.isKids = profile?.isKids ?? false
            }
            // Back from the player or another page: watched state and downloads may have changed.
            await model.load()
            appeared = true
        }
        .onDisappear { model.stop() }
    }

    // MARK: - Shared top

    private func hero(_ item: PFItem) -> some View {
        PFRemoteImage(url: api.pageBackdrop(item))
            .frame(height: 260)
            .frame(maxWidth: .infinity)
            .overlay {
                LinearGradient(
                    stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.3),
                            .init(color: PFColor.background, location: 1)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipped()
    }

    @ViewBuilder
    private func titleBlock(_ item: PFItem, above: String? = nil) -> some View {
        if let above {
            Text(above).font(.subheadline).foregroundStyle(PFColor.muted)
        }
        if item.type != "Episode", let logo = api.logo(item) {
            PFRemoteImage(url: logo, contentMode: .fit, alignment: .leading) {
                Text(item.name).font(.largeTitle.weight(.heavy))
            }
            .frame(height: 70)
            .frame(maxWidth: 260, alignment: .leading)
            .accessibilityLabel(item.name)
        } else {
            Text(item.type == "Episode" && item.indexNumber != nil ? "\(item.indexNumber!). \(item.name)" : item.name)
                .font(.system(size: item.type == "Episode" ? 24 : 30, weight: .heavy))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metaLine(_ parts: [String?], rating: String?) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(parts.compactMap { $0 }.enumerated()), id: \.offset) { _, part in
                Text(part)
            }
            if let rating {
                Text(rating)
                    .padding(.horizontal, 4)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(white: 0.4)))
            }
        }
        .font(.footnote)
        .foregroundStyle(PFColor.muted)
        .lineLimit(1)
    }

    private func overview(_ text: String?) -> some View {
        Group {
            if let text, !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .lineLimit(showOverview ? nil : 3)
                    .onTapGesture { withAnimation { showOverview.toggle() } }
            }
        }
    }

    // MARK: - Series page

    @ViewBuilder
    private func seriesBody(_ series: PFItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            titleBlock(series)
            metaLine([
                series.productionYear.map(String.init),
                model.seasons.isEmpty ? nil : "\(model.seasons.count) Season\(model.seasons.count == 1 ? "" : "s")",
                series.communityRating.map { String(format: "★ %.1f", $0) },
            ], rating: series.officialRating)
            PFPlayButton(state: model.play, caption: playCaption) { model.playTapped() }
            overview(series.overview)
            if !series.genres.isEmpty {
                Text(series.genres.prefix(3).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(PFColor.muted)
            }
            seriesActions
        }
        .padding(.horizontal, 16)
        .padding(.top, -50)

        seasonBar
        if let list = model.selectedEpisodes {
            if list.isEmpty {
                Text("No episodes yet")
                    .font(.subheadline)
                    .foregroundStyle(PFColor.muted)
                    .padding(16)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list) { episode in
                    PFEpisodeRow(episode: episode, image: api.still(episode)) {
                        model.episodeTapped(episode)
                    }
                    .contextMenu { PFMenuButtons(entries: model.episodeMenu(episode)) }
                }
            }
        } else if model.selectedSeasonID != nil {
            ProgressView().frame(maxWidth: .infinity).padding(30)
        }
        moreRow
    }

    private var playCaption: String? {
        if case let .waiting(_, fill?) = model.play, fill < 1 { return "Plays when 10% is downloaded" }
        return nil
    }

    @ViewBuilder
    private var seriesActions: some View {
        let season = model.selectedSeason
        HStack(spacing: 0) {
            if model.canSubscribe(season) {
                PFActionButton(
                    title: season?.isSubscribed == true ? "Subscribed" : "Subscribe",
                    systemImage: season?.isSubscribed == true ? "bell.fill" : "bell",
                    on: season?.isSubscribed == true
                ) { model.toggleSubscription() }
            }
            if let start = model.startEpisode {
                PFActionButton(title: start.isPlayed ? "Watched" : "Mark watched",
                               systemImage: start.isPlayed ? "checkmark.circle.fill" : "checkmark.circle") {
                    model.setPlayed(start, !start.isPlayed)
                }
            }
            if let label = model.requestLabel {
                PFActionButton(title: label, systemImage: "hand.raised", on: !model.requestEnabled) { model.requestFromAdmin() }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    /// The season button: a small iOS menu (✓ on the current season), mockup T2.
    @ViewBuilder
    private var seasonBar: some View {
        if !model.seasons.isEmpty {
            HStack(spacing: 10) {
                Menu {
                    ForEach(model.seasons) { season in
                        Button {
                            Task { await model.selectSeason(season.id) }
                        } label: {
                            if season.id == model.selectedSeasonID {
                                Label(seasonMenuTitle(season), systemImage: "checkmark")
                            } else {
                                Text(seasonMenuTitle(season))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(model.selectedSeason?.name ?? "Season")
                            .font(.subheadline.weight(.bold))
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 6))
                }
                if let count = model.selectedEpisodes?.count, count > 0 {
                    Text("\(count) episode\(count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(PFColor.muted)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .overlay(alignment: .top) { Rectangle().fill(Color(white: 0.15)).frame(height: 1) }
            .padding(.top, 14)
        }
    }

    private func seasonMenuTitle(_ season: PFItem) -> String {
        guard let count = season.childCount, count > 0 else { return season.name }
        return "\(season.name) (\(count))"
    }

    // MARK: - Episode / movie page

    @ViewBuilder
    private func videoBody(_ video: PFItem) -> some View {
        let isEpisode = video.type == "Episode"
        VStack(alignment: .leading, spacing: 10) {
            titleBlock(video, above: isEpisode ? [video.seriesName, video.seasonName].compactMap { $0 }.joined(separator: " · ") : nil)
            metaLine([
                PFDate.day(video.premiereDate) ?? (isEpisode ? nil : video.productionYear.map(String.init)),
                video.runtimeText,
                isEpisode ? nil : video.communityRating.map { String(format: "★ %.1f", $0) },
            ], rating: isEpisode ? nil : video.officialRating)

            if let play = model.play {
                PFPlayButton(state: play, caption: playCaption) { model.playTapped() }
                if case .ready = play, video.isResumable {
                    Button("Play from the beginning") { model.playFromStart() }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PFColor.muted)
                }
            } else if let status = video.statusText() {
                // Waiting for its release: the status in place of Play.
                Label(status, systemImage: video.releaseStatus == "Unaired" ? "calendar" : "hourglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(PFColor.muted)
            }

            overview(video.overview)

            HStack(spacing: 0) {
                if model.play != nil || video.isPlayed {
                    PFActionButton(title: video.isPlayed ? "Watched" : "Mark watched",
                                   systemImage: video.isPlayed ? "checkmark.circle.fill" : "checkmark.circle") {
                        model.setPlayed(video, !video.isPlayed)
                    }
                }
                if let label = model.requestLabel {
                    PFActionButton(title: label, systemImage: "hand.raised", on: !model.requestEnabled) { model.requestFromAdmin() }
                }
            }
            .frame(maxWidth: .infinity)

            if let sources = model.sources {
                releasePicker(sources)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, -50)

        moreRow
    }

    @ViewBuilder
    private func releasePicker(_ sources: [PFTorrentSource]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pick a release").font(.headline)
            if sources.isEmpty {
                Text("No sources found yet. PirateFin keeps searching.")
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
            } else {
                Text("The usual uploaders didn't have this one. Pick one of the best seeded:")
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
                ForEach(sources) { source in
                    Button {
                        model.selectSource(source)
                    } label: {
                        HStack(spacing: 10) {
                            Text(source.title)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(source.seeders) seeds")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.27, green: 0.83, blue: 0.41))
                                if let size = source.sizeText {
                                    Text(size).font(.caption2).foregroundStyle(PFColor.muted)
                                }
                            }
                        }
                        .padding(10)
                        .background(PFColor.surface, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color(white: 0.15)).frame(height: 1).offset(y: -4) }
    }

    // MARK: - More row

    @ViewBuilder
    private var moreRow: some View {
        let items = model.moreItems.filter { $0.id != model.item?.id }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.moreTitle)
                    .font(.headline)
                    .padding(.horizontal, 16)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(items) { item in
                            Button {
                                if item.isEpisode {
                                    model.episodeTapped(item)
                                } else {
                                    router.route(to: .pfItem(id: item.id))
                                }
                            } label: {
                                PFMoreCard(item: item, image: item.isEpisode ? api.still(item) : api.poster(item))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
            .padding(.top, 22)
        }
    }

    // MARK: - Playback

    private func play(_ item: PFItem, fromStart: Bool) {
        guard !opening else { return }
        opening = true
        Task { @MainActor in
            defer { opening = false }
            guard let entry = try? await userSession.getFullItem(id: item.id) else {
                model.toast = "Couldn't start playback"
                return
            }
            var configuration = MediaPlaybackConfiguration()
            if fromStart { configuration.startSeconds = .zero }
            guard let intent = entry.snapshot.getPlaybackIntent(userSession: userSession, configuration: configuration) else {
                model.toast = "This can't be played yet"
                return
            }
            playMedia(intent: intent)
        }
    }
}

// MARK: - Pieces

/// Play: white when ready; grey with a red fill (the share that's downloaded) while it waits.
struct PFPlayButton: View {

    let state: PFPlayButtonState?
    var caption: String?
    let action: () -> Void

    var body: some View {
        if let state {
            VStack(alignment: .leading, spacing: 6) {
                Button(action: action) {
                    ZStack(alignment: .leading) {
                        switch state {
                        case .ready:
                            Color.white
                        case let .waiting(_, fill):
                            Color(white: 0.27)
                            if let fill {
                                GeometryReader { proxy in
                                    PFColor.red.frame(width: proxy.size.width * min(max(fill, 0), 1))
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            if case .ready = state {
                                Image(systemName: "play.fill")
                            } else if case .waiting(_, nil) = state {
                                Image(systemName: "hourglass")
                            } else {
                                Image(systemName: "arrow.down.circle")
                            }
                            Text(state.label).lineLimit(1)
                        }
                        .font(.headline)
                        .foregroundStyle(isReady ? Color(white: 0.08) : .white)
                        .frame(maxWidth: .infinity)
                    }
                    .frame(height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .animation(.easeOut(duration: 0.3), value: state)
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(PFColor.muted)
                }
            }
        }
    }

    private var isReady: Bool {
        if case .ready = state { return true }
        return false
    }
}

struct PFActionButton: View {

    let title: String
    let systemImage: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(on ? PFColor.red : .white)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.plain)
    }
}

/// One episode: still (with a play mark and the red progress bar), "1. Title", length · air date, the PirateFin status
/// in colour, and two lines of description. Placeholders show their backup image and status.
struct PFEpisodeRow: View {

    let episode: PFItem
    let image: URL?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    PFRemoteImage(url: image)
                        .frame(width: 128, height: 72)
                        .overlay {
                            Image(systemName: canPlay ? "play.fill" : statusIcon)
                                .font(.caption)
                                .frame(width: 30, height: 30)
                                .background(.black.opacity(0.4), in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        }
                        .overlay(alignment: .bottom) {
                            if episode.playedFraction > 0 { PFProgressBar(fraction: episode.isPlayed ? 1 : episode.playedFraction) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(episode.indexNumber.map { "\($0). \(episode.name)" } ?? episode.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text([episode.runtimeText, PFDate.day(episode.premiereDate)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(PFColor.muted)
                        if let status = statusLine {
                            Text(status.text)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(status.color)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.caption)
                        .foregroundStyle(PFColor.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var canPlay: Bool { !episode.isAwaitingRelease && !episode.isDownloadingVideo }

    private var statusIcon: String {
        switch episode.releaseStatus {
        case "Unaired": "calendar"
        case "NotFound": "exclamationmark"
        case "ChooseSource": "list.bullet"
        case "Available", "Downloading": "arrow.down"
        default: "hourglass"
        }
    }

    /// Web's status text, or Downloading / Watched.
    private var statusLine: (text: String, color: Color)? {
        if episode.releaseStatus == "Downloading" || (episode.isReadyToPlay == false && episode.releaseStatus != "Available") {
            return ("Downloading", PFColor.red)
        }
        if let text = episode.statusText() {
            let color: Color = switch episode.releaseStatus {
            case "Available": Color(red: 0.27, green: 0.83, blue: 0.41)
            case "NotFound": PFColor.danger
            case "ChooseSource": .orange
            default: PFColor.muted
            }
            return (text, color)
        }
        return episode.isPlayed ? ("Watched", PFColor.muted) : nil
    }
}

struct PFMoreCard: View {

    let item: PFItem
    let image: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PFRemoteImage(url: image)
                .frame(width: item.isEpisode ? 200 : 110, height: item.isEpisode ? 112 : 165)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .bottom) {
                    if item.playedFraction > 0 { PFProgressBar(fraction: item.playedFraction).padding(.horizontal, 4).padding(.bottom, 4) }
                }
            Text(item.isEpisode ? item.indexNumber.map { "\($0). \(item.name)" } ?? item.name : item.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            if item.isEpisode, let status = item.statusText() {
                Text(status).font(.caption2).foregroundStyle(PFColor.muted)
            }
        }
        .frame(width: item.isEpisode ? 200 : 110, alignment: .leading)
    }
}

struct PFMenuButtons: View {

    let entries: [PFMenuEntry]

    var body: some View {
        ForEach(entries) { entry in
            Button(role: entry.destructive ? .destructive : nil, action: entry.action) {
                if let detail = entry.detail {
                    Text(entry.title)
                    Text(detail)
                } else if let image = entry.systemImage {
                    Label(entry.title, systemImage: image)
                } else {
                    Text(entry.title)
                }
            }
        }
    }
}

/// A short message at the bottom for a few seconds.
struct PFToast: View {

    @Binding
    var text: String?

    var body: some View {
        if let text {
            Text(text)
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: text) {
                    try? await Task.sleep(for: .seconds(4))
                    if self.text == text { withAnimation { self.text = nil } }
                }
        }
    }
}

/// The page's popups: menus as an action sheet, confirmations and messages as alerts.
struct PFDialogs: ViewModifier {

    @Binding
    var dialog: PFDetailsDialog?

    private var menu: (title: String, entries: [PFMenuEntry])? {
        if case let .menu(title, entries) = dialog { return (title, entries) }
        return nil
    }

    private var alert: (title: String, text: String, confirm: String?, action: (() -> Void)?)? {
        switch dialog {
        case let .message(title, text): (title, text, nil, nil)
        case let .confirm(title, text, confirmText, action): (title, text, confirmText, action)
        default: nil
        }
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                menu?.title ?? "",
                isPresented: Binding(get: { menu != nil }, set: { if !$0, menu != nil { dialog = nil } }),
                titleVisibility: (menu?.title.isEmpty ?? true) ? .hidden : .visible
            ) {
                ForEach(menu?.entries ?? []) { entry in
                    Button(entry.title, role: entry.destructive ? .destructive : nil) {
                        dialog = nil
                        entry.action()
                    }
                }
                Button("Cancel", role: .cancel) { dialog = nil }
            }
            .alert(
                alert?.title ?? "",
                isPresented: Binding(get: { alert != nil }, set: { if !$0, alert != nil { dialog = nil } })
            ) {
                if let alert, let confirm = alert.confirm, let action = alert.action {
                    Button(confirm, role: .destructive) {
                        dialog = nil
                        action()
                    }
                    Button("Cancel", role: .cancel) { dialog = nil }
                } else {
                    Button("OK") { dialog = nil }
                }
            } message: {
                Text(alert?.text ?? "")
            }
    }
}
