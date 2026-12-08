import Foundation

/// A list Dante prepared for the TV's add-on (Dragon Ball without the filler, and so on). What plays each
/// episode stays on the Mac: the phone only sees the names and pictures.
public struct DanteList: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let show: String
    public let plot: String?
    public let poster: URL?
    public let fanart: URL?
    /// How many episodes the list has.
    public let count: Int
    /// The episode it goes on with, as a TV's Kodi has it; nil when no TV answered or it was not started.
    public let next: ListNext?

    public init(id: String, title: String, show: String, plot: String?, poster: URL?, fanart: URL?, count: Int, next: ListNext?) {
        self.id = id
        self.title = title
        self.show = show
        self.plot = plot
        self.poster = poster
        self.fanart = fanart
        self.count = count
        self.next = next
    }
}

/// Where a list goes on.
public struct ListNext: Codable, Hashable, Sendable {
    /// The episode's number in the series.
    public let n: Int
    public let title: String
    public let thumb: URL?
    /// Its place in the list, from 1.
    public let position: Int
    /// The TV whose Kodi said so.
    public let tv: String

    public init(n: Int, title: String, thumb: URL?, position: Int, tv: String) {
        self.n = n
        self.title = title
        self.thumb = thumb
        self.position = position
        self.tv = tv
    }
}

/// Which TVs the Mac asked where the lists go on, and which of them answered.
public struct ListAsked: Codable, Hashable, Sendable {
    public let answered: [String]
    public let silent: [String]
    /// TVs whose Dante add-on is too old to say what was seen (only for one list's episodes).
    public let outdated: [String]?

    public init(answered: [String], silent: [String], outdated: [String]? = nil) {
        self.answered = answered
        self.silent = silent
        self.outdated = outdated
    }
}

public struct DanteLists: Codable, Hashable, Sendable {
    public let lists: [DanteList]
    public let asked: ListAsked

    public init(lists: [DanteList], asked: ListAsked) {
        self.lists = lists
        self.asked = asked
    }
}

/// One episode of a list.
public struct ListEpisode: Codable, Hashable, Sendable, Identifiable {
    /// The episode's number in the series, which is how the list names it.
    public let n: Int
    public let title: String
    public let plot: String?
    public let thumb: URL?
    public let season: Int?
    public let episode: Int?
    /// Watched on some TV, as its Kodi has it.
    public let seen: Bool
    /// Where it was left, when it was.
    public let resume: Resume?
    /// When it was last played ("2026-12-07 15:39:32").
    public let lastPlayed: String?

    public var id: Int { n }

    public struct Resume: Codable, Hashable, Sendable {
        public let seconds: Int
        public let total: Int

        public init(seconds: Int, total: Int) {
            self.seconds = seconds
            self.total = total
        }

        /// How far, from 0 to 1.
        public var fraction: Double { total > 0 ? min(1, Double(seconds) / Double(total)) : 0 }
    }

    enum CodingKeys: String, CodingKey { case n, title, plot, thumb, season, episode, seen, resume, lastPlayed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        n = try c.decode(Int.self, forKey: .n)
        title = try c.decode(String.self, forKey: .title)
        plot = try c.decodeIfPresent(String.self, forKey: .plot)
        thumb = try c.decodeIfPresent(URL.self, forKey: .thumb)
        season = try c.decodeIfPresent(Int.self, forKey: .season)
        episode = try c.decodeIfPresent(Int.self, forKey: .episode)
        // An older Mac does not say: nothing was seen.
        seen = try c.decodeIfPresent(Bool.self, forKey: .seen) ?? false
        resume = try c.decodeIfPresent(Resume.self, forKey: .resume)
        lastPlayed = try c.decodeIfPresent(String.self, forKey: .lastPlayed)
    }
}

/// A list with its episodes, in order.
public struct ListDetail: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let show: String
    public let plot: String?
    public let poster: URL?
    public let fanart: URL?
    public let episodes: [ListEpisode]
    /// The episode it goes on with, worked out from what every TV kept.
    public let next: ListNext?
    /// Which TVs said what was seen.
    public let asked: ListAsked?
}
