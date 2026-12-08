import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("Dante's lists (the Dragon Ball ones), on the phone")
@MainActor
struct ListsTests {
    static let listsBody = #"{"lists":[{"id":"dragonball","title":"Dragon Ball · sin relleno","show":"Dragon Ball","plot":"137 de 153 episodios.","poster":"https://img.test/db.jpg","fanart":"https://img.test/db-fan.jpg","count":137,"next":null},{"id":"dragonballz","title":"Dragon Ball Z · sin relleno","show":"Dragon Ball Z","poster":"https://img.test/dbz.jpg","count":256,"next":{"n":46,"title":"Goku llega","thumb":"https://img.test/46.jpg","position":38,"tv":"Haier"}}],"asked":{"answered":["Haier"],"silent":["Magcubic"]}}"#

    let dbz = DanteList(id: "dragonballz", title: "Dragon Ball Z · sin relleno", show: "Dragon Ball Z", plot: nil, poster: nil, fanart: nil, count: 256,
                        next: ListNext(n: 46, title: "Goku llega", thumb: nil, position: 38, tv: "Haier"))

    @Test("reads the lists and the episode each goes on with")
    func lists() async throws {
        let mac = FakeMac(["/kodi/lists": .init(body: Self.listsBody)])

        let answer = try await mac.api().lists()

        #expect(answer.lists.map(\.id) == ["dragonball", "dragonballz"])
        #expect(answer.lists[0].next == nil)
        #expect(answer.lists[1].next == ListNext(n: 46, title: "Goku llega", thumb: URL(string: "https://img.test/46.jpg"), position: 38, tv: "Haier"))
        #expect(answer.lists[1].plot == nil)
        #expect(answer.asked == ListAsked(answered: ["Haier"], silent: ["Magcubic"]))
    }

    @Test("reads one list's episodes, in order")
    func oneList() async throws {
        let body = #"{"id":"dragonballz","title":"Dragon Ball Z · sin relleno","show":"Dragon Ball Z","episodes":[{"n":1,"title":"Un misterioso guerrero","season":1,"episode":1,"thumb":"https://img.test/1.jpg"},{"n":11,"title":"El camino de la serpiente"}]}"#
        let mac = FakeMac(["/kodi/list": .init(body: body)])

        let list = try await mac.api().list("dragonballz")

        #expect(mac.requests.first?.query == ["id": "dragonballz"])
        #expect(list.episodes.map(\.n) == [1, 11])
        #expect(list.episodes[0].thumb == URL(string: "https://img.test/1.jpg"))
        #expect(list.episodes[1].season == nil)
    }

    @Test("reads which episodes were seen and where one was left, from the TVs")
    func episodeState() async throws {
        let body = #"{"id":"dragonballz","title":"Dragon Ball Z · sin relleno","show":"Dragon Ball Z","episodes":[{"n":18,"title":"El final del viaje","seen":true,"lastPlayed":"2026-12-07 15:29:51"},{"n":19,"title":"La ley de la gravedad","seen":false,"resume":{"seconds":574,"total":1453},"lastPlayed":"2026-12-07 15:39:32"},{"n":20,"title":"La leyenda","seen":false}],"next":{"n":19,"title":"La ley de la gravedad","position":12,"tv":"Haier"},"asked":{"answered":["Haier"],"silent":["Magcubic"],"outdated":[]}}"#
        let mac = FakeMac(["/kodi/list": .init(body: body)])

        let list = try await mac.api().list("dragonballz")

        #expect(list.episodes.map(\.seen) == [true, false, false])
        #expect(list.episodes[1].resume == ListEpisode.Resume(seconds: 574, total: 1453))
        #expect(list.next?.n == 19)
        #expect(list.asked?.outdated == [])
        #expect(Copy.episodeState(list.episodes[0]) == "Visto")
        #expect(Copy.episodeState(list.episodes[1]) == "Lo dejaste en el 9:34 de 24:13")
        #expect(Copy.episodeState(list.episodes[2]) == nil)
        #expect(list.episodes[1].resume?.fraction == 574.0 / 1453.0)
    }

    @Test("says when a TV's add-on is too old to tell what was seen")
    func outdatedCopy() {
        let asked = ListAsked(answered: [], silent: [], outdated: ["Haier"])
        #expect(Copy.listLineage(next: nil, count: 256, asked: asked) == "El addon de Dante en Haier es antiguo: actualízalo para ver lo visto.")
    }

    @Test("plays an episode where it was left, and only when asked to")
    func castResume() async throws {
        let mac = FakeMac(["/kodi/cast": .init(body: #"{"sent":true,"target":"haier","list":"dragonballz","n":19}"#)])

        _ = try await mac.api().castEpisode(19, of: "dragonballz", resume: 574, to: "haier")
        _ = try await mac.api().castEpisode(20, of: "dragonballz", resume: nil, to: "haier")

        #expect(mac.requests[0].query["resume"] == "574")
        #expect(mac.requests[1].query["resume"] == nil)
    }

    @Test("plays an episode of a list on a TV, and hears when the TV does not answer")
    func castEpisode() async throws {
        let mac = FakeMac(["/kodi/cast": .init(body: #"{"sent":true,"target":"haier","list":"dragonballz","n":46}"#)])
        let off = FakeMac(["/kodi/cast": .init(status: 502, body: #"{"error":"Kodi on Haier did not answer"}"#)])

        #expect(try await mac.api(key: "SECRET").castEpisode(46, of: "dragonballz", resume: nil, to: "haier") == .sent)
        #expect(try await off.api().castEpisode(46, of: "dragonballz", resume: nil, to: "haier") == .tvDidNotAnswer)

        let request = try #require(mac.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/kodi/cast")
        #expect(request.query == ["target": "haier", "list": "dragonballz", "n": "46"])
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer SECRET")
    }

    @Test("the home has the lists, and still opens when the Mac has none to give")
    func home() async {
        let api = FakeAPI()
        api.watchableResults = [.success(WatchableFeed(shelves: [], checkedAt: nil, building: nil, warnings: []))]
        api.listsResult = .success(DanteLists(lists: [dbz], asked: ListAsked(answered: ["Haier"], silent: [])))
        let home = HomeModel(api: api)

        await home.load()

        #expect(home.lists == [dbz])
        #expect(home.listsAsked?.answered == ["Haier"])

        let old = FakeAPI()
        old.watchableResults = api.watchableResults
        old.listsResult = .failure(.server(status: 404, message: "not found"))
        let oldHome = HomeModel(api: old)
        await oldHome.load()
        #expect(oldHome.lists.isEmpty)
        #expect(oldHome.error == nil)
    }

    @Test("sends an episode to the TV and remembers it, as with a film")
    func remote() async {
        let api = FakeAPI()
        let settings = MemorySettings()
        let remote = RemoteModel(api: api, settings: settings)
        let haier = Target(id: "haier", name: "Haier", online: true)

        await remote.castEpisode(46, of: dbz, resume: nil, to: haier)

        #expect(api.casts == ["dragonballz#46 → haier"])
        #expect(remote.lastCast == .done(.sent, to: haier))
        #expect(settings.lastTarget == "haier")
    }

    @Test("says where a list goes on, and who said so")
    func copy() {
        let none = DanteList(id: "dragonball", title: "Dragon Ball", show: "Dragon Ball", plot: nil, poster: nil, fanart: nil, count: 137, next: nil)

        #expect(Copy.listNext(dbz) == "Sigue con el 46: Goku llega")
        #expect(Copy.listNext(none) == "137 episodios")
        #expect(Copy.listLineage(dbz, asked: ListAsked(answered: ["Haier"], silent: ["Magcubic"])) == "Vas por el 38 de 256, según Kodi en Haier.")
        #expect(Copy.listLineage(none, asked: ListAsked(answered: ["Haier"], silent: [])) == "Sin empezar, según Kodi en Haier.")
        #expect(Copy.listLineage(none, asked: ListAsked(answered: ["Haier", "Magcubic"], silent: [])) == "Sin empezar, según Kodi en Haier y Magcubic.")
        #expect(Copy.listLineage(none, asked: ListAsked(answered: [], silent: ["Haier", "Magcubic"])) == "Kodi no contestó en Haier ni en Magcubic: no sé por dónde vas.")
        #expect(Copy.listLineage(none, asked: nil) == "No sé por dónde vas.")
    }
}
