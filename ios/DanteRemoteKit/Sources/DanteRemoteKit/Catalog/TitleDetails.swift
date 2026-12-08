import Foundation

/// Where a card or a list came from, so the screen can say it.
public enum CatalogSource: String, Codable, Hashable, Sendable {
    case tmdb, cinemeta, dmm
}

/// A row of titles on the home screen: trends, in cinemas, popular series…
public struct Shelf: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// A film's or series' page: everything but its versions.
public struct TitleDetails: Codable, Hashable, Sendable {
    public let imdbId: String
    public let type: MediaType
    public let name: String
    public let year: Int?
    public let plot: String?
    public let poster: URL?
    public let backdrop: URL?
    /// The name drawn as a logo, in Spanish when there is one.
    public let logo: URL?
    /// Minutes, for a film.
    public let runtime: Int?
    public let genres: [String]
    /// Out of 10: TMDB's users when `source` is TMDB, IMDb's when it is Cinemeta.
    public let rating: Double?
    /// How many seasons a series has, the specials left out.
    public let seasons: Int?
    public let source: CatalogSource

    public init(imdbId: String, type: MediaType, name: String, year: Int?, plot: String? = nil, poster: URL? = nil, backdrop: URL? = nil, logo: URL? = nil, runtime: Int? = nil, genres: [String], rating: Double? = nil, seasons: Int? = nil, source: CatalogSource) {
        self.imdbId = imdbId
        self.type = type
        self.name = name
        self.year = year
        self.plot = plot
        self.poster = poster
        self.backdrop = backdrop
        self.logo = logo
        self.runtime = runtime
        self.genres = genres
        self.rating = rating
        self.seasons = seasons
        self.source = source
    }
}
