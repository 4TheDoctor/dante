import Foundation

/// One playable version of a film or episode, ranked by Dante with the tastes in dante.toml.
public struct Source: Codable, Hashable, Sendable, Identifiable {
    public let hash: String
    public let fileIdx: Int?
    public let name: String
    /// Bytes, as the release states them.
    public let size: Double?
    public let resolution: String?
    public let hdr: [String]
    public let source: String?
    /// Audio languages the release states: `spa` is Castilian, `lat` Latin American Spanish.
    public let languages: [String]
    /// Ready at once on AllDebrid; nil when Dante did not check it.
    public let cached: Bool?
    public let seeders: Int?
    public let engine: String
    /// Where the Mac lists it: ceiling (the best picture, language unknown), castilian, or rest.
    public let group: String?
    /// Its languages were read from the file's own audio tracks.
    public let heard: Bool?
    /// cinema-audio: its sound was recorded in a cinema.
    public let flags: [String]?

    public var id: String { hash }

    public init(hash: String, fileIdx: Int?, name: String, size: Double?, resolution: String?, hdr: [String], source: String?, languages: [String], cached: Bool?, seeders: Int?, engine: String,
                group: String? = nil, heard: Bool? = nil, flags: [String]? = nil) {
        self.group = group
        self.heard = heard
        self.flags = flags
        self.hash = hash
        self.fileIdx = fileIdx
        self.name = name
        self.size = size
        self.resolution = resolution
        self.hdr = hdr
        self.source = source
        self.languages = languages
        self.cached = cached
        self.seeders = seeders
        self.engine = engine
    }
}

/// The versions of one title, best first, with what went wrong while looking.
public struct VersionList: Codable, Hashable, Sendable {
    public let sources: [Source]
    /// How many versions the engines found, before the list was cut to what fits on a screen.
    public let total: Int
    public let errors: [String]
    public let warnings: [String]

    public init(sources: [Source], total: Int, errors: [String], warnings: [String]) {
        self.sources = sources
        self.total = total
        self.errors = errors
        self.warnings = warnings
    }
}
