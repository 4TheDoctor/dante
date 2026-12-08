/// The chips over the list of versions.
public enum VersionFilter: CaseIterable, Hashable, Sendable {
    case all, ready, castilian, fourK

    public var label: String {
        switch self {
        case .all: "Todas"
        case .ready: "AD+"
        case .castilian: "Castellano"
        case .fourK: "4K"
        }
    }

    public func apply(to sources: [Source]) -> [Source] {
        sources.filter(matches)
    }

    public func matches(_ source: Source) -> Bool {
        switch self {
        case .all: true
        case .ready: source.cached == true
        case .castilian: source.languages.contains("spa")
        case .fourK: source.resolution == "2160p"
        }
    }
}
