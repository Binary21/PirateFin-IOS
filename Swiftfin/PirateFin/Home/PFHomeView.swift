//
// PirateFin for iOS. The Home tab (mockup option B): a gradient header with the P logo, the Movies / Shows / Anime
// pills and the profile picture (solid once scrolled), a full-width 16:9 billboard with trailers, then rows of
// wide cards.
//

import AVFoundation
import FactoryKit
import JellyfinAPI
import SwiftUI

struct PFHomeView: View {

    @Injected(\.currentUserSession)
    private var userSession

    @Router
    private var router

    @State
    private var libraries: [(PFLibrary, String)]?
    @State
    private var models: [PFLibrary: PFHomeTabModel] = [:]
    @State
    private var selected: PFLibrary?
    @State
    private var loadFailed = false
    @State
    private var scrolled = false

    var body: some View {
        ZStack(alignment: .top) {
            PFColor.background.ignoresSafeArea()

            if let selected, let model = models[selected] {
                PFHomeTabContent(model: model, api: model.api, userSession: userSession) { scrolled = $0 }
                    .id(selected)
            } else if loadFailed {
                VStack(spacing: 14) {
                    Text("Couldn't reach PirateFin")
                        .font(.headline)
                    Button("Try again") { Task { await loadLibraries() } }
                        .buttonStyle(.borderedProminent)
                        .tint(PFColor.red)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if libraries?.isEmpty == true {
                Text("No Movies, Shows or Anime library for this profile")
                    .foregroundStyle(PFColor.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            header
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
        .task { await loadLibraries() }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Text("P")
                    .font(.system(size: 32, weight: .black))
                    .foregroundStyle(PFColor.red)
                    .accessibilityLabel("PirateFin")

                Spacer()

                if let userSession {
                    PFProfileBarButton(userSession: userSession) { action in
                        switch action {
                        case .settings:
                            router.route(to: .settings)
                        case .addProfile:
                            router.route(to: .userSignIn(server: userSession.server))
                        case .switchTo, .signOut:
                            break
                        }
                    }
                }
            }

            if let libraries, libraries.count > 1 {
                HStack(spacing: 8) {
                    ForEach(libraries.map { $0.0 }, id: \.self) { library in
                        Button {
                            selected = library
                            scrolled = false
                        } label: {
                            Text(library.title)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background {
                                    Capsule()
                                        .fill(selected == library ? Color.white : Color.clear)
                                        .overlay(Capsule().stroke(Color.white.opacity(0.6), lineWidth: selected == library ? 0 : 1))
                                }
                                .foregroundStyle(selected == library ? Color.black : Color.white)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .background {
            ZStack {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                PFColor.background.opacity(scrolled ? 1 : 0)
            }
            .ignoresSafeArea(edges: .top)
            .animation(.easeInOut(duration: 0.2), value: scrolled)
        }
    }

    // MARK: - Loading

    private func loadLibraries() async {
        guard let userSession, libraries == nil || loadFailed else { return }
        loadFailed = false
        let api = PFHomeAPI(client: userSession.client, userID: userSession.user.id, accessToken: userSession.user.accessToken)
        do {
            let found = try await api.libraries()
            var models: [PFLibrary: PFHomeTabModel] = [:]
            for (library, id) in found {
                models[library] = PFHomeTabModel(library: library, libraryID: id, api: api)
            }
            self.models = models
            libraries = found
            if selected == nil || !found.contains(where: { $0.0 == selected }) {
                // Shows first, like Google TV, when it's there.
                selected = found.first(where: { $0.0 == .shows })?.0 ?? found.first?.0
            }
        } catch {
            loadFailed = true
        }
    }
}

// MARK: - One tab

private struct PFHomeTabContent: View {

    @ObservedObject
    var model: PFHomeTabModel
    let api: PFHomeAPI
    let userSession: UserSession?
    let onScrolled: (Bool) -> Void

    @Router
    private var router
    @PlayMedia
    private var playMedia

    @State
    private var appeared = false
    @State
    private var opening: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                PFBillboard(model: model, api: api, open: openItem, play: playItem)

                ForEach(model.rows) { row in
                    if row.items?.isEmpty != true {
                        PFHomeRowView(
                            row: row,
                            api: api,
                            open: { item in
                                if row.isContinue, item.canPlayNow { playItem(item) } else { openItem(item) }
                            },
                            openTitle: openItem,
                            hide: { model.hideFromContinueWatching($0) }
                        )
                    }
                }

                if model.canRefresh {
                    Button {
                        model.refresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(PFColor.raised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 30)
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 140
        } action: { _, isScrolled in
            onScrolled(isScrolled)
        }
        .refreshable {
            await model.reloadWatching()
        }
        .overlay {
            if opening != nil {
                ProgressView()
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .onAppear {
            if appeared {
                // Back from the player or a title page: progress and Next Up have changed.
                Task { await model.reloadWatching() }
            }
            appeared = true
            model.loadIfNeeded()
        }
    }

    private func openItem(_ item: PFItem) {
        router.route(to: .item(id: item.isEpisode ? (item.seriesId ?? item.id) : item.id))
    }

    /// Plays the item if it's ready, else opens its page (where its download state shows).
    private func playItem(_ item: PFItem) {
        guard item.canPlayNow, let userSession, opening == nil else {
            openItem(item)
            return
        }
        opening = item.id
        Task { @MainActor in
            defer { opening = nil }
            guard let entry = try? await userSession.getFullItem(id: item.id),
                  let intent = entry.snapshot.getPlaybackIntent(userSession: userSession)
            else {
                router.route(to: .item(id: item.id))
                return
            }
            playMedia(intent: intent)
        }
    }
}

// MARK: - Billboard

private struct PFBillboard: View {

    @ObservedObject
    var model: PFHomeTabModel
    let api: PFHomeAPI
    let open: (PFItem) -> Void
    let play: (PFItem) -> Void

    @State
    private var index = 0
    @State
    private var trailer: AVPlayer?
    @State
    private var muted = true
    @State
    private var cycle: Task<Void, Never>?

    var body: some View {
        let slides = model.slides ?? []

        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                TabView(selection: $index) {
                    ForEach(Array(slides.enumerated()), id: \.element.id) { offset, slide in
                        PFRemoteImage(url: api.backdrop(slide.item, playItem: slide.playItem))
                            .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                if let trailer {
                    PFPlayerLayerView(player: trailer)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                LinearGradient(colors: [.clear, PFColor.background], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)

                if trailer != nil {
                    Button {
                        muted.toggle()
                        trailer?.isMuted = muted
                    } label: {
                        Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(.black.opacity(0.5), in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .accessibilityLabel(muted ? "Unmute trailer" : "Mute trailer")
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(PFColor.surface)
            .clipped()

            if slides.indices.contains(index) {
                details(slides[index])
                    .padding(.horizontal, 16)

                if slides.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(slides.indices, id: \.self) { dot in
                            Capsule()
                                .fill(dot == index ? Color.white : Color.white.opacity(0.35))
                                .frame(width: dot == index ? 18 : 6, height: 6)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .animation(.easeInOut(duration: 0.2), value: index)
                }
            } else if model.slides == nil {
                RoundedRectangle(cornerRadius: 6)
                    .fill(PFColor.surface)
                    .frame(height: 90)
                    .padding(.horizontal, 16)
            }
        }
        .padding(.top, 0)
        .onChange(of: index) { startCycle() }
        .onChange(of: model.slides?.map(\.id)) {
            if index >= (model.slides?.count ?? 0) { index = 0 }
            startCycle()
        }
        .onAppear { startCycle() }
        .onDisappear { stopTrailer(); cycle?.cancel() }
    }

    private func details(_ slide: PFSlide) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let logo = api.logo(slide.item) {
                PFRemoteImage(url: logo, contentMode: .fit, alignment: .leading) {
                    title(slide.item.name)
                }
                .frame(maxWidth: 220, maxHeight: 60, alignment: .leading)
            } else {
                title(slide.item.name)
            }

            if !slide.badge.isEmpty {
                Text(slide.badge)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PFColor.red)
                    .lineLimit(1)
            }

            if let overview = slide.item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.subheadline)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Button {
                    play(slide.playItem)
                } label: {
                    Label(slide.playItem.canPlayNow ? "Play" : "Open", systemImage: "play.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.white, in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(.black)
                }
                Button {
                    open(slide.item)
                } label: {
                    Label("More Info", systemImage: "info.circle")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.title2.weight(.heavy))
            .lineLimit(2)
    }

    // MARK: Slides and trailers

    /// 12 s per slide; after 3 s the slide's trailer (if any) starts muted, and the slide then lasts until it ends.
    private func startCycle() {
        cycle?.cancel()
        stopTrailer()
        let slides = model.slides ?? []
        guard slides.indices.contains(index) else { return }
        let slide = slides[index]
        let count = slides.count
        let trailersEnabled = model.trailersEnabled

        cycle = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }

            if trailersEnabled, let trailerID = await api.localTrailerID(itemID: slide.item.id),
               let url = api.trailerURL(trailerID: trailerID), !Task.isCancelled
            {
                let player = AVPlayer(url: url)
                player.isMuted = muted
                player.play()
                withAnimation(.easeInOut(duration: 0.6)) { trailer = player }
                // Until the trailer ends (at most 2 minutes).
                let ended = NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem)
                let timeout = Task { try? await Task.sleep(for: .seconds(120)) }
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { for await _ in ended { break } }
                    group.addTask { await timeout.value }
                    await group.next()
                    group.cancelAll()
                }
                timeout.cancel()
            } else {
                try? await Task.sleep(for: .seconds(9))
            }

            guard !Task.isCancelled, count > 1 else { return }
            withAnimation { index = (index + 1) % count }
        }
    }

    private func stopTrailer() {
        trailer?.pause()
        trailer = nil
    }
}

/// An AVPlayer filling its frame (aspect fill), without controls.
private struct PFPlayerLayerView: UIViewRepresentable {

    let player: AVPlayer

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }
}

// MARK: - Rows

private struct PFHomeRowView: View {

    let row: PFHomeRow
    let api: PFHomeAPI
    let open: (PFItem) -> Void
    let openTitle: (PFItem) -> Void
    let hide: (PFItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.title)
                .font(.headline)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    if let items = row.items {
                        ForEach(items) { item in
                            PFWideCard(item: item, imageURL: api.cardImage(item), showProgress: row.isContinue)
                                .onTapGesture { open(item) }
                                .contextMenu {
                                    if row.isContinue {
                                        Button("Remove from Continue Watching", systemImage: "eye.slash", role: .destructive) {
                                            hide(item)
                                        }
                                    }
                                    if item.isEpisode {
                                        Button("Go to \(item.seriesName ?? "Series")", systemImage: "tv") { openTitle(item) }
                                    }
                                }
                        }
                    } else {
                        ForEach(0 ..< 4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 6)
                                .fill(PFColor.surface)
                                .frame(width: PFWideCard.width, height: PFWideCard.width * 9 / 16)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

private struct PFWideCard: View {

    static let width: CGFloat = 220

    let item: PFItem
    let imageURL: URL?
    let showProgress: Bool

    private var title: String {
        item.isEpisode ? (item.seriesName ?? item.name) : item.name
    }

    private var subtitle: String {
        if item.isEpisode {
            let number = item.episodeNumber
            return number.isEmpty ? item.name : "\(number) · \(item.name)"
        }
        if showProgress, !item.timeLeft.isEmpty { return item.timeLeft }
        return item.productionYear.map(String.init) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                PFRemoteImage(url: imageURL) {
                    ZStack {
                        PFColor.surface
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(8)
                    }
                }

                if let status = statusLabel {
                    Text(status)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                if showProgress, item.playedFraction > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.3))
                            Rectangle().fill(PFColor.red).frame(width: proxy.size.width * item.playedFraction)
                        }
                    }
                    .frame(height: 4)
                }
            }
            .frame(width: Self.width, height: Self.width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))

            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(1)
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// PirateFin's state for titles that aren't playable yet.
    private var statusLabel: String? {
        switch item.releaseStatus {
        case "Unaired": "Coming soon"
        case "Searching": "Searching"
        case "Downloading": "Downloading"
        case "NotFound": "Not found"
        default: nil
        }
    }
}

// MARK: - Images

/// A server image filling its frame, with a fallback while it loads or if it fails.
struct PFRemoteImage<Fallback: View>: View {

    let url: URL?
    var contentMode: ContentMode = .fill
    var alignment: Alignment = .center
    let fallback: () -> Fallback

    init(url: URL?, contentMode: ContentMode = .fill, alignment: Alignment = .center, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.contentMode = contentMode
        self.alignment = alignment
        self.fallback = fallback
    }

    var body: some View {
        Color.clear
            .overlay(alignment: alignment) {
                ImageView(ImageSource(url: url))
                    .image { (image: Image) in
                        image.aspectRatio(contentMode: contentMode)
                    }
                    .placeholder { _ in
                        fallback()
                    }
                    .failure {
                        fallback()
                    }
            }
            .clipped()
    }
}

extension PFRemoteImage where Fallback == Color {

    init(url: URL?) {
        self.init(url: url) { PFColor.surface }
    }
}
