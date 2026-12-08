import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("The catalog and a title's page")
struct CatalogTests {
    let matrix = Title(imdbId: "tt0133093", type: .movie, name: "Matrix", year: 1999, poster: nil)
    let breakingBad = Title(imdbId: "tt0903747", type: .series, name: "Breaking Bad", year: 2008, poster: nil)

    @Test("reads a film's card, with its logo, length, genres and where the rating comes from")
    func details() async throws {
        let body = #"{"imdbId":"tt0133093","type":"movie","name":"Matrix","year":1999,"plot":"Thomas Anderson.","poster":"https://img.example/p.jpg","backdrop":"https://img.example/b.jpg","logo":"https://img.example/l.png","runtime":138,"genres":["Acción","Ciencia ficción"],"rating":8.3,"source":"tmdb","warnings":[]}"#
        let mac = FakeMac(["/kodi/details": .init(body: body)])

        let card = try await mac.api().details(of: matrix)

        #expect(mac.requests.first?.query == ["type": "movie", "imdb": "tt0133093"])
        #expect(card.logo == URL(string: "https://img.example/l.png"))
        #expect(card.runtime == 138)
        #expect(card.genres == ["Acción", "Ciencia ficción"])
        #expect(card.rating == 8.3)
        #expect(card.source == .tmdb)
        #expect(card.seasons == nil)
    }

    @Test("lists the shelves, and fills one with titles that carry a backdrop")
    func shelves() async throws {
        let mac = FakeMac([
            "/kodi/shelves": .init(body: #"{"shelves":[{"id":"trending","name":"Tendencias de la semana"}],"source":"tmdb"}"#),
            "/kodi/catalog": .init(body: #"{"titles":[{"imdbId":"tt0903747","type":"series","name":"Breaking Bad","year":2008,"poster":"https://img.example/p.jpg","backdrop":"https://img.example/b.jpg","plot":"Un profesor.","rating":8.9}],"page":1,"pages":3,"source":"tmdb","warnings":[]}"#),
        ])

        let shelves = try await mac.api().shelves()
        let titles = try await mac.api().shelf("trending")

        #expect(shelves == [Shelf(id: "trending", name: "Tendencias de la semana")])
        #expect(titles.first?.backdrop == URL(string: "https://img.example/b.jpg"))
        #expect(titles.first?.plot == "Un profesor.")
        #expect(mac.requests.last?.query == ["shelf": "trending"])
    }

    @Test("asks for titles like the one open")
    func related() async throws {
        let mac = FakeMac(["/kodi/related": .init(body: #"{"titles":[{"imdbId":"tt0234215","type":"movie","name":"Matrix Reloaded","year":2003}],"source":"tmdb","warnings":[]}"#)])

        let titles = try await mac.api().related(to: matrix)

        #expect(titles.map(\.name) == ["Matrix Reloaded"])
        #expect(mac.requests.first?.query == ["type": "movie", "imdb": "tt0133093"])
    }

    @Test("reads how long each episode lasts")
    func episodeLength() async throws {
        let mac = FakeMac(["/kodi/episodes": .init(body: #"{"seasons":[{"season":1,"episodes":[{"episode":1,"title":"Piloto","released":"2008-01-20","runtime":59}]}],"source":"tmdb","warnings":[]}"#)])

        let seasons = try await mac.api().seasons(of: breakingBad)

        #expect(seasons.first?.episodes.first?.runtime == 59)
    }

    @Test("writes a length in hours and minutes")
    func runtime() {
        #expect(Copy.runtime(138) == "2 h 18 min")
        #expect(Copy.runtime(59) == "59 min")
        #expect(Copy.runtime(120) == "2 h")
    }

    @Test("sums a film up in one line: kind, year, length and two genres at most")
    func filmFacts() {
        let card = TitleDetails(imdbId: "tt0133093", type: .movie, name: "Matrix", year: 1999, runtime: 138, genres: ["Acción", "Ciencia ficción", "Thriller"], source: .tmdb)
        #expect(Copy.facts(of: card) == "Película · 1999 · 2 h 18 min · Acción, Ciencia ficción")
    }

    @Test("sums a series up with how many seasons it has")
    func seriesFacts() {
        let five = TitleDetails(imdbId: "tt0903747", type: .series, name: "Breaking Bad", year: 2008, genres: ["Drama", "Crimen"], seasons: 5, source: .tmdb)
        let one = TitleDetails(imdbId: "tt1", type: .series, name: "Miniserie", year: nil, genres: [], seasons: 1, source: .tmdb)
        #expect(Copy.facts(of: five) == "Serie · 2008 · 5 temporadas · Drama, Crimen")
        #expect(Copy.facts(of: one) == "Serie · 1 temporada")
    }

    @Test("writes the rating with a decimal comma and says whose it is")
    func rating() {
        #expect(Copy.rating(8.3) == "8,3")
        #expect(Copy.rating(9) == "9,0")
        #expect(Copy.ratingSource(.tmdb) == "de 10 en TMDB")
        #expect(Copy.ratingSource(.cinemeta) == "de 10 en IMDb")
    }

    @Test("sums an episode up with its length and the day it came out")
    func episodeFacts() {
        #expect(Copy.facts(of: Episode(episode: 1, title: "Piloto", released: "2008-01-20", thumbnail: nil, runtime: 59)) == "59 min · 20 ene 2008")
        #expect(Copy.facts(of: Episode(episode: 1, title: nil, released: nil, thumbnail: nil)) == "")
    }
}

@Suite("Filtering the versions")
struct VersionFilterTests {
    func source(_ hash: String, resolution: String = "1080p", languages: [String] = [], cached: Bool? = nil) -> Source {
        Source(hash: hash, fileIdx: nil, name: hash, size: nil, resolution: resolution, hdr: [], source: nil, languages: languages, cached: cached, seeders: nil, engine: "torrentio")
    }

    @Test("keeps the ready ones, the ones in Castilian, or the 4K ones, and counts each")
    func filters() {
        let list = [
            source("a", resolution: "2160p", languages: ["spa"], cached: true),
            source("b", resolution: "2160p", languages: ["eng"], cached: false),
            source("c", languages: ["lat", "spa"], cached: nil),
        ]
        #expect(VersionFilter.all.apply(to: list).map(\.hash) == ["a", "b", "c"])
        #expect(VersionFilter.ready.apply(to: list).map(\.hash) == ["a"])
        #expect(VersionFilter.castilian.apply(to: list).map(\.hash) == ["a", "c"])
        #expect(VersionFilter.fourK.apply(to: list).map(\.hash) == ["a", "b"])
        #expect(VersionFilter.allCases.map(\.label) == ["Todas", "AD+", "Castellano", "4K"])
    }
}

@Suite("The home screen")
@MainActor
struct HomeModelTests {
    let ready = Availability(versions: 12, castilian: true, fourK: true, ready: true)
    var noBackdrop: Title { Title(imdbId: "tt1", type: .movie, name: "Sin fondo", year: 2026, poster: nil, available: ready) }
    var saco: Title { Title(imdbId: "tt2", type: .movie, name: "En busca del saco mágico", year: 2026, poster: nil, backdrop: URL(string: "https://img.example/b.jpg"), available: ready) }

    @Test("shows the shelves of what can be watched, the first one with a backdrop on top, with its card")
    func load() async {
        let api = FakeAPI()
        api.watchableResults = [.success(WatchableFeed(shelves: [WatchableShelf(id: "films-castilian", name: "Películas nuevas en castellano", titles: [noBackdrop, saco])], checkedAt: "2026-12-07T17:32:10.236Z", building: nil, warnings: []))]
        api.detailsResult = .success(TitleDetails(imdbId: "tt2", type: .movie, name: "En busca del saco mágico", year: 2026, genres: [], source: .tmdb))
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()

        #expect(home.rows.map(\.shelf.id) == ["films-castilian"])
        #expect(home.rows.first?.titles == .loaded([noBackdrop, saco]))
        #expect(home.heroes.map(\.title) == [saco])
        #expect(home.heroes.first?.shelf == "Películas nuevas en castellano")
        #expect(home.heroCards["tt2"]?.imdbId == "tt2")
        #expect(home.checkedAt == "2026-12-07T17:32:10.236Z")
    }

    @Test("while the Mac checks for the first time, says how far it got and asks again until it is done")
    func building() async {
        let api = FakeAPI()
        api.watchableResults = [
            .success(WatchableFeed(shelves: [], checkedAt: nil, building: .init(done: 0, total: 0), warnings: [])),
            .success(WatchableFeed(shelves: [], checkedAt: nil, building: .init(done: 64, total: 99), warnings: [])),
            .success(WatchableFeed(shelves: [WatchableShelf(id: "films-castilian", name: "Películas nuevas en castellano", titles: [saco])], checkedAt: "2026-12-07T17:32:10.236Z", building: nil, warnings: [])),
        ]
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()

        #expect(api.watchableCalls == 3)
        #expect(home.building == nil)
        #expect(home.rows.map(\.shelf.id) == ["films-castilian"])
    }

    func backdropped(_ id: String, _ type: MediaType, ready isReady: Bool = true) -> Title {
        Title(imdbId: id, type: type, name: id, year: 2026, poster: nil, backdrop: URL(string: "https://img.example/\(id).jpg"),
              available: Availability(versions: 3, castilian: true, fourK: false, ready: isReady))
    }

    @Test("puts on top the films and series the Mac marks, one of each in turn, not something left halfway")
    func featured() async {
        let api = FakeAPI()
        let halfway = Title(imdbId: "tt3", type: .movie, name: "Dune", year: 2021, poster: nil, backdrop: URL(string: "https://img.example/d.jpg"), available: ready, progress: 41)
        let sopranos = backdropped("tt10", .series)
        let breaking = backdropped("tt11", .series)
        api.watchableResults = [.success(WatchableFeed(shelves: [
            WatchableShelf(id: "continue", name: "Seguir viendo", about: "Lo que dejaste a medias, según Trakt.", titles: [halfway]),
            WatchableShelf(id: "movies-for-you", name: "Películas para ti", about: "Trakt te las recomienda.", feature: true, titles: [noBackdrop, saco]),
            WatchableShelf(id: "series-for-you", name: "Series para ti", about: "Trakt te las recomienda.", feature: true, titles: [sopranos, breaking]),
        ], source: .trakt, checkedAt: "2026-12-07T17:32:10.236Z", building: nil, warnings: []))]
        api.detailsResult = .success(TitleDetails(imdbId: "tt2", type: .movie, name: "En busca del saco mágico", year: 2026, genres: [], source: .tmdb))
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()

        #expect(home.heroes.map(\.title) == [saco, sopranos, breaking])
        #expect(home.heroes.map(\.shelf) == ["Películas para ti", "Series para ti", "Series para ti"])
        #expect(home.source == .trakt)
        #expect(home.rows.map(\.about) == ["Lo que dejaste a medias, según Trakt.", "Trakt te las recomienda.", "Trakt te las recomienda."])
    }

    @Test("puts the ones ready at once first, keeps Trakt's order otherwise, and shows ten at most")
    func heroOrder() async {
        let api = FakeAPI()
        let films = (0..<12).map { backdropped("tt\(100 + $0)", .movie, ready: $0 != 0) }
        api.watchableResults = [.success(WatchableFeed(shelves: [
            WatchableShelf(id: "movies-for-you", name: "Películas para ti", feature: true, titles: films),
        ], source: .trakt, checkedAt: nil, building: nil, warnings: []))]
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()

        #expect(home.heroes.count == 10)
        #expect(home.heroes.first?.title.imdbId == "tt101")
        #expect(!home.heroes.map(\.title.imdbId).contains("tt100"))
    }

    @Test("reads the card of the one showing and the next, as the carousel turns")
    func heroCards() async {
        let api = FakeAPI()
        let films = (0..<4).map { backdropped("tt\(200 + $0)", .movie) }
        api.watchableResults = [.success(WatchableFeed(shelves: [
            WatchableShelf(id: "movies-for-you", name: "Películas para ti", feature: true, titles: films),
        ], source: .trakt, checkedAt: nil, building: nil, warnings: []))]
        api.detailsResult = .success(TitleDetails(imdbId: "tt200", type: .movie, name: "x", year: 2026, genres: [], source: .tmdb))
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()
        #expect(Set(home.heroCards.keys) == ["tt200", "tt201"])

        await home.cardsNear(2)
        #expect(Set(home.heroCards.keys) == ["tt200", "tt201", "tt202", "tt203"])
    }

    @Test("keeps the shelves on screen while the Mac looks again, and shows the new ones when it is done")
    func rebuilding() async {
        let api = FakeAPI()
        let old = WatchableShelf(id: "films-castilian", name: "Películas nuevas en castellano", titles: [saco])
        let new = WatchableShelf(id: "continue", name: "Seguir viendo", titles: [saco])
        api.watchableResults = [
            .success(WatchableFeed(shelves: [old], checkedAt: "2026-12-07T17:00:00.000Z", building: .init(done: 0, total: 3), warnings: [])),
            .success(WatchableFeed(shelves: [new], source: .trakt, checkedAt: "2026-12-07T17:32:10.236Z", building: nil, warnings: [])),
        ]
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()

        #expect(api.watchableCalls == 2)
        #expect(home.rows.map(\.shelf.id) == ["continue"])
    }

    @Test("says why when the Mac does not answer")
    func failure() async {
        let api = FakeAPI()
        api.watchableResults = [.failure(.unreachable)]
        let home = HomeModel(api: api, pollEvery: .zero)

        await home.load()

        #expect(home.error == .unreachable)
        #expect(home.rows.isEmpty)
    }

    @Test("reads what the Mac found about a title: versions, Castilian, 4K, ready, and the new episode")
    func decoding() async throws {
        let body = #"{"shelves":[{"id":"episodes-new","name":"Episodios nuevos de la semana","titles":[{"imdbId":"tt0096697","type":"series","name":"Los Simpson","year":1989,"episode":{"season":38,"episode":10,"title":"Don't Marge with Texas","released":"2026-12-06"},"available":{"versions":30,"castilian":false,"fourK":false,"ready":true}}]}],"checkedAt":"2026-12-07T17:32:10.236Z","building":null,"warnings":[]}"#
        let mac = FakeMac(["/kodi/watchable": .init(body: body)])

        let feed = try await mac.api().watchable()

        let simpsons = try #require(feed.shelves.first?.titles.first)
        #expect(simpsons.episode == NewEpisode(season: 38, episode: 10, title: "Don't Marge with Texas", released: "2026-12-06"))
        #expect(simpsons.available == Availability(versions: 30, castilian: false, fourK: false, ready: true))
        #expect(feed.building == nil)
        #expect(feed.source == nil)
    }

    @Test("reads where the shelves come from, what each one is, and how far a title was watched")
    func decodingTrakt() async throws {
        let body = #"{"shelves":[{"id":"continue","name":"Seguir viendo","about":"Lo que dejaste a medias, según Trakt.","titles":[{"imdbId":"tt1160419","type":"movie","name":"Dune","progress":41,"available":{"versions":9,"castilian":true,"fourK":true,"ready":null}}]},{"id":"movies-for-you","name":"Películas para ti","about":"Trakt te las recomienda.","feature":true,"titles":[]}],"source":"trakt","checkedAt":"2026-12-07T17:32:10.236Z","building":null,"warnings":[]}"#
        let mac = FakeMac(["/kodi/watchable": .init(body: body)])

        let feed = try await mac.api().watchable()

        #expect(feed.source == .trakt)
        #expect(feed.shelves.map(\.about) == ["Lo que dejaste a medias, según Trakt.", "Trakt te las recomienda."])
        #expect(feed.shelves.map(\.isFeatured) == [false, true])
        #expect(feed.shelves.first?.titles.first?.progress == 41)
    }
}

@Suite("A title's page")
@MainActor
struct TitleModelTests {
    let matrix = Title(imdbId: "tt0133093", type: .movie, name: "Matrix", year: 1999, poster: nil)
    let breakingBad = Title(imdbId: "tt0903747", type: .series, name: "Breaking Bad", year: 2008, poster: nil)

    @Test("looks for a film's versions while its card loads")
    func film() async {
        let api = FakeAPI()
        api.versionsResult = .success(VersionList(sources: [], total: 507, errors: [], warnings: []))
        let page = TitleModel(title: matrix, api: api)

        await page.load()

        #expect(page.versions.state == .loaded(VersionList(sources: [], total: 507, errors: [], warnings: [])))
        #expect(page.seasons.state == .idle)
    }

    @Test("opens a series on the season of its new episode")
    func newEpisodeSeason() async {
        let api = FakeAPI()
        api.seasonsResult = .success([Season(season: 1, episodes: []), Season(season: 38, episodes: [])])
        let show = Title(imdbId: "tt0096697", type: .series, name: "Los Simpson", year: 1989, poster: nil, episode: NewEpisode(season: 38, episode: 10, title: nil, released: nil))
        let page = TitleModel(title: show, api: api)

        await page.load()

        #expect(page.selectedSeason == 38)
    }

    @Test("opens a series on its first season")
    func series() async {
        let api = FakeAPI()
        api.seasonsResult = .success([Season(season: 1, episodes: []), Season(season: 2, episodes: [])])
        let page = TitleModel(title: breakingBad, api: api)

        await page.load()

        #expect(page.selectedSeason == 1)
        #expect(page.versions.state == .idle)
    }
}

@Suite("What a version's readiness means")
struct ReadinessCopyTests {
    @Test("says whether it starts at once, has to download first, or was not checked")
    func readiness() {
        #expect(Copy.readiness(.ready) == "Lista en AllDebrid: empieza al instante")
        #expect(Copy.readiness(.notReady) == "Aún no está en AllDebrid: al mandarla empieza a descargarse")
        #expect(Copy.readiness(.unchecked) == "Sin comprobar en AllDebrid")
    }
}

@Suite("The note about the last thing sent")
@MainActor
struct DismissCastTests {
    @Test("goes away when it is dismissed")
    func dismiss() async {
        let api = FakeAPI()
        let remote = RemoteModel(api: api, settings: MemorySettings())
        let source = Source(hash: "h", fileIdx: nil, name: "n", size: nil, resolution: nil, hdr: [], source: nil, languages: [], cached: true, seeders: nil, engine: "torrentio")
        await remote.cast(source, of: .movie(Title(imdbId: "tt1", type: .movie, name: "x", year: nil, poster: nil)), to: Target(id: "haier", name: "Haier", online: true))

        remote.dismissCast()

        #expect(remote.lastCast == nil)
    }
}

@Suite("Where the shelves come from")
struct LineageCopyTests {
    let now = try! Date("2026-12-07T19:40:00Z", strategy: .iso8601)

    @Test("says the shelves are the person's Trakt, checked in their engines")
    func trakt() {
        #expect(Copy.lineage(source: .trakt, checkedAt: "2026-12-07T17:32:10.236Z", now: now) == "Sale de tu Trakt, y todo tiene versiones en tus motores. Comprobado en tus motores hace 2 horas.")
    }

    @Test("says how to get them from Trakt while they are only what came out")
    func newReleases() {
        #expect(Copy.lineage(source: .tmdb, checkedAt: nil, now: now) == "Sin Trakt: son los estrenos que tienen versiones en tus motores, no tus gustos. Para ver tus estantes, conecta Trakt en el Mac con «dante trakt».")
        #expect(Copy.lineage(source: nil, checkedAt: nil, now: now) == Copy.lineage(source: .tmdb, checkedAt: nil, now: now))
    }

    @Test("marks an episode out in the last week as new")
    func fresh() {
        #expect(Copy.isNew(NewEpisode(season: 1, episode: 5, title: nil, released: "2026-12-05"), now: now))
        #expect(!Copy.isNew(NewEpisode(season: 1, episode: 5, title: nil, released: "2026-11-20"), now: now))
        #expect(!Copy.isNew(NewEpisode(season: 1, episode: 5, title: nil, released: nil), now: now))
    }
}

@Suite("When the feed was checked")
struct CheckedCopyTests {
    @Test("says how long ago the engines were asked")
    func ago() {
        let now = try! Date("2026-12-07T19:40:00Z", strategy: .iso8601)
        #expect(Copy.checked("2026-12-07T17:32:10.236Z", now: now) == "Comprobado en tus motores hace 2 horas.")
        #expect(Copy.checked("2026-12-07T19:39:30Z", now: now) == "Comprobado en tus motores hace un momento.")
        #expect(Copy.checked(nil, now: now) == nil)
    }
}
