//
// PirateFin for iOS. The Home tab (mockup option A): a header with the P logo, the profile picture and the centred
// Movies / Shows / Anime pills (solid once scrolled), a big poster card billboard with trailers, then rows of
// poster cards.
//

import Combine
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
    /// Set when YouTube is on for this profile: the YouTube pill after the libraries.
    @State
    private var youTube: PFYouTubeAPI?
    @State
    private var showingYouTube = false

    var body: some View {
        ZStack(alignment: .top) {
            PFColor.background.ignoresSafeArea()

            if showingYouTube, let youTube {
                PFYouTubeHome(api: youTube, topInset: 98)
            } else if let selected, let model = models[selected] {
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
        .onReceive(Notifications[.didChangeServerConnection].publisher.receive(on: DispatchQueue.main)) { _ in
            // Switched between the home and backup address: load everything again through the new one.
            libraries = nil
            models = [:]
            youTube = nil
            Task { await loadLibraries() }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                // The PirateFin "P" (cassette and crossbones), as on web and the TV.
                Image("PirateFinLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 36)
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
            .frame(height: 44)

            if let libraries, libraries.count + (youTube == nil ? 0 : 1) > 1 {
                HStack(spacing: 8) {
                    Spacer()
                    ForEach(libraries.map { $0.0 }, id: \.self) { library in
                        pill(library.title, on: !showingYouTube && selected == library) {
                            selected = library
                            showingYouTube = false
                            scrolled = false
                        }
                    }
                    if youTube != nil {
                        pill("YouTube", on: showingYouTube) {
                            showingYouTube = true
                            scrolled = true
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .background {
            ZStack {
                LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                PFColor.background.opacity(scrolled ? 1 : 0)
            }
            .ignoresSafeArea(edges: .top)
            .animation(.easeInOut(duration: 0.2), value: scrolled)
        }
    }

    private func pill(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(on ? .bold : .medium))
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background {
                    Capsule()
                        .fill(on ? Color.white.opacity(0.22) : Color.clear)
                        .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: on ? 0 : 1))
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loading

    private func loadLibraries() async {
        guard let userSession, libraries == nil || loadFailed else { return }
        loadFailed = false
        let api = PFHomeAPI(client: userSession.client, userID: userSession.user.id, accessToken: userSession.user.accessToken)
        let youTubeAPI = PFYouTubeAPI(client: userSession.client)
        Task {
            // Only profiles with YouTube turned on get the pill.
            let enabled = (try? await youTubeAPI.status())?.enabled ?? false
            youTube = enabled ? youTubeAPI : nil
            if !enabled { showingYouTube = false }
        }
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
            .padding(.top, PFHomeLayout.headerHeight)
            .padding(.bottom, 30)
        }
        .scrollClipDisabled()
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 40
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
        router.route(to: .pfItem(id: item.id))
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
                router.route(to: .pfItem(id: item.id, episodePage: true))
                return
            }
            playMedia(intent: intent)
        }
    }
}

// MARK: - Billboard

enum PFHomeLayout {

    /// Logo row + pills, under the status bar.
    static let headerHeight: CGFloat = 98
    /// The billboard card is 342 × 420 on a 390-wide phone.
    static let cardInset: CGFloat = 24
    static let cardAspect: CGFloat = 342 / 420
}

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
    @State
    private var width: CGFloat = 390

    private var cardWidth: CGFloat { max(width - PFHomeLayout.cardInset * 2, 100) }
    private var cardHeight: CGFloat { cardWidth / PFHomeLayout.cardAspect }

    var body: some View {
        let slides = model.slides ?? []

        VStack(spacing: 12) {
            if slides.isEmpty {
                RoundedRectangle(cornerRadius: 10)
                    .fill(PFColor.surface)
                    .frame(width: cardWidth, height: cardHeight)
                    .overlay {
                        if model.slides == nil { ProgressView() }
                    }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(slides.enumerated()), id: \.element.id) { offset, slide in
                        card(slide, isCurrent: offset == index)
                            .frame(width: cardWidth, height: cardHeight)
                            .frame(maxWidth: .infinity)
                            .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: cardHeight + 30)
                .padding(.vertical, -15)

                if slides.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(slides.indices, id: \.self) { dot in
                            Capsule()
                                .fill(dot == index ? Color.white : Color.white.opacity(0.35))
                                .frame(width: dot == index ? 18 : 4, height: 4)
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: index)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(alignment: .top) { tint(slides) }
        .onChange(of: index) { startCycle() }
        .onChange(of: model.slides?.map(\.id)) {
            if index >= (model.slides?.count ?? 0) { index = 0 }
            startCycle()
        }
        .onAppear { startCycle() }
        .onDisappear { stopTrailer(); cycle?.cancel() }
    }

    /// The current poster, blurred, behind the header and card (the mockup's coloured glow).
    @ViewBuilder
    private func tint(_ slides: [PFSlide]) -> some View {
        if slides.indices.contains(index) {
            PFRemoteImage(url: api.poster(slides[index].item, maxWidth: 300))
                .blur(radius: 50)
                .opacity(0.6)
                .frame(height: cardHeight + PFHomeLayout.headerHeight + 160)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .padding(.top, -(PFHomeLayout.headerHeight + 100))
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.6), value: index)
        }
    }

    private func card(_ slide: PFSlide, isCurrent: Bool) -> some View {
        ZStack {
            PFRemoteImage(url: api.poster(slide.item, maxWidth: 700)) {
                LinearGradient(colors: [PFColor.raised, PFColor.surface], startPoint: .top, endPoint: .bottom)
            }

            if isCurrent, let trailer {
                PFPlayerLayerView(player: trailer)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            LinearGradient(
                stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.88), location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            if isCurrent, trailer != nil {
                Button {
                    muted.toggle()
                    trailer?.isMuted = muted
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(Color(white: 0.16).opacity(0.6), in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .accessibilityLabel(muted ? "Unmute trailer" : "Mute trailer")
            }

            details(slide)
                .padding(16)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 20, y: 12)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { open(slide.item) }
    }

    private func details(_ slide: PFSlide) -> some View {
        VStack(spacing: 10) {
            if let logo = api.logo(slide.item) {
                PFRemoteImage(url: logo, contentMode: .fit, alignment: .bottom) {
                    title(slide.item.name)
                }
                .frame(maxWidth: cardWidth * 0.75)
                .frame(height: 70)
            } else {
                title(slide.item.name)
            }

            if !slide.badge.isEmpty {
                Text(slide.badge)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(PFColor.red, in: RoundedRectangle(cornerRadius: 4))
            }

            let genres = slide.item.genres.prefix(3).joined(separator: " · ")
            if !genres.isEmpty {
                Text(genres)
                    .font(.footnote)
                    .foregroundStyle(Color(white: 0.82))
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                Button {
                    play(slide.playItem)
                } label: {
                    Label(slide.playItem.canPlayNow ? "Play" : "Open", systemImage: "play.fill")
                        .font(.body.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white, in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(Color(white: 0.08))
                }
                Button {
                    open(slide.item)
                } label: {
                    Label("More Info", systemImage: "info.circle")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color(white: 0.43).opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .buttonStyle(.plain)
        }
        .multilineTextAlignment(.center)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 34, weight: .heavy))
            .lineLimit(2)
            .minimumScaleFactor(0.6)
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
                .font(.system(size: 17, weight: .bold))
                .padding(.horizontal, 12)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    if let items = row.items {
                        ForEach(items) { item in
                            PFPosterCard(item: item, imageURL: api.poster(item), showProgress: row.isContinue)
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
                            RoundedRectangle(cornerRadius: 4)
                                .fill(PFColor.surface)
                                .frame(width: PFPosterCard.width, height: PFPosterCard.height)
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
        }
    }
}

/// A 2:3 poster card. Next Up / Continue cards add a red progress bar and the episode or time left underneath.
private struct PFPosterCard: View {

    static let width: CGFloat = 104
    static let height: CGFloat = 152

    let item: PFItem
    let imageURL: URL?
    let showProgress: Bool

    private var title: String {
        item.isEpisode ? (item.seriesName ?? item.name) : item.name
    }

    private var caption: String {
        guard showProgress else { return "" }
        if item.isEpisode, !item.episodeNumber.isEmpty { return item.episodeNumber }
        return item.timeLeft
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottomLeading) {
                PFRemoteImage(url: imageURL) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(colors: [PFColor.raised, PFColor.surface], startPoint: .top, endPoint: .bottom)
                        Text(title)
                            .font(.system(size: 13, weight: .heavy))
                            .lineLimit(3)
                            .padding(8)
                    }
                }

                if let status = statusLabel {
                    Text(status)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                        .padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                if showProgress, item.playedFraction > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.3))
                            Rectangle().fill(PFColor.red).frame(width: proxy.size.width * item.playedFraction)
                        }
                    }
                    .frame(height: 3)
                }
            }
            .frame(width: Self.width, height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(RoundedRectangle(cornerRadius: 4))

            if !caption.isEmpty {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(1)
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([title, caption].filter { !$0.isEmpty }.joined(separator: ", "))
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
