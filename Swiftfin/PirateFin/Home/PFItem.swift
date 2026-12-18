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
}
