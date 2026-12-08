import Foundation

public enum MediaType: String, Codable, Hashable, Sendable {
    case movie, series
}

/// A film or series as Dante's search or a shelf finds it, by IMDb id.
public struct Title: Codable, Hashable, Sendable, Identifiable {
    public let imdbId: String
    public let type: MediaType
    /// In Spanish when it comes from a TMDB shelf; the IMDb name from a search.
    public let name: String
    public let year: Int?
    public let poster: URL?
    /// Only the shelves bring these three; a search does not.
    public let backdrop: URL?
    public let plot: String?
    public let rating: Double?
    /// Only the feed of what can be watched brings these: what the engines found, and for a
    /// series the episode that came out.
    public let available: Availability?
    public let episode: NewEpisode?
    /// Percent watched, for what was left halfway ("Seguir viendo").
    public let progress: Int?

    public var id: String { imdbId }

    public init(imdbId: String, type: MediaType, name: String, year: Int?, poster: URL?, backdrop: URL? = nil, plot: String? = nil, rating: Double? = nil, available: Availability? = nil, episode: NewEpisode? = nil, progress: Int? = nil) {
        self.imdbId = imdbId
        self.type = type
        self.name = name
        self.year = year
        self.poster = poster
        self.backdrop = backdrop
        self.plot = plot
        self.rating = rating
        self.available = available
        self.episode = episode
        self.progress = progress
    }
}

public struct Season: Codable, Hashable, Sendable, Identifiable {
    public let season: Int
    public let episodes: [Episode]

    public var id: Int { season }

    public init(season: Int, episodes: [Episode]) {
        self.season = season
        self.episodes = episodes
    }
}

public struct Episode: Codable, Hashable, Sendable, Identifiable {
    public let episode: Int
    public let title: String?
    public let released: String?
    public let thumbnail: URL?
    /// Minutes, when TMDB knows them.
    public let runtime: Int?

    public var id: Int { episode }

    public init(episode: Int, title: String?, released: String?, thumbnail: URL?, runtime: Int? = nil) {
        self.episode = episode
        self.title = title
        self.released = released
        self.thumbnail = thumbnail
        self.runtime = runtime
    }
}

/// What is to be played: a film, or one episode of a series.
public struct MediaRef: Hashable, Sendable, Identifiable {
    public var id: Self { self }

    public let title: Title
    public let season: Int?
    public let episode: Int?
    /// Percent to start at, for what was left halfway; only the TV reads it.
    public let resume: Int?

    public static func movie(_ title: Title, resume: Int? = nil) -> MediaRef {
        MediaRef(title: title, season: nil, episode: nil, resume: resume)
    }

    public static func episode(_ episode: Int, season: Int, of show: Title, resume: Int? = nil) -> MediaRef {
        MediaRef(title: show, season: season, episode: episode, resume: resume)
    }

    /// The fields Dante's API reads to search a title and the add-on reads to file it.
    var queryItems: [URLQueryItem] {
        var items = [
            URLQueryItem(name: "type", value: title.type.rawValue),
            URLQueryItem(name: "imdb", value: title.imdbId),
            URLQueryItem(name: "title", value: title.name),
        ]
        if let year = title.year { items.append(URLQueryItem(name: "year", value: String(year))) }
        if let season { items.append(URLQueryItem(name: "season", value: String(season))) }
        if let episode { items.append(URLQueryItem(name: "episode", value: String(episode))) }
        return items
    }
}
