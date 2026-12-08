import Foundation
import Observation

/// One shelf of the home screen and how far its titles got.
public struct ShelfRow: Hashable, Sendable, Identifiable {
    public let shelf: Shelf
    public var titles: LoadState<[Title]>
    /// Where the shelf comes from, in a sentence.
    public var about: String? = nil
    /// The big title on top comes from this shelf.
    public var isFeatured = false

    public var id: Shelf.ID { shelf.id }
}

/// A title big on top of the home, with the shelf it comes from.
public struct Hero: Hashable, Sendable, Identifiable {
    public let title: Title
    /// The name of its shelf ("Películas para ti"), said above it.
    public let shelf: String

    public var id: Title.ID { title.id }
}

/// The home screen: what can be watched now, a carousel of titles big on top and the shelves under it.
@MainActor
@Observable
public final class HomeModel {
    public private(set) var rows: [ShelfRow] = []
    /// The carousel on top: from the shelves the Mac marks (with Trakt, the films and series it recommends), one of
    /// each in turn, those ready at once first, and only titles with a backdrop and not left halfway.
    public private(set) var heroes: [Hero] = []
    /// The cards read so far for the carousel (logo, plot, facts), by title.
    public private(set) var heroCards: [Title.ID: TitleDetails] = [:]
    /// Why there is nothing to show, when the Mac did not answer.
    public private(set) var error: DanteError?
    /// How far the Mac's first check got, while there is nothing to show yet.
    public private(set) var building: WatchableFeed.Progress?
    /// When the engines were asked.
    public private(set) var checkedAt: String?
    public private(set) var warnings: [String] = []
    /// Whether the shelves come from the person's Trakt.
    public private(set) var source: FeedSource?
    /// Dante's lists for the TV (Dragon Ball and so on), with where each goes on.
    public private(set) var lists: [DanteList] = []
    /// Which TVs the Mac asked where the lists go on.
    public private(set) var listsAsked: ListAsked?

    /// The opinion that can still be undone, and the shelves as they were before it.
    public private(set) var pending: PendingOpinion?
    /// Why the last opinion did not reach Trakt; the title came back.
    public private(set) var opinionError: DanteError?
    private var before: (rows: [ShelfRow], heroes: [Hero])?
    private var sending: Task<Void, Never>?

    private let api: DanteAPI
    private let pollEvery: Duration
    private let undoWindow: Duration

    public init(api: DanteAPI, pollEvery: Duration = .seconds(3), undoWindow: Duration = .seconds(5)) {
        self.api = api
        self.pollEvery = pollEvery
        self.undoWindow = undoWindow
    }

    /// The person says what they think of a title: one not for them or already seen leaves the shelves at once, and
    /// Trakt hears it once `undoWindow` has passed without an undo. A second opinion sends the first at once.
    public func say(_ opinion: Opinion, of title: Title) {
        if let earlier = pending {
            sending?.cancel()
            let api = self.api
            Task { try? await api.tell(earlier.opinion, about: earlier.title) }
        }
        opinionError = nil
        before = (rows, heroes)
        if opinion.leaves {
            rows = rows.compactMap { row in
                guard let titles = row.titles.value else { return row }
                let kept = titles.filter { $0.id != title.id }
                if kept.isEmpty { return nil }
                var changed = row
                changed.titles = .loaded(kept)
                return changed
            }
            heroes.removeAll { $0.id == title.id }
        }
        hold(PendingOpinion(opinion: opinion, title: title))
    }

    /// Whether the person liked the title they just said they had seen: said while it can still be undone, Trakt
    /// hears both together, and the chance to undo starts again. Nothing to rate unless the last opinion is "seen".
    public func rate(liked: Bool) {
        guard let said = pending, case .seen = said.opinion else { return }
        sending?.cancel()
        hold(PendingOpinion(opinion: .seen(liked: liked), title: said.title))
    }

    /// Keeps an opinion pending until `undoWindow` passes without an undo, then sends it.
    private func hold(_ said: PendingOpinion) {
        pending = said
        sending = Task { [undoWindow] in
            try? await Task.sleep(for: undoWindow)
            guard !Task.isCancelled else { return }
            await self.send(said)
        }
    }

    /// Takes the last opinion back before Trakt hears it.
    public func undo() {
        sending?.cancel()
        sending = nil
        if let before {
            rows = before.rows
            heroes = before.heroes
        }
        before = nil
        pending = nil
    }

    /// Waits for the opinion on its way, if any.
    public func settle() async {
        await sending?.value
    }

    private func send(_ said: PendingOpinion) async {
        do {
            try await api.tell(said.opinion, about: said.title)
        } catch {
            // Not taken: the title comes back, and the screen says why.
            if let before, said.opinion.leaves {
                rows = before.rows
                heroes = before.heroes
            }
            opinionError = .from(error)
        }
        if pending == said {
            pending = nil
            before = nil
        }
    }

    public func load() async {
        async let listed: Void = loadLists()
        await loadFeed()
        await listed
    }

    private func loadLists() async {
        // A Mac without the lists (an older Dante) or one that cannot read them leaves the home as it is.
        guard let answer = try? await api.lists() else { return }
        lists = answer.lists
        listsAsked = answer.asked
    }

    private func loadFeed() async {
        while true {
            let feed: WatchableFeed
            do {
                feed = try await api.watchable()
            } catch {
                // A feed already on screen stays; the error only matters when there is none.
                if rows.isEmpty { self.error = .from(error) }
                return
            }
            error = nil
            apply(feed)
            // The Mac is building the lists (the first time, or again with what Trakt says now): the shelves on
            // screen stay, and the new ones replace them once it is done.
            guard feed.building != nil else { break }
            try? await Task.sleep(for: pollEvery)
            if Task.isCancelled { return }
        }
        heroes = Self.heroes(from: rows)
        await cardsNear(0)
    }

    /// How many titles the carousel turns through.
    public static let heroLimit = 10

    static func heroes(from rows: [ShelfRow]) -> [Hero] {
        let marked = rows.filter(\.isFeatured)
        let sources = (marked.isEmpty ? Array(rows.prefix(1)) : marked).map { row in
            // Something left halfway already has its own shelf: the top is for something new.
            let fit = (row.titles.value ?? []).filter { $0.backdrop != nil && $0.progress == nil }
            let ordered = fit.filter { $0.available?.ready == true } + fit.filter { $0.available?.ready != true }
            return ordered.map { Hero(title: $0, shelf: row.shelf.name) }
        }
        var taken = Set<Title.ID>()
        var turns: [Hero] = []
        for i in 0..<(sources.map(\.count).max() ?? 0) {
            for source in sources where i < source.count && taken.insert(source[i].id).inserted {
                turns.append(source[i])
            }
        }
        return Array(turns.prefix(heroLimit))
    }

    /// Reads the cards of the title showing at `index` and of the next one, so the turn finds it ready.
    public func cardsNear(_ index: Int) async {
        guard !heroes.isEmpty else { return }
        let wanted = [index, index + 1].map { heroes[$0 % heroes.count].title }.filter { heroCards[$0.id] == nil }
        await withTaskGroup(of: (Title.ID, TitleDetails?).self) { group in
            for title in wanted {
                group.addTask { [api] in (title.id, try? await api.details(of: title)) }
            }
            for await (id, card) in group {
                if let card { heroCards[id] = card }
            }
        }
    }

    private func apply(_ feed: WatchableFeed) {
        rows = feed.shelves.map { ShelfRow(shelf: Shelf(id: $0.id, name: $0.name), titles: .loaded($0.titles), about: $0.about, isFeatured: $0.isFeatured) }
        building = feed.building
        checkedAt = feed.checkedAt
        warnings = feed.warnings
        source = feed.source
    }

}
