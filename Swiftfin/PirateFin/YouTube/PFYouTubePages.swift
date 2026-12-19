//
// PirateFin for iOS. The YouTube pages a tile opens: the watch page (player, title, description, channel row, Up
// next), a channel page (banner, Subscribe, For kids…, its videos) and search results (channel first, then videos).
//

import AVKit
import SwiftUI

extension NavigationRoute {

    @MainActor
    static func pfYouTubeVideo(_ video: PFYTVideo, api: PFYouTubeAPI) -> NavigationRoute {
        NavigationRoute(id: "pf-yt-video-\(video.id)") {
            PFYouTubeWatchView(video: video, api: api)
        }
    }

    @MainActor
    static func pfYouTubeChannel(_ channelId: String, api: PFYouTubeAPI) -> NavigationRoute {
        NavigationRoute(id: "pf-yt-channel-\(channelId)") {
            PFYouTubeChannelView(channelId: channelId, api: api)
        }
    }

    @MainActor
    static func pfYouTubeSearch(_ query: String, api: PFYouTubeAPI) -> NavigationRoute {
        NavigationRoute(id: "pf-yt-search-\(query)") {
            PFYouTubeSearchView(query: query, api: api)
        }
    }
}

// MARK: - Watch page

@MainActor
final class PFYTWatchModel: ObservableObject {

    @Published
    var video: PFYTVideo
    @Published
    private(set) var channel: PFYTChannel?
    @Published
    private(set) var upNext: [PFYTVideo] = []
    @Published
    private(set) var description = ""
    @Published
    private(set) var player: AVPlayer?
    @Published
    private(set) var error: String?
    @Published
    var toast: PFYTToast?

    let api: PFYouTubeAPI
    private var timeObserver: Any?
    private var lastSaved = 0.0

    init(video: PFYTVideo, api: PFYouTubeAPI) {
        self.video = video
        self.api = api
    }

    func start() async {
        guard player == nil else { return }
        let api = api
        let id = video.id
        async let details = try? api.video(id)

        do {
            let url = try await api.startStream(id)
            let player = AVPlayer(url: url)
            let resume = video.watched ? 0 : video.positionSeconds
            if resume > 5 {
                await player.seek(to: CMTime(seconds: resume, preferredTimescale: 600))
            }
            observe(player)
            self.player = player
            player.play()
        } catch {
            self.error = (error as? PFYTStreamError)?.message ?? "This video can't be played right now."
        }

        if let details = await details {
            if let full = details.video { video = full }
            channel = details.channel
        }
        upNext = (try? await api.upNext(video)) ?? []
    }

    func loadDescription() async {
        guard description.isEmpty else { return }
        description = await api.description(video.id)
    }

    /// Saves where the viewer is every 10 s, and when leaving.
    private func observe(_ player: AVPlayer) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func save() {
        guard let player, let item = player.currentItem else { return }
        let position = player.currentTime().seconds
        let duration = item.duration.seconds.isFinite ? item.duration.seconds : Double(video.durationSeconds)
        guard position.isFinite, abs(position - lastSaved) >= 1 else { return }
        lastSaved = position
        let video = video
        Task { await api.saveProgress(video, position: position, duration: duration) }
    }

    func stop() {
        save()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
    }

    func toggleSubscribed() {
        guard let channel else { return }
        Task {
            if let subscribed = try? await api.setSubscribed(channel.id, !channel.subscribed) {
                self.channel?.subscribed = subscribed
            }
        }
    }

    func toggleDownload() {
        Task {
            if video.downloaded {
                try? await api.deleteDownload(video.id)
                toast = PFYTToast(text: "Download deleted")
            } else {
                try? await api.download(video.id)
                toast = PFYTToast(text: "Downloading. It stays until you delete it.")
            }
            video.downloaded.toggle()
        }
    }

    func toggleWatched() {
        let watched = !video.watched
        Task {
            try? await api.setWatched(video.id, watched)
            video.watched = watched
            toast = PFYTToast(text: watched ? "Marked as watched" : "Marked as not watched")
        }
    }
}

/// AVKit's own player: full screen, AirPlay and picture in picture come with it.
struct PFYTPlayer: UIViewControllerRepresentable {

    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

struct PFYouTubeWatchView: View {

    @StateObject
    private var model: PFYTWatchModel
    @Router
    private var router
    @State
    private var showDescription = false

    init(video: PFYTVideo, api: PFYouTubeAPI) {
        _model = StateObject(wrappedValue: PFYTWatchModel(video: video, api: api))
    }

    var body: some View {
        VStack(spacing: 0) {
            playerArea
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    details
                    if !model.upNext.isEmpty {
                        Text("Up next")
                            .font(.headline)
                            .padding(.horizontal, 12)
                            .padding(.top, 18)
                            .padding(.bottom, 10)
                        ForEach(model.upNext) { video in
                            PFYTTile(video: video, isKids: false) {
                                model.stop()
                                router.route(to: .pfYouTubeVideo(video, api: model.api))
                            } channel: {
                                router.route(to: .pfYouTubeChannel(video.channelId, api: model.api))
                            } menu: { _ in }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .background(PFColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) { PFYTToastView(toast: $model.toast) }
        .task { await model.start() }
        .onDisappear { model.stop() }
    }

    @ViewBuilder
    private var playerArea: some View {
        ZStack {
            Color.black
            if let player = model.player {
                PFYTPlayer(player: player)
            } else if let error = model.error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(error).font(.subheadline).multilineTextAlignment(.center)
                }
                .foregroundStyle(PFColor.muted)
                .padding()
            } else {
                PFYTThumbnail(video: model.video)
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                showDescription.toggle()
                if showDescription { Task { await model.loadDescription() } }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.video.title)
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 4) {
                        Text(model.video.meta)
                        Text(showDescription ? "less" : "…more").fontWeight(.semibold).foregroundStyle(.white)
                    }
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
                    if showDescription {
                        if model.description.isEmpty {
                            ProgressView().padding(.vertical, 6)
                        } else {
                            Text(model.description)
                                .font(.footnote)
                                .textSelection(.enabled)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PFColor.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                Button {
                    router.route(to: .pfYouTubeChannel(model.video.channelId, api: model.api))
                } label: {
                    HStack(spacing: 10) {
                        PFYTAvatar(url: model.channel?.avatarUrl ?? model.video.channelAvatarUrl, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.channel?.title ?? model.video.channelTitle)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if let count = model.channel?.subscriberCount {
                                Text("\(PFYTFormat.count(count)) subscribers").font(.caption).foregroundStyle(PFColor.muted)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                if let channel = model.channel {
                    PFYTSubscribeButton(subscribed: channel.subscribed) { model.toggleSubscribed() }
                }
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    PFYTChip(title: model.video.downloaded ? "Delete download" : "Download",
                             systemImage: model.video.downloaded ? "trash" : "arrow.down.circle") { model.toggleDownload() }
                    PFYTChip(title: model.video.watched ? "Watched" : "Mark as watched",
                             systemImage: model.video.watched ? "checkmark.circle.fill" : "checkmark.circle") { model.toggleWatched() }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(12)
    }
}

struct PFYTSubscribeButton: View {

    let subscribed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(subscribed ? "Subscribed" : "Subscribe")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(subscribed ? .white : Color(white: 0.08))
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(subscribed ? PFColor.raised : .white, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct PFYTChip: View {

    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(PFColor.raised, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Channel page

@MainActor
final class PFYTChannelModel: ObservableObject {

    @Published
    private(set) var channel: PFYTChannel?
    @Published
    private(set) var videos: [PFYTVideo] = []
    @Published
    private(set) var kids: [PFYTKid] = []
    @Published
    private(set) var loading = false
    @Published
    private(set) var failed = false

    let api: PFYouTubeAPI
    let channelId: String
    private var nextToken: String?
    private var hasMore = true

    init(channelId: String, api: PFYouTubeAPI) {
        self.channelId = channelId
        self.api = api
    }

    func start() async {
        guard channel == nil else { return }
        do {
            channel = try await api.channel(channelId)
        } catch {
            failed = true
            return
        }
        await loadMore()
        kids = await api.kids()
    }

    func loadMore() async {
        guard !loading, hasMore else { return }
        loading = true
        defer { loading = false }
        guard let page = try? await api.channelVideos(channelId, pageToken: nextToken) else { return }
        let known = Set(videos.map(\.id))
        videos += page.items.filter { !known.contains($0.id) }
        nextToken = page.nextPageToken
        hasMore = page.nextPageToken != nil
    }

    func toggleSubscribed() {
        guard let channel else { return }
        Task {
            if let subscribed = try? await api.setSubscribed(channel.id, !channel.subscribed) {
                self.channel?.subscribed = subscribed
            }
        }
    }

    func toggleKid(_ kid: PFYTKid) {
        let add = !kid.channelIds.contains(channelId)
        Task {
            try? await api.setKidChannel(kid: kid.id, channel: channelId, add)
            kids = await api.kids()
        }
    }
}

struct PFYouTubeChannelView: View {

    @StateObject
    private var model: PFYTChannelModel
    @Router
    private var router

    init(channelId: String, api: PFYouTubeAPI) {
        _model = StateObject(wrappedValue: PFYTChannelModel(channelId: channelId, api: api))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let channel = model.channel {
                    header(channel)
                    ForEach(model.videos) { video in
                        PFYTTile(video: video, isKids: true) {
                            router.route(to: .pfYouTubeVideo(video, api: model.api))
                        } channel: {} menu: { _ in }
                            .onAppear {
                                if video.id == model.videos.last?.id { Task { await model.loadMore() } }
                            }
                    }
                    if model.loading { ProgressView().frame(maxWidth: .infinity).padding(24) }
                } else if model.failed {
                    PFYTEmpty(text: "Couldn't load this channel.").frame(maxWidth: .infinity)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
        }
        .scrollIndicators(.hidden)
        .background(PFColor.background)
        .navigationTitle(model.channel?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.start() }
    }

    private func header(_ channel: PFYTChannel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let banner = channel.bannerUrl.flatMap(URL.init(string:)) {
                PFRemoteImage(url: banner)
                    .aspectRatio(6.2, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }
            HStack(spacing: 14) {
                PFYTAvatar(url: channel.avatarUrl, size: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title).font(.title2.weight(.bold)).lineLimit(2)
                    Text([channel.handle,
                          channel.subscriberCount.map { "\(PFYTFormat.count($0)) subscribers" },
                          channel.videoCount.map { "\(PFYTFormat.count($0)) videos" }]
                        .compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(PFColor.muted)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 12)

            if let description = channel.description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
            }

            HStack(spacing: 8) {
                PFYTSubscribeButton(subscribed: channel.subscribed) { model.toggleSubscribed() }
                if !model.kids.isEmpty {
                    Menu {
                        ForEach(model.kids) { kid in
                            Button { model.toggleKid(kid) } label: {
                                if kid.channelIds.contains(channel.id) {
                                    Label(kid.name, systemImage: "checkmark")
                                } else {
                                    Text(kid.name)
                                }
                            }
                        }
                    } label: {
                        Label("For kids…", systemImage: "figure.and.child.holdinghands")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(PFColor.raised, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }
}

// MARK: - Search results

struct PFYouTubeSearchView: View {

    let query: String
    let api: PFYouTubeAPI

    @Router
    private var router
    @State
    private var text: String
    @State
    private var result: PFYTSearchResult?
    @State
    private var failed = false
    @State
    private var loading = false

    init(query: String, api: PFYouTubeAPI) {
        self.query = query
        self.api = api
        _text = State(initialValue: query)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PFYTSearchBar(text: $text) { Task { await search() } }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)

                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if let result {
                    if let message = result.message, result.items.isEmpty, result.channel == nil {
                        PFYTEmpty(text: message).frame(maxWidth: .infinity)
                    }
                    if let channel = result.channel {
                        Button {
                            router.route(to: .pfYouTubeChannel(channel.id, api: api))
                        } label: {
                            HStack(spacing: 14) {
                                PFYTAvatar(url: channel.avatarUrl, size: 64)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(channel.title).font(.headline)
                                    if let count = channel.subscriberCount {
                                        Text("\(PFYTFormat.count(count)) subscribers").font(.caption).foregroundStyle(PFColor.muted)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").foregroundStyle(PFColor.muted)
                            }
                            .padding(12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(PFColor.divider).padding(.bottom, 12)
                    }
                    ForEach(result.items) { video in
                        PFYTTile(video: video, isKids: true) {
                            router.route(to: .pfYouTubeVideo(video, api: api))
                        } channel: {
                            router.route(to: .pfYouTubeChannel(video.channelId, api: api))
                        } menu: { _ in }
                    }
                    if result.items.isEmpty, result.channel == nil, result.message == nil {
                        PFYTEmpty(text: "No results for \"\(text)\".").frame(maxWidth: .infinity)
                    }
                } else if failed {
                    PFYTEmpty(text: "Search didn't work. Try again.").frame(maxWidth: .infinity)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(PFColor.background)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .task { if result == nil { await search() } }
    }

    private func search() async {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            result = try await api.search(trimmed)
            failed = false
        } catch {
            failed = true
        }
    }
}
