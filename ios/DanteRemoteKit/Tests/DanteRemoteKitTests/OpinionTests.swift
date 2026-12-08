import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("No es para mí, ya la vi, me apetece")
@MainActor
struct OpinionTests {
    let ready = Availability(versions: 3, castilian: true, fourK: false, ready: true)
    func title(_ id: String, _ type: MediaType = .series) -> Title {
        Title(imdbId: id, type: type, name: id, year: 2026, poster: nil, backdrop: URL(string: "https://img.example/\(id).jpg"), available: ready)
    }

    func home(_ api: FakeAPI) async -> HomeModel {
        api.watchableResults = [.success(WatchableFeed(shelves: [
            WatchableShelf(id: "movies-for-you", name: "Películas para ti", feature: true, titles: [title("tt1", .movie)]),
            WatchableShelf(id: "series-for-you", name: "Series para ti", feature: true, titles: [title("tt2"), title("tt3")]),
        ], source: .trakt, checkedAt: nil, building: nil, warnings: []))]
        let home = HomeModel(api: api, pollEvery: .zero, undoWindow: .milliseconds(5))
        await home.load()
        return home
    }

    @Test("sends each opinion to the Mac as it reads it")
    func query() async throws {
        let mac = FakeMac(["/kodi/opinion": .init(body: #"{"done":true}"#)])
        let api = mac.api(key: "SECRET")

        try await api.tell(.notForMe, about: title("tt9018736"))
        try await api.tell(.seen(liked: false), about: title("tt0137523", .movie))
        try await api.tell(.seen(liked: nil), about: title("tt0133093", .movie))
        try await api.tell(.want, about: title("tt0141842"))

        #expect(mac.requests.allSatisfy { $0.httpMethod == "POST" && $0.url?.path == "/kodi/opinion" })
        #expect(mac.requests.map(\.query) == [
            ["say": "not-for-me", "type": "series", "imdb": "tt9018736"],
            ["say": "seen", "liked": "false", "type": "movie", "imdb": "tt0137523"],
            ["say": "seen", "type": "movie", "imdb": "tt0133093"],
            ["say": "want", "type": "series", "imdb": "tt0141842"],
        ])
        #expect(mac.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer SECRET")
    }

    @Test("one not for the person leaves at once, and Trakt hears it once the chance to undo is over")
    func notForMe() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.notForMe, of: title("tt2"))

        #expect(home.heroes.map(\.title.imdbId) == ["tt1", "tt3"])
        #expect(home.rows[1].titles.value?.map(\.imdbId) == ["tt3"])
        #expect(home.pending?.title.imdbId == "tt2")
        #expect(api.opinions.isEmpty)

        await home.settle()

        #expect(api.opinions == ["notForMe tt2"])
        #expect(home.pending == nil)
    }

    @Test("undo puts it back where it was, and nothing is sent")
    func undo() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.seen(liked: true), of: title("tt1", .movie))
        home.undo()
        await home.settle()

        #expect(home.heroes.map(\.title.imdbId) == ["tt1", "tt2", "tt3"])
        #expect(api.opinions.isEmpty)
        #expect(home.pending == nil)
    }

    @Test("one already seen leaves at once, unasked; liked or not can be said while it can still be undone, and Trakt hears both together")
    func rateWhileUndoable() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.seen(liked: nil), of: title("tt1", .movie))
        #expect(home.heroes.map(\.title.imdbId) == ["tt2", "tt3"])
        home.rate(liked: true)
        #expect(home.pending?.opinion == .seen(liked: true))
        await home.settle()

        #expect(api.told == [.seen(liked: true)])
        #expect(home.pending == nil)
    }

    @Test("rated, it can still be undone, and nothing is sent")
    func undoRated() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.seen(liked: nil), of: title("tt1", .movie))
        home.rate(liked: false)
        home.undo()
        await home.settle()

        #expect(home.heroes.map(\.title.imdbId) == ["tt1", "tt2", "tt3"])
        #expect(api.told.isEmpty)
    }

    @Test("nothing to rate unless the last opinion is one already seen")
    func rateOnlySeen() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.want, of: title("tt3"))
        home.rate(liked: true)
        await home.settle()

        #expect(api.told == [.want])
    }

    @Test("one the person fancies stays where it is")
    func want() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.want, of: title("tt3"))
        await home.settle()

        #expect(home.heroes.map(\.title.imdbId) == ["tt1", "tt2", "tt3"])
        #expect(api.opinions == ["want tt3"])
    }

    @Test("when Trakt does not take it, it comes back and says why")
    func failure() async {
        let api = FakeAPI()
        api.tellResult = .failure(.server(status: 409, message: "Trakt is not connected"))
        let home = await home(api)

        home.say(.notForMe, of: title("tt2"))
        await home.settle()

        #expect(home.heroes.map(\.title.imdbId) == ["tt1", "tt2", "tt3"])
        #expect(home.opinionError != nil)
    }

    @Test("the note's line, short enough for one line beside Deshacer: the card that left says which title")
    func shortCopy() {
        let lines = [
            Copy.opinionLine(PendingOpinion(opinion: .notForMe, title: title("Avatar"))),
            Copy.opinionLine(PendingOpinion(opinion: .want, title: title("Los Soprano"))),
            Copy.opinionLine(PendingOpinion(opinion: .seen(liked: nil), title: title("Fight Club", .movie))),
            Copy.opinionLine(PendingOpinion(opinion: .seen(liked: nil), title: title("Scrubs"))),
            Copy.opinionLine(PendingOpinion(opinion: .seen(liked: true), title: title("Fight Club", .movie))),
            Copy.opinionLine(PendingOpinion(opinion: .seen(liked: false), title: title("Scrubs"))),
        ]
        #expect(lines == ["No volverá a salir", "Guardada en tu lista", "Vista", "Fuera de tus recomendaciones",
                          "Con un 8 en Trakt", "Con un 3 en Trakt"])
        // About 180 points of a subheadline: the room beside the symbol and Deshacer on a 390-point phone.
        #expect(lines.allSatisfy { $0.count <= 28 })
    }

    @Test("says what each opinion does, with the title, for VoiceOver")
    func copy() {
        #expect(Copy.opinionDone(PendingOpinion(opinion: .notForMe, title: title("Avatar"))) == "«Avatar» no volverá a salir")
        #expect(Copy.opinionDone(PendingOpinion(opinion: .seen(liked: true), title: title("Fight Club", .movie))) == "«Fight Club» vista, con un 8 en Trakt")
        #expect(Copy.opinionDone(PendingOpinion(opinion: .seen(liked: false), title: title("Scrubs"))) == "«Scrubs» con un 3 en Trakt, y fuera de tus recomendaciones")
        #expect(Copy.opinionDone(PendingOpinion(opinion: .seen(liked: nil), title: title("Fight Club", .movie))) == "«Fight Club» vista")
        #expect(Copy.opinionDone(PendingOpinion(opinion: .seen(liked: nil), title: title("Scrubs"))) == "«Scrubs» fuera de tus recomendaciones")
        #expect(Copy.opinionDone(PendingOpinion(opinion: .want, title: title("Los Soprano"))) == "«Los Soprano» guardada en tu lista de Trakt")
    }

    @Test("a second opinion sends the first one at once")
    func twoInARow() async {
        let api = FakeAPI()
        let home = await home(api)

        home.say(.notForMe, of: title("tt2"))
        home.say(.notForMe, of: title("tt3"))
        await home.settle()

        #expect(Set(api.opinions) == ["notForMe tt2", "notForMe tt3"])
        #expect(home.heroes.map(\.title.imdbId) == ["tt1"])
    }
}
