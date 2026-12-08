import Foundation

/// What the Mac's engines and AllDebrid said about a title when the feed was checked.
public struct Availability: Codable, Hashable, Sendable {
    /// Versions left after the tastes in dante.toml (no cams, no 3D).
    public let versions: Int
    public let castilian: Bool
    public let fourK: Bool
    /// The best version is ready on AllDebrid; nil when AllDebrid could not be asked.
    public let ready: Bool?

    public init(versions: Int, castilian: Bool, fourK: Bool, ready: Bool?) {
        self.versions = versions
        self.castilian = castilian
        self.fourK = fourK
        self.ready = ready
    }
}

/// The episode of a series a shelf is about: the next one to watch, the one left halfway, or the last one out.
public struct NewEpisode: Codable, Hashable, Sendable {
    public let season: Int
    public let episode: Int
    public let title: String?
    public let released: String?

    public init(season: Int, episode: Int, title: String?, released: String?) {
        self.season = season
        self.episode = episode
        self.title = title
        self.released = released
    }
}

public struct WatchableShelf: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// Where the shelf comes from, in a sentence.
    public let about: String?
    /// The big title on top comes from this shelf.
    public let feature: Bool?
    public let titles: [Title]

    public var isFeatured: Bool { feature ?? false }

    public init(id: String, name: String, about: String? = nil, feature: Bool? = nil, titles: [Title]) {
        self.id = id
        self.name = name
        self.about = about
        self.feature = feature
        self.titles = titles
    }
}

/// Where the shelves came from: the person's Trakt, or only what came out because Trakt is not connected.
public enum FeedSource: String, Codable, Hashable, Sendable {
    case trakt, tmdb
}

/// What can be watched now: from the person's Trakt, or the new films and episodes, that the engines have.
public struct WatchableFeed: Codable, Hashable, Sendable {
    public struct Progress: Codable, Hashable, Sendable {
        public let done: Int
        public let total: Int

        public init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }
    }

    public let shelves: [WatchableShelf]
    /// nil from a Mac older than the Trakt shelves.
    public let source: FeedSource?
    /// When the engines were asked, as the Mac wrote it (ISO 8601); nil before the first check.
    public let checkedAt: String?
    /// How far the check under way got; nil when none is running.
    public let building: Progress?
    public let warnings: [String]

    public init(shelves: [WatchableShelf], source: FeedSource? = nil, checkedAt: String?, building: Progress?, warnings: [String]) {
        self.shelves = shelves
        self.source = source
        self.checkedAt = checkedAt
        self.building = building
        self.warnings = warnings
    }
}
