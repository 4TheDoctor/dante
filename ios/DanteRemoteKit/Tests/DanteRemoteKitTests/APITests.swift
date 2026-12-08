import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("Talking to Dante on the Mac")
struct APITests {
    let matrix = Title(imdbId: "tt0133093", type: .movie, name: "The Matrix", year: 1999, poster: nil)
    let breakingBad = Title(imdbId: "tt0903747", type: .series, name: "Breaking Bad", year: 2008, poster: nil)
    let source = Source(hash: String(repeating: "a", count: 40), fileIdx: nil, name: "The.Matrix.2160p", size: nil, resolution: "2160p", hdr: ["DV"], source: nil, languages: ["spa"], cached: true, seeders: nil, engine: "torrentio")

    @Test("reads the Mac's address as typed, adding http and Dante's port when missing")
    func connectionAddress() {
        #expect(Connection(address: "192.168.1.44:7880", key: "K")?.baseURL.absoluteString == "http://192.168.1.44:7880")
        #expect(Connection(address: " 192.168.1.44 ", key: "K")?.baseURL.absoluteString == "http://192.168.1.44:7880")
        #expect(Connection(address: "http://mac.local:7880/", key: "K")?.baseURL.absoluteString == "http://mac.local:7880")
        #expect(Connection(address: "", key: "K") == nil)
    }

    @Test("searches titles by name and reads their posters")
    func titles() async throws {
        let mac = FakeMac(["/kodi/titles": .init(body: #"{"titles":[{"imdbId":"tt0133093","type":"movie","name":"The Matrix","year":1999,"releaseInfo":"1999","poster":"https://img.example/m.jpg"}]}"#)])

        let titles = try await mac.api().titles(matching: "matrix")

        #expect(titles == [Title(imdbId: "tt0133093", type: .movie, name: "The Matrix", year: 1999, poster: URL(string: "https://img.example/m.jpg"))])
        #expect(mac.requests.first?.query == ["q": "matrix"])
    }

    @Test("asks the versions of one episode, and reads a source whose cache was not checked")
    func versionsOfAnEpisode() async throws {
        let body = #"{"sources":[{"hash":"\#(String(repeating: "b", count: 40))","name":"Breaking.Bad.S03E06.1080p","size":2147483648,"resolution":"1080p","hdr":[],"languages":["spa"],"cached":null,"seeders":12,"engine":"torrentio"}],"total":31,"errors":[],"warnings":["AllDebrid cache check failed"]}"#
        let mac = FakeMac(["/kodi/sources": .init(body: body)])
        let media = MediaRef.episode(6, season: 3, of: breakingBad)

        let list = try await mac.api().versions(of: media)

        #expect(mac.requests.first?.query == ["type": "series", "imdb": "tt0903747", "title": "Breaking Bad", "year": "2008", "season": "3", "episode": "6"])
        #expect(list.total == 31)
        #expect(list.sources.first?.cached == nil)
        #expect(list.sources.first?.size == 2_147_483_648)
        #expect(list.warnings == ["AllDebrid cache check failed"])
    }

    @Test("reads the seasons and episodes of a series")
    func seasons() async throws {
        let mac = FakeMac(["/kodi/episodes": .init(body: #"{"seasons":[{"season":1,"episodes":[{"episode":1,"title":"Pilot","released":"2008-01-20"}]}]}"#)])

        let seasons = try await mac.api().seasons(of: breakingBad)

        #expect(seasons == [Season(season: 1, episodes: [Episode(episode: 1, title: "Pilot", released: "2008-01-20", thumbnail: nil)])])
        #expect(mac.requests.first?.query == ["imdb": "tt0903747"])
    }

    @Test("lists the TVs with the remote key")
    func targets() async throws {
        let mac = FakeMac(["/kodi/targets": .init(body: #"{"targets":[{"id":"haier","name":"Haier","online":true}]}"#)])

        let targets = try await mac.api(key: "SECRET").targets()

        #expect(targets == [Target(id: "haier", name: "Haier", online: true)])
        #expect(mac.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer SECRET")
    }

    @Test("tells a refused key from a Mac that has no key yet")
    func keyProblems() async {
        await #expect(throws: DanteError.unauthorized) {
            try await FakeMac(["/kodi/targets": .init(status: 401, body: #"{"error":"wrong"}"#)]).api().targets()
        }
        await #expect(throws: DanteError.noKeyOnMac) {
            try await FakeMac(["/kodi/targets": .init(status: 503, body: #"{"error":"none"}"#)]).api().targets()
        }
    }

    @Test("says the Mac is unreachable when nothing answers")
    func macOff() async {
        await #expect(throws: DanteError.unreachable) {
            try await FakeMac(failing: .cannotConnectToHost).api().titles(matching: "matrix")
        }
    }

    @Test("sends a version to a TV with what the add-on needs to file it")
    func cast() async throws {
        let mac = FakeMac(["/kodi/cast": .init(body: #"{"sent":true,"target":"haier","magnet":"100"}"#)])

        let outcome = try await mac.api().cast(source, of: .movie(matrix), to: "haier")

        #expect(outcome == .sent)
        let request = try #require(mac.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.query == ["target": "haier", "hash": source.hash, "type": "movie", "imdb": "tt0133093", "title": "The Matrix", "year": "1999"])
    }

    @Test("tells the TV where to start what was left halfway, and only when sending it")
    func castResume() async throws {
        let mac = FakeMac(["/kodi/cast": .init(body: #"{"sent":true,"target":"haier","magnet":"100"}"#), "/kodi/sources": .init(body: #"{"sources":[],"total":0,"errors":[],"warnings":[]}"#)])
        let halfway = MediaRef.movie(matrix, resume: 41)

        _ = try await mac.api().versions(of: halfway)
        _ = try await mac.api().cast(source, of: halfway, to: "haier")

        #expect(mac.requests.first?.query["resume"] == nil)
        #expect(mac.requests.last?.query["resume"] == "41")
    }

    @Test("hears when the version is still downloading, and when the TV does not answer")
    func castProblems() async throws {
        let notReady = FakeMac(["/kodi/cast": .init(status: 409, body: #"{"sent":false,"ready":false,"magnet":"100","error":"not ready"}"#)])
        let tvOff = FakeMac(["/kodi/cast": .init(status: 502, body: #"{"error":"Kodi on Haier did not answer"}"#)])

        #expect(try await notReady.api().cast(source, of: .movie(matrix), to: "haier") == .notReady)
        #expect(try await tvOff.api().cast(source, of: .movie(matrix), to: "haier") == .tvDidNotAnswer)
    }
}
