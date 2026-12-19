//
// PirateFin for iOS. The parts of an item Home shows, including PirateFin's own fields (ReleaseStatus,
// BackupImageUrl, IsReadyToPlay) that the Jellyfin SDK drops. Port of Google TV's PfItem.
//

import Foundation
import JellyfinAPI

struct PFUserData: Decodable, Hashable, Sendable {

    var played = false
    var playedPercentage: Double?
    var playbackPositionTicks: Int64 = 0
    var lastPlayedDate: Date?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        played = values.pfValue("Played") ?? false
        playedPercentage = values.pfValue("PlayedPercentage")
        playbackPositionTicks = values.pfValue("PlaybackPositionTicks") ?? 0
        lastPlayedDate = PFDate.parse(values.pfValue("LastPlayedDate"))
    }
}

struct PFItem: Decodable, Hashable, Identifiable, Sendable {

    var id: String = ""
    var name: String = ""
    var type: String = ""
    var seriesId: String?
    var seriesName: String?
    var seriesPrimaryImageTag: String?
    var imageTags: [String: String] = [:]
    var backdropImageTags: [String] = []
    var parentIndexNumber: Int?
    var indexNumber: Int?
    var productionYear: Int?
    var overview: String?
    var genres: [String] = []
    var runTimeTicks: Int64?
    var userData: PFUserData?
    var parentLogoItemId: String?
    var parentLogoImageTag: String?
    // PirateFin
    var releaseStatus: String?
    var backupImageUrl: String?
    var isReadyToPlay: Bool?
    var firstAiring: String?
    // Details pages
    var seasonId: String?
    var seasonName: String?
    var premiereDate: String?
    var communityRating: Double?
    var officialRating: String?
    var seriesStatus: String?
    var childCount: Int?
    var canDelete = false
    var isInternet = false
    var isSubscribed: Bool?
    var isAnime: Bool?
    var subscriptionLanguage: String?
    var parentBackdropItemId: String?
    var parentBackdropImageTags: [String] = []

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        id = values.pfValue("Id") ?? ""
        name = values.pfValue("Name") ?? ""
        type = values.pfValue("Type") ?? ""
        seriesId = values.pfValue("SeriesId")
        seriesName = values.pfValue("SeriesName")
        seriesPrimaryImageTag = values.pfValue("SeriesPrimaryImageTag")
        imageTags = values.pfValue("ImageTags") ?? [:]
        backdropImageTags = values.pfValue("BackdropImageTags") ?? []
        parentIndexNumber = values.pfValue("ParentIndexNumber")
        indexNumber = values.pfValue("IndexNumber")
        productionYear = values.pfValue("ProductionYear")
        overview = values.pfValue("Overview")
        genres = values.pfValue("Genres") ?? []
        runTimeTicks = values.pfValue("RunTimeTicks")
        userData = values.pfValue("UserData")
        parentLogoItemId = values.pfValue("ParentLogoItemId")
        parentLogoImageTag = values.pfValue("ParentLogoImageTag")
        releaseStatus = values.pfValue("ReleaseStatus")
        backupImageUrl = values.pfValue("BackupImageUrl")
        isReadyToPlay = values.pfValue("IsReadyToPlay")
        firstAiring = values.pfValue("FirstAiring")
        seasonId = values.pfValue("SeasonId")
        seasonName = values.pfValue("SeasonName")
        premiereDate = values.pfValue("PremiereDate")
        communityRating = values.pfValue("CommunityRating")
        officialRating = values.pfValue("OfficialRating")
        seriesStatus = values.pfValue("Status")
        childCount = values.pfValue("ChildCount")
        canDelete = values.pfValue("CanDelete") ?? false
        isInternet = values.pfValue("IsInternet") ?? false
        isSubscribed = values.pfValue("IsSubscribed")
        isAnime = values.pfValue("IsAnime")
        subscriptionLanguage = values.pfValue("SubscriptionLanguage")
        parentBackdropItemId = values.pfValue("ParentBackdropItemId")
        parentBackdropImageTags = values.pfValue("ParentBackdropImageTags") ?? []
    }

    var airDate: Date? { PFDate.parse(firstAiring) }

    /// Waiting for a release: not aired, still searching, nothing found, or a source to pick.
    var isAwaitingRelease: Bool {
        guard let status = releaseStatus else { return false }
        return status != "Downloaded" && status != "Available" && status != "Downloading"
    }

    /// Opening it starts (or follows) its download: Play waits until enough is on disk.
    var isDownloadingVideo: Bool {
        releaseStatus == "Available" || releaseStatus == "Downloading" || isReadyToPlay == false
    }

    /// PirateFin series, seasons and episodes (web: isPirateFinTvItem).
    var isPirateFinTv: Bool {
        ((type == "Series" || type == "Season") && isInternet) || (type == "Episode" && releaseStatus != nil)
    }

    var isResumable: Bool { (userData?.playbackPositionTicks ?? 0) > 0 }

    var isPlayed: Bool { userData?.played == true }

    /// The status line under an episode or on a card (web: getStatusText); nil for regular / downloaded items.
    func statusText(now: Date = Date()) -> String? {
        switch releaseStatus {
        case "Unaired":
            guard let air = airDate else { return "Coming soon" }
            let remaining = air.timeIntervalSince(now)
            if remaining > 0, remaining < 86400 {
                let minutes = max(1, Int(remaining / 60))
                return minutes >= 60 ? "Airs in \(minutes / 60)h \(minutes % 60)m" : "Airs in \(minutes)m"
            }
            return "Airs \(PFDate.airTime(air, now: now))"
        case "Searching": return "Finding a release…"
        case "ChooseSource": return "Choose a source"
        case "Available": return "Ready"
        case "NotFound": return "No release found"
        default: return nil
        }
    }

    /// "24m" / "1h 5m".
    var runtimeText: String? {
        guard let ticks = runTimeTicks, ticks > 0 else { return nil }
        let minutes = Int((Double(ticks) / 600_000_000).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    var isEpisode: Bool { type == "Episode" }

    /// The series for an episode, else the item: rows and the billboard show one entry per title.
    var titleId: String { isEpisode ? (seriesId ?? id) : id }

    /// "S2:E5", or "" when the episode isn't numbered.
    var episodeNumber: String {
        guard let season = parentIndexNumber, let episode = indexNumber else { return "" }
        return "S\(season):E\(episode)"
    }

    /// Can't be opened or played yet: not aired, still searching or nothing found.
    var isWaiting: Bool {
        releaseStatus == "Unaired" || releaseStatus == "Searching" || releaseStatus == "NotFound"
    }

    /// Playable right now (not waiting for its release or its download).
    var canPlayNow: Bool {
        if isReadyToPlay == false { return false }
        guard let status = releaseStatus else { return true }
        return status == "Downloaded"
    }

    var playedFraction: Double {
        if let percentage = userData?.playedPercentage { return min(max(percentage / 100, 0), 1) }
        guard let runTime = runTimeTicks, runTime > 0, let position = userData?.playbackPositionTicks else { return 0 }
        return min(max(Double(position) / Double(runTime), 0), 1)
    }

    /// "23 min left" / "1 h 5 min left", or "" when the progress isn't known.
    var timeLeft: String {
        let runTime = runTimeTicks ?? 0
        let position = userData?.playbackPositionTicks ?? 0
        guard runTime > 0, position > 0, position < runTime else { return "" }
        let minutes = max(1, Int((Double(runTime - position) / 600_000_000).rounded()))
        let hours = minutes / 60
        if hours == 0 { return "\(minutes) min left" }
        if minutes % 60 != 0 { return "\(hours) h \(minutes % 60) min left" }
        return "\(hours) h left"
    }
}

struct PFItemsResult: Decodable, Sendable {

    var items: [PFItem] = []
    var totalRecordCount = 0

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        items = values.pfValue("Items") ?? []
        totalRecordCount = values.pfValue("TotalRecordCount") ?? 0
    }
}

struct PFNamedItem: Decodable, Hashable, Sendable {

    var id: String = ""
    var name: String = ""

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        id = values.pfValue("Id") ?? ""
        name = values.pfValue("Name") ?? ""
    }
}

struct PFNamedItemsResult: Decodable, Sendable {

    var items: [PFNamedItem] = []

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        items = values.pfValue("Items") ?? []
    }
}

struct PFRankedGenre: Decodable, Hashable, Sendable {

    var name: String = ""
    var titles = 0

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        name = values.pfValue("Name") ?? ""
        titles = values.pfValue("Titles") ?? 0
    }
}

struct PFGenreRanking: Decodable, Sendable {

    var genres: [PFRankedGenre] = []
    var discovery: [PFRankedGenre] = []

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: PFCodingKey.self)
        genres = values.pfValue("Genres") ?? []
        discovery = values.pfValue("Discovery") ?? []
    }
}

enum PFDate {

    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Jellyfin dates come with 7 fraction digits and sometimes no zone; ISO8601DateFormatter wants 3 and a zone.
    static func parse(_ text: String?) -> Date? {
        guard var text, !text.isEmpty else { return nil }
        if let dot = text.firstIndex(of: ".") {
            let afterDot = text[text.index(after: dot)...]
            let digits = afterDot.prefix { $0.isNumber }
            let rest = afterDot.dropFirst(digits.count)
            text = String(text[..<dot]) + "." + String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0) + rest
        }
        if !(text.hasSuffix("Z") || text.contains("+") || text.dropFirst(10).contains("-")) {
            text += "Z"
        }
        return withFraction.date(from: text) ?? plain.date(from: text)
    }

    static func iso(_ date: Date) -> String {
        plain.string(from: date)
    }

    /// "Today 9:00 PM", "Tomorrow 9:00 PM", or "Fri, Oct 24, 9:00 PM" (web: formatAirTime).
    static func airTime(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }

    /// "Oct 6, 2023".
    static func day(_ text: String?) -> String? {
        parse(text)?.formatted(date: .abbreviated, time: .omitted)
    }
}
