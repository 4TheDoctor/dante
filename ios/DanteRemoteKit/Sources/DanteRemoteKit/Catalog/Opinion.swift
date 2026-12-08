import Foundation

/// What the person says of a title they were offered.
public enum Opinion: Hashable, Sendable {
    /// They will not watch it: Trakt hides it for good.
    case notForMe
    /// They watched it already: Trakt marks it watched and, if they said whether they liked it, rates it.
    case seen(liked: Bool?)
    /// They fancy it: on their Trakt watchlist.
    case want

    public var name: String {
        switch self {
        case .notForMe: "notForMe"
        case .seen: "seen"
        case .want: "want"
        }
    }

    /// Not for the person or already seen: it leaves the shelves.
    public var leaves: Bool { self != .want }

    var queryItems: [URLQueryItem] {
        switch self {
        case .notForMe: [URLQueryItem(name: "say", value: "not-for-me")]
        case .seen(let liked):
            [URLQueryItem(name: "say", value: "seen")] + (liked.map { [URLQueryItem(name: "liked", value: $0 ? "true" : "false")] } ?? [])
        case .want: [URLQueryItem(name: "say", value: "want")]
        }
    }
}

/// An opinion that can still be undone.
public struct PendingOpinion: Hashable, Sendable {
    public let opinion: Opinion
    public let title: Title
}

extension Copy {
    /// The line shown while the opinion can still be undone.
    /// The note's line: what the opinion did, short enough to sit in one line beside its symbol and Deshacer. The title
    /// is not in it: the card that just left says which one (VoiceOver hears `opinionDone`, with it).
    public static func opinionLine(_ pending: PendingOpinion) -> String {
        switch pending.opinion {
        case .notForMe: "No volverá a salir"
        // A series is not marked watched: that would mark every episode.
        case .seen(nil): pending.title.type == .movie ? "Vista" : "Fuera de tus recomendaciones"
        case .seen(let liked?): "Con un \(liked ? 8 : 3) en Trakt"
        case .want: "Guardada en tu lista"
        }
    }

    public static func opinionDone(_ pending: PendingOpinion) -> String {
        let name = "«\(pending.title.name)»"
        switch pending.opinion {
        case .notForMe:
            return "\(name) no volverá a salir"
        case .seen(nil):
            // A series is not marked watched: that would mark every episode.
            return pending.title.type == .movie ? "\(name) vista" : "\(name) fuera de tus recomendaciones"
        case .seen(let liked?):
            let rating = liked ? 8 : 3
            return pending.title.type == .movie ? "\(name) vista, con un \(rating) en Trakt" : "\(name) con un \(rating) en Trakt, y fuera de tus recomendaciones"
        case .want:
            return "\(name) guardada en tu lista de Trakt"
        }
    }
}
