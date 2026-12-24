//
// PirateFin for iOS. The Search tab (mockup S2, port of Google TV's SearchModel): one grid of posters. Nothing typed
// shows suggestions; typing searches the library as you go and, once you pause, Deep Search looks online (Trakt /
// AniList / YTS). Online results not in the library yet go after the library's, with a red NEW badge; opening one adds it to
// PirateFin and starts its search. Shows, anime and movies only; Hentai is never shown; kids get no Deep Search.
//

import FactoryKit
import SwiftUI

extension TabItem {

    static var pirateFinSearch: TabItem {
        TabItem(id: "piratefin-search", title: "Search", systemImage: "magnifyingglass") {
            PFSearchTab()
        }
    }
}

private let pfSearchLibraries = ["Movies", "Shows", "Anime"]

private func pfIsHidden(_ genres: [String]) -> Bool {
    genres.contains { $0.caseInsensitiveCompare("hentai") == .orderedSame }
}

/// 0 = exact title, 1 = starts with the search, 2 = a word starts with it, 3 = contains it, 4 = other.
private func pfMatchScore(_ title: String, _ query: String) -> Int {
    let name = title.lowercased().trimmingCharacters(in: .whitespaces)
    let text = query.lowercased().trimmingCharacters(in: .whitespaces)
    if text.isEmpty { return 4 }
    if name == text { return 0 }
    if name.hasPrefix(text) { return 1 }
    let words = name.components(separatedBy: CharacterSet(charactersIn: " -:.,!?'\"()"))
    if words.contains(where: { $0.hasPrefix(text) }) { return 2 }
    return name.contains(text) ? 3 : 4
}

enum PFSearchEntry: Identifiable {
    case library(PFItem)
    case deep(PFInternetResult)

    var id: String {
        switch self {
        case let .library(item): item.id
        case let .deep(result): result.id
        }
    }

    var title: String {
        switch self {
        case let .library(item): item.name
        case let .deep(result): result.title
        }
    }
}

@MainActor
final class PFSearchModel: ObservableObject {

    @Published
    var query = "" {
        didSet { typed() }
    }

    @Published
    private(set) var searchTerm = ""
    @Published
    private(set) var libraryItems: [PFItem]?
    @Published
    private(set) var deepResults: [PFInternetResult] = []
    @Published
    private(set) var internetQuery = ""
    @Published
    private(set) var deepPending = false
    @Published
    private(set) var deepFailed = false
    @Published
    private(set) var opening: String?
    @Published
    var toast: String?

    let api: PFHomeAPI
    var isKids = false
    private var debounce: Task<Void, Never>?
    private var libraryTask: Task<Void, Never>?
    private var deepTask: Task<Void, Never>?

    init(api: PFHomeAPI) {
        self.api = api
    }

    func start() {
        if libraryItems == nil { loadLibrary() }
    }

    private func typed() {
        let term = query.trimmingCharacters(in: .whitespaces)
        if term.isEmpty { clearDeep() }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.apply(term)
            // Deep Search once typing has stopped for a moment longer.
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self.deepSearch()
        }
    }

    /// The keyboard's Search key: now, without waiting.
    func submit() {
        debounce?.cancel()
        apply(query.trimmingCharacters(in: .whitespaces))
        deepSearch()
    }

    private func apply(_ term: String) {
        guard term != searchTerm || libraryItems == nil else { return }
        searchTerm = term
        loadLibrary()
    }

    private func clearDeep() {
        deepTask?.cancel()
        internetQuery = ""
        deepResults = []
        deepPending = false
        deepFailed = false
    }

    private func loadLibrary() {
        libraryTask?.cancel()
        let term = searchTerm
        libraryTask = Task { [weak self] in
            guard let self else { return }
            do {
                let items = try await self.api.searchLibrary(term)
                guard !Task.isCancelled, term == self.searchTerm else { return }
                self.libraryItems = items
            } catch {
                guard !Task.isCancelled else { return }
                self.libraryItems = self.libraryItems ?? []
                self.toast = "Search failed. Is the server reachable?"
            }
        }
    }

    private func deepSearch() {
        let term = searchTerm
        guard !isKids, !term.isEmpty, term != internetQuery else { return }
        deepTask?.cancel()
        internetQuery = term
        deepResults = []
        deepFailed = false
        deepPending = true
        deepTask = Task { [weak self] in
            guard let api = self?.api else { return }
            var results: [PFInternetResult] = []
            var failed = false
            await withTaskGroup(of: [PFInternetResult]?.self) { group in
                for library in pfSearchLibraries {
                    group.addTask { try? await api.deepSearch(library: library, query: term) }
                }
                for await found in group {
                    if let found { results += found } else { failed = true }
                }
            }
            guard !Task.isCancelled, let self, self.internetQuery == term else { return }
            self.deepResults = results
            self.deepFailed = failed
            self.deepPending = false
        }
    }

    /// The grid: the library's results first, then Deep Search's after them (each best match first).
    var entries: [PFSearchEntry] {
        let items = (libraryItems ?? []).filter { !pfIsHidden($0.genres) }
        let ids = Set(items.map(\.id))
        var deep: [PFInternetResult] = []
        if !internetQuery.isEmpty, internetQuery == searchTerm {
            // One already in the library shows once, as the library item.
            deep = deepResults.filter { !pfIsHidden($0.genres) && !($0.itemId.map(ids.contains) ?? false) }
        }
        let term = searchTerm
        let sortedDeep = deep.enumerated().sorted {
            (pfMatchScore($0.element.title, term), $0.offset) < (pfMatchScore($1.element.title, term), $1.offset)
        }.map(\.element)
        let sortedItems = term.isEmpty ? items : items.enumerated().sorted {
            (pfMatchScore($0.element.name, term), $0.offset) < (pfMatchScore($1.element.name, term), $1.offset)
        }.map(\.element)
        return sortedItems.map(PFSearchEntry.library) + sortedDeep.map(PFSearchEntry.deep)
    }

    /// The item id to open: a library item's own, or the online result once it's added.
    func open(_ entry: PFSearchEntry) async -> String? {
        switch entry {
        case let .library(item):
            return item.id
        case let .deep(result):
            let query = internetQuery
            if let id = result.itemId {
                // Already in the library: open it now and add any seasons / episodes it's missing meanwhile.
                Task { _ = try? await api.openSearchResult(result, query: query) }
                return id
            }
            guard opening == nil else { return nil }
            opening = result.title
            defer { opening = nil }
            do {
                return try await api.openSearchResult(result, query: query)
            } catch {
                toast = "Couldn't add \(result.title)"
                return nil
            }
        }
    }
}

struct PFSearchTab: View {

    @Injected(\.currentUserSession)
    private var userSession

    var body: some View {
        if let userSession {
            PFSearchView(userSession: userSession)
                .id(userSession.user.id)
        } else {
            PFColor.background.ignoresSafeArea()
        }
    }
}

struct PFSearchView: View {

    let userSession: UserSession

    @StateObject
    private var model: PFSearchModel
    @Router
    private var router
    @FocusState
    private var focused: Bool

    init(userSession: UserSession) {
        self.userSession = userSession
        _model = StateObject(wrappedValue: PFSearchModel(api: PFHomeAPI(
            client: userSession.client,
            userID: userSession.user.id,
            accessToken: userSession.user.accessToken
        )))
    }

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Search")
                    .font(.system(size: 28, weight: .heavy))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                searchBar
                    .padding(.horizontal, 16)

                status
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                let entries = model.entries
                if model.libraryItems == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if entries.isEmpty, !model.deepPending, !model.searchTerm.isEmpty {
                    Text("Nothing found for \"\(model.searchTerm)\".")
                        .font(.subheadline)
                        .foregroundStyle(PFColor.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(entries) { entry in
                            Button {
                                Task {
                                    if let id = await model.open(entry) { router.route(to: .pfItem(id: id)) }
                                }
                            } label: {
                                PFSearchCard(entry: entry, image: image(entry))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(PFColor.background)
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
        .overlay {
            if let title = model.opening {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Adding \(title)…").font(.footnote)
                }
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .overlay(alignment: .bottom) { PFToast(text: $model.toast) }
        .task {
            let profile = try? await userSession.client.send(PirateFinPaths.profile(userID: userSession.user.id)).value
            model.isKids = profile?.isKids ?? false
            model.start()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(PFColor.muted)
            TextField("", text: $model.query, prompt: Text("Search shows, movies and anime").foregroundStyle(Color(white: 0.55)))
                .focused($focused)
                .submitLabel(.search)
                .onSubmit { model.submit() }
                .autocorrectionDisabled()
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(PFColor.muted)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var status: some View {
        if model.searchTerm.isEmpty {
            Text("Suggestions").font(.headline)
        } else if model.deepPending {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Deep Search is looking online…")
            }
            .font(.footnote)
            .foregroundStyle(PFColor.muted)
        } else if model.deepFailed {
            Text("Some online sources didn't answer.")
                .font(.footnote)
                .foregroundStyle(PFColor.muted)
        }
    }

    private func image(_ entry: PFSearchEntry) -> URL? {
        switch entry {
        case let .library(item): model.api.poster(item)
        case let .deep(result): result.imageUrl.flatMap(URL.init(string:))
        }
    }
}

struct PFSearchCard: View {

    let entry: PFSearchEntry
    let image: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PFRemoteImage(url: image) {
                ZStack {
                    PFColor.surface
                    Text(entry.title)
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(6)
                }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) {
                if case .deep = entry {
                    Text("NEW")
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(PFColor.red, in: RoundedRectangle(cornerRadius: 3))
                        .padding(6)
                }
            }
            Text(entry.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(PFColor.muted)
                .lineLimit(1)
        }
    }

    private var subtitle: String {
        switch entry {
        case let .library(item):
            let kind = item.type == "Movie" ? "Movie" : "Show"
            return [item.productionYear.map(String.init), kind].compactMap { $0 }.joined(separator: " · ")
        case let .deep(result):
            let kind = result.library == "Movies" ? "Movie" : result.library == "Anime" ? "Anime" : "Show"
            return [result.year.map(String.init), kind, "Not added yet"].compactMap { $0 }.joined(separator: " · ")
        }
    }
}
