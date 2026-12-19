//
// PirateFin for iOS. The YouTube pill on Home (web's YouTubeHome): the search bar, then one column of videos —
// recent subscribed uploads mixed with similar creators, then older ones — loading more as it scrolls, with Refresh
// at the end. A profile that hasn't linked YouTube yet gets the link screen. Kids see only their parents' channels.
//

import SwiftUI

@MainActor
final class PFYTFeedModel: ObservableObject {

    @Published
    private(set) var status: PFYTStatus?
    @Published
    private(set) var videos: [PFYTVideo] = []
    @Published
    private(set) var hasMore = true
    @Published
    private(set) var loading = false
    @Published
    private(set) var firstFetch = false
    @Published
    private(set) var hasNewVideos = false
    @Published
    private(set) var failed = false
    @Published
    var toast: PFYTToast?

    let api: PFYouTubeAPI
    private var nextIndex = 0

    init(api: PFYouTubeAPI) {
        self.api = api
    }

    func start() async {
        do {
            status = try await api.status()
            failed = false
        } catch {
            failed = true
            return
        }
        guard status?.linked == true else { return }
        hasNewVideos = await api.visit()
        if videos.isEmpty { await load(reset: true) }
    }

    func load(reset: Bool = false) async {
        guard !loading, reset || hasMore else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await api.feed(startIndex: reset ? 0 : nextIndex)
            if reset { videos = [] }
            let known = Set(videos.map(\.id))
            videos += page.items.filter { !known.contains($0.id) }
            nextIndex = page.nextIndex
            hasMore = page.hasMore
            firstFetch = page.refreshing && videos.isEmpty
            failed = false
        } catch {
            failed = videos.isEmpty
        }
        if firstFetch {
            // The profile's first fetch from YouTube is still running: look again shortly.
            try? await Task.sleep(for: .seconds(3))
            loading = false
            await load(reset: true)
        }
    }

    /// Pulling down at the top: YouTube is asked for new uploads (once a minute at most) and the newest come first;
    /// pulls in between cycle through cached videos not shown yet.
    func pullRefresh() async {
        try? await api.pullRefresh()
        hasNewVideos = false
        hasMore = true
        await load(reset: true)
    }

    /// The Refresh button: the newest videos first (doesn't wait for YouTube).
    func refresh() async {
        try? await api.refresh()
        hasNewVideos = false
        hasMore = true
        await load(reset: true)
    }

    // Tile options

    func markWatched(_ video: PFYTVideo) {
        videos.removeAll { $0.id == video.id }
        Task {
            try? await api.setWatched(video.id, true)
        }
        toast = PFYTToast(text: "Marked as watched") { [weak self] in
            try? await self?.api.setWatched(video.id, false, position: video.positionSeconds)
            await self?.load(reset: true)
        }
    }

    func notRecommend(_ video: PFYTVideo) {
        videos.removeAll { $0.channelId == video.channelId }
        Task {
            let wasSubscribed = (try? await api.notRecommend(video.channelId, title: video.channelTitle)) ?? false
            toast = PFYTToast(text: "\(video.channelTitle) won't be recommended") { [weak self] in
                try? await self?.api.recommend(video.channelId)
                if wasSubscribed { _ = try? await self?.api.setSubscribed(video.channelId, true) }
                await self?.load(reset: true)
            }
        }
    }

    func toggleDownload(_ video: PFYTVideo) {
        Task {
            if video.downloaded {
                try? await api.deleteDownload(video.id)
                toast = PFYTToast(text: "Download deleted")
            } else {
                try? await api.download(video.id)
                toast = PFYTToast(text: "Downloading. It stays until you delete it.")
            }
            if let index = videos.firstIndex(where: { $0.id == video.id }) {
                videos[index].downloaded.toggle()
            }
        }
    }

    func setSubscribed(_ video: PFYTVideo, _ subscribed: Bool) {
        Task {
            _ = try? await api.setSubscribed(video.channelId, subscribed)
            toast = PFYTToast(text: subscribed ? "Subscribed to \(video.channelTitle)" : "Unsubscribed from \(video.channelTitle)")
        }
    }
}

/// A short message at the bottom, with Undo when there is something to undo.
struct PFYTToast: Identifiable {
    let id = UUID()
    let text: String
    var undo: (() async -> Void)?
}

struct PFYouTubeHome: View {

    @StateObject
    private var model: PFYTFeedModel
    @Router
    private var router

    @State
    private var query = ""

    let topInset: CGFloat

    init(api: PFYouTubeAPI, topInset: CGFloat) {
        _model = StateObject(wrappedValue: PFYTFeedModel(api: api))
        self.topInset = topInset
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    content(proxy: proxy)
                }
            }
            .scrollIndicators(.hidden)
            // Content (and the pull-to-refresh spinner) start below the Home header instead of hiding behind it.
            .safeAreaPadding(.top, topInset)
            .refreshable { await model.pullRefresh() }
        }
        .overlay(alignment: .bottom) { PFYTToastView(toast: $model.toast) }
        .task { await model.start() }
    }

    @ViewBuilder
    private func content(proxy: ScrollViewProxy) -> some View {
        if let status = model.status {
            if !status.linked {
                PFYouTubeLinkView(api: model.api, status: status) { Task { await model.start() } }
            } else {
                if status.searchEnabled {
                    PFYTSearchBar(text: $query) { router.route(to: .pfYouTubeSearch(query, api: model.api)) }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
                if status.isKids, status.kidsChannelCount == 0 {
                    PFYTEmpty(text: "No channels yet. Ask a parent to add some for you.")
                } else if model.firstFetch {
                    PFYTEmpty(text: "Getting your videos from YouTube…", spinner: true)
                } else if model.videos.isEmpty, model.loading {
                    ProgressView().padding(.top, 80)
                } else if model.videos.isEmpty {
                    PFYTEmpty(text: model.failed ? "Couldn't load YouTube." : "No videos yet.")
                }

                ForEach(model.videos) { video in
                    PFYTTile(video: video, isKids: status.isKids) {
                        router.route(to: .pfYouTubeVideo(video, api: model.api))
                    } channel: {
                        router.route(to: .pfYouTubeChannel(video.channelId, api: model.api))
                    } menu: { action in
                        switch action {
                        case .watched: model.markWatched(video)
                        case .download: model.toggleDownload(video)
                        case let .subscribe(on): model.setSubscribed(video, on)
                        case .notRecommend: model.notRecommend(video)
                        }
                    }
                    .onAppear {
                        if video.id == model.videos.last?.id { Task { await model.load() } }
                    }
                }

                if !model.videos.isEmpty {
                    if model.hasMore {
                        ProgressView().padding(24)
                    } else {
                        Button {
                            Task {
                                await model.refresh()
                                withAnimation { proxy.scrollTo("top", anchor: .top) }
                            }
                        } label: {
                            Label(model.hasNewVideos ? "Refresh · new videos" : "Refresh", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 22)
                                .frame(height: 44)
                                .background(PFColor.raised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 28)
                    }
                }
            }
        } else if model.failed {
            PFYTEmpty(text: "Couldn't reach PirateFin.")
        } else {
            ProgressView().padding(.top, 120)
        }
    }
}

// MARK: - Pieces shared by the YouTube screens

struct PFYTSearchBar: View {

    @Binding
    var text: String
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(PFColor.muted)
            TextField("", text: $text, prompt: Text("Search YouTube").foregroundStyle(Color(white: 0.55)))
                .submitLabel(.search)
                .onSubmit { if !text.trimmingCharacters(in: .whitespaces).isEmpty { submit() } }
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(PFColor.muted)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct PFYTEmpty: View {

    let text: String
    var spinner = false

    var body: some View {
        VStack(spacing: 14) {
            if spinner { ProgressView() }
            Text(text)
                .font(.subheadline)
                .foregroundStyle(PFColor.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .padding(.top, 80)
    }
}

enum PFYTMenuAction {
    case watched
    case download
    case subscribe(Bool)
    case notRecommend
}

/// A video: 16:9 thumbnail (duration, red progress bar), channel avatar, title, channel · views · age, and ⋮.
struct PFYTTile: View {

    let video: PFYTVideo
    let isKids: Bool
    let open: () -> Void
    let channel: () -> Void
    let menu: (PFYTMenuAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                PFYTThumbnail(video: video)
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 12) {
                Button(action: channel) {
                    PFYTAvatar(url: video.channelAvatarUrl, size: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View \(video.channelTitle)")

                Button(action: open) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(video.channelTitle) · \(video.meta)")
                            .font(.caption)
                            .foregroundStyle(PFColor.muted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Menu {
                    PFYTMenuItems(video: video, isKids: isKids, channel: channel, menu: menu)
                } label: {
                    Image(systemName: "ellipsis")
                        .rotationEffect(.degrees(90))
                        .frame(width: 32, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More options")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
        .contextMenu {
            PFYTMenuItems(video: video, isKids: isKids, channel: channel, menu: menu)
        }
    }
}

struct PFYTMenuItems: View {

    let video: PFYTVideo
    let isKids: Bool
    let channel: () -> Void
    let menu: (PFYTMenuAction) -> Void

    var body: some View {
        Button { menu(.watched) } label: { Label("Mark as watched", systemImage: "checkmark.circle") }
        Button { menu(.download) } label: {
            Label(video.downloaded ? "Delete download" : "Download", systemImage: video.downloaded ? "trash" : "arrow.down.circle")
        }
        if !isKids {
            if video.fromSubscription {
                Button { menu(.subscribe(false)) } label: { Label("Unsubscribe", systemImage: "person.badge.minus") }
            } else {
                Button { menu(.subscribe(true)) } label: { Label("Subscribe", systemImage: "person.badge.plus") }
            }
            Button(role: .destructive) { menu(.notRecommend) } label: { Label("Don't recommend channel", systemImage: "hand.thumbsdown") }
        }
        Button(action: channel) { Label("View channel", systemImage: "person.crop.square") }
    }
}

struct PFYTThumbnail: View {

    let video: PFYTVideo
    var cornerRadius: CGFloat = 0

    var body: some View {
        PFRemoteImage(url: video.thumbnailUrl.flatMap(URL.init(string:)))
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if video.durationSeconds > 0 {
                    Text(PFYTFormat.duration(video.durationSeconds))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                        .padding(8)
                }
            }
            .overlay(alignment: .bottom) {
                if video.progress > 0 {
                    PFProgressBar(fraction: video.progress)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

struct PFYTAvatar: View {

    let url: String?
    let size: CGFloat

    var body: some View {
        PFRemoteImage(url: url.flatMap(URL.init(string:)))
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

struct PFYTToastView: View {

    @Binding
    var toast: PFYTToast?

    var body: some View {
        if let toast {
            HStack(spacing: 14) {
                Text(toast.text)
                    .font(.subheadline)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if let undo = toast.undo {
                    Button("Undo") {
                        self.toast = nil
                        Task { await undo() }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PFColor.red)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: toast.id) {
                try? await Task.sleep(for: .seconds(5))
                if self.toast?.id == toast.id { withAnimation { self.toast = nil } }
            }
        }
    }
}

// MARK: - Linking

/// Shown until the profile links YouTube: Sign in with Google (a code typed at google.com/device) or a channel id.
struct PFYouTubeLinkView: View {

    let api: PFYouTubeAPI
    let status: PFYTStatus
    let linked: () -> Void

    @Environment(\.openURL)
    private var openURL
    @State
    private var code: PFYTDeviceCode?
    @State
    private var channel = ""
    @State
    private var message: String?
    @State
    private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(PFColor.red)
            Text("Link your YouTube")
                .font(.title2.weight(.bold))
            Text("See your subscriptions' new videos here. PirateFin only reads them; it never posts or changes anything on YouTube.")
                .font(.subheadline)
                .foregroundStyle(PFColor.muted)

            if status.googleAvailable {
                if let code {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Go to \(code.verificationUrl) and enter")
                            .font(.subheadline)
                        Text(code.userCode)
                            .font(.system(size: 30, weight: .heavy, design: .monospaced))
                            .textSelection(.enabled)
                        Button("Open google.com/device") {
                            if let url = URL(string: code.verificationUrl) { openURL(url) }
                        }
                        .foregroundStyle(PFColor.red)
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for you to sign in…").font(.footnote).foregroundStyle(PFColor.muted)
                        }
                    }
                    .padding(16)
                    .background(PFColor.surface, in: RoundedRectangle(cornerRadius: 12))
                    .task(id: code.userCode) { await poll(code) }
                } else {
                    Button {
                        Task { await startGoogle() }
                    } label: {
                        Text("Sign in with Google")
                            .font(.headline)
                            .foregroundStyle(Color(white: 0.08))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }

            if status.channelIdAvailable {
                VStack(alignment: .leading, spacing: 8) {
                    Text(status.googleAvailable ? "Or use a channel with public subscriptions" : "Your channel (its subscriptions must be public)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PFColor.muted)
                    HStack(spacing: 8) {
                        TextField("", text: $channel, prompt: Text("@handle or channel ID").foregroundStyle(Color(white: 0.55)))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 8))
                        Button("Link") { Task { await linkChannel() } }
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(PFColor.red, in: RoundedRectangle(cornerRadius: 8))
                            .disabled(channel.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    }
                }
            }

            if !status.googleAvailable, !status.channelIdAvailable {
                Text("YouTube isn't set up on the server yet. Ask your admin.")
                    .font(.subheadline)
                    .foregroundStyle(PFColor.muted)
            }

            if let message {
                Text(message).font(.footnote).foregroundStyle(PFColor.danger)
            }
        }
        .padding(24)
    }

    private func startGoogle() async {
        busy = true
        defer { busy = false }
        do {
            code = try await api.startGoogleLink()
            message = nil
        } catch {
            message = "Couldn't start the Google sign in."
        }
    }

    private func poll(_ code: PFYTDeviceCode) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(max(code.intervalSeconds, 3)))
            switch (try? await api.pollGoogleLink()) ?? "pending" {
            case "linked":
                linked()
                return
            case "denied":
                message = "Google sign in was declined."
                self.code = nil
                return
            case "expired":
                message = "The code expired. Try again."
                self.code = nil
                return
            default:
                continue
            }
        }
    }

    private func linkChannel() async {
        busy = true
        defer { busy = false }
        do {
            try await api.linkChannel(channel.trimmingCharacters(in: .whitespaces))
            linked()
        } catch {
            message = "Couldn't link that channel. Check that its subscriptions are public."
        }
    }
}
