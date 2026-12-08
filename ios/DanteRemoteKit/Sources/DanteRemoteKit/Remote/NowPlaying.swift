import Foundation

/// What a TV's Kodi is playing, as the Mac read it a moment ago.
public struct NowPlaying: Codable, Hashable, Sendable {
    public let playing: Bool
    public let paused: Bool
    /// Seconds played, and the length.
    public let time: Int
    public let total: Int
    public let title: String
    public let show: String?
    public let season: Int?
    public let episode: Int?
    /// The Dante list episode playing, when it is one.
    public let list: ListRef?
    public let thumb: URL?
    public let fanart: URL?
    public let audio: [Track]
    public let audioIndex: Int?
    public let subtitles: [Track]
    /// The subtitle on screen; nil when they are off.
    public let subtitleIndex: Int?
    public let queue: Queue?
    /// The skip button on the TV ("Saltar intro", "Saltar resumen", "Siguiente episodio"), while it shows.
    public let skip: String?
    public let volume: Int
    public let muted: Bool

    public struct ListRef: Codable, Hashable, Sendable {
        public let id: String
        public let n: Int
        public init(id: String, n: Int) {
            self.id = id
            self.n = n
        }
    }

    public struct Queue: Codable, Hashable, Sendable {
        /// From 1.
        public let position: Int
        public let count: Int
        public init(position: Int, count: Int) {
            self.position = position
            self.count = count
        }
    }

    public struct Track: Codable, Hashable, Sendable, Identifiable {
        public let index: Int
        public let name: String
        public let language: String?
        public var id: Int { index }
    }

    public init(playing: Bool, paused: Bool, time: Int, total: Int, title: String, show: String?, season: Int?, episode: Int?, list: ListRef?,
                thumb: URL?, fanart: URL?, audio: [Track], audioIndex: Int?, subtitles: [Track], subtitleIndex: Int?, queue: Queue?, skip: String? = nil,
                volume: Int, muted: Bool) {
        self.playing = playing
        self.paused = paused
        self.time = time
        self.total = total
        self.title = title
        self.show = show
        self.season = season
        self.episode = episode
        self.list = list
        self.thumb = thumb
        self.fanart = fanart
        self.audio = audio
        self.audioIndex = audioIndex
        self.subtitles = subtitles
        self.subtitleIndex = subtitleIndex
        self.queue = queue
        self.skip = skip
        self.volume = volume
        self.muted = muted
    }

    enum CodingKeys: String, CodingKey {
        case playing, paused, time, total, title, show, season, episode, list, thumb, fanart, audio, audioIndex, subtitles, subtitleIndex, queue, skip, volume, muted
    }

    /// Nothing playing comes with the volume only.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playing = try c.decode(Bool.self, forKey: .playing)
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        time = try c.decodeIfPresent(Int.self, forKey: .time) ?? 0
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        show = try c.decodeIfPresent(String.self, forKey: .show)
        season = try c.decodeIfPresent(Int.self, forKey: .season)
        episode = try c.decodeIfPresent(Int.self, forKey: .episode)
        list = try c.decodeIfPresent(ListRef.self, forKey: .list)
        thumb = try c.decodeIfPresent(URL.self, forKey: .thumb)
        fanart = try c.decodeIfPresent(URL.self, forKey: .fanart)
        audio = try c.decodeIfPresent([Track].self, forKey: .audio) ?? []
        audioIndex = try c.decodeIfPresent(Int.self, forKey: .audioIndex)
        subtitles = try c.decodeIfPresent([Track].self, forKey: .subtitles) ?? []
        subtitleIndex = try c.decodeIfPresent(Int.self, forKey: .subtitleIndex)
        queue = try c.decodeIfPresent(Queue.self, forKey: .queue)
        skip = try c.decodeIfPresent(String.self, forKey: .skip)
        volume = try c.decode(Int.self, forKey: .volume)
        muted = try c.decode(Bool.self, forKey: .muted)
    }

    func with(paused: Bool? = nil, time: Int? = nil, volume: Int? = nil, muted: Bool? = nil, audioIndex: Int?? = nil, subtitleIndex: Int?? = nil,
              skip: String?? = nil) -> NowPlaying {
        NowPlaying(playing: playing, paused: paused ?? self.paused, time: time ?? self.time, total: total, title: title, show: show, season: season,
                   episode: episode, list: list, thumb: thumb, fanart: fanart, audio: audio, audioIndex: audioIndex ?? self.audioIndex,
                   subtitles: subtitles, subtitleIndex: subtitleIndex ?? self.subtitleIndex, queue: queue, skip: skip ?? self.skip,
                   volume: volume ?? self.volume, muted: muted ?? self.muted)
    }
}

/// The arrows and keys of the remote, as Kodi names them.
public enum RemoteKey: String, Sendable, Hashable, CaseIterable {
    case up, down, left, right, select, back, home, info, menu, osd
}

/// One press of the remote.
public enum RemoteButton: Sendable, Hashable {
    case playPause, stop, next, previous, mute
    /// The skip button the TV shows, pressed from the phone; nothing happens when none shows.
    case skip
    case seek(to: Int)
    /// Seconds, negative to go back.
    case jump(by: Int)
    case audio(Int)
    /// nil turns them off.
    case subtitle(Int?)
    case volume(Int)
    case key(RemoteKey)

    public var name: String {
        switch self {
        case .playPause: "playPause"
        case .stop: "stop"
        case .next: "next"
        case .previous: "previous"
        case .mute: "mute"
        case .skip: "skip"
        case .seek: "seek"
        case .jump: "jump"
        case .audio: "audio"
        case .subtitle: "subtitle"
        case .volume: "volume"
        case .key(let key): "key.\(key.rawValue)"
        }
    }

    var queryItems: [URLQueryItem] {
        let item = { (name: String, value: String) in URLQueryItem(name: name, value: value) }
        switch self {
        case .playPause: return [item("do", "playpause")]
        case .stop: return [item("do", "stop")]
        case .next: return [item("do", "next")]
        case .previous: return [item("do", "previous")]
        case .mute: return [item("do", "mute")]
        case .skip: return [item("do", "skip")]
        case .seek(let to): return [item("do", "seek"), item("to", String(max(0, to)))]
        case .jump(let by): return [item("do", "jump"), item("by", String(by))]
        case .audio(let index): return [item("do", "audio"), item("index", String(index))]
        case .subtitle(let index): return [item("do", "subtitle"), item("index", index.map(String.init) ?? "off")]
        case .volume(let level): return [item("do", "volume"), item("level", String(min(100, max(0, level))))]
        case .key(let key): return [item("do", "key"), item("name", key.rawValue)]
        }
    }
}

public enum PressOutcome: Hashable, Sendable {
    case done
    case nothingPlaying
    case tvDidNotAnswer
}
