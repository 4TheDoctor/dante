import Foundation
import Observation

/// A film's or series' page: its card, and its versions (a film) or its episodes (a series).
@MainActor
@Observable
public final class TitleModel {
    public let title: Title
    public let details = Loader<TitleDetails>()
    public let versions = Loader<VersionList>()
    public let seasons = Loader<[Season]>()
    public var selectedSeason: Int?

    private let api: DanteAPI

    public init(title: Title, api: DanteAPI) {
        self.title = title
        self.api = api
        // From the feed of new episodes: open on the season of the one that came out.
        selectedSeason = title.episode?.season
    }

    /// Everything at once: the versions take longest, so they start with the card, not after it.
    public func load() async {
        async let card: Void = details.load { [api, title] in try await api.details(of: title) }
        switch title.type {
        case .movie:
            await versions.load { [api, title] in try await api.versions(of: .movie(title)) }
        case .series:
            await seasons.load { [api, title] in try await api.seasons(of: title) }
            if case let .loaded(list) = seasons.state, !list.contains(where: { $0.season == selectedSeason }) {
                selectedSeason = list.first?.season
            }
        }
        await card
    }

    public func reloadVersions() async {
        await versions.load { [api, title] in try await api.versions(of: .movie(title)) }
    }
}
