import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("The phone as the TV's remote")
@MainActor
struct RemoteControlTests {
    static let playingBody = #"{"playing":true,"paused":false,"time":749,"total":1453,"title":"El pasado de Gokū","show":"Dragon Ball Z","season":1,"episode":2,"list":{"id":"dragonballz","n":2},"thumb":"https://img.test/2.jpg","fanart":"https://img.test/fan.jpg","audio":[{"index":0,"name":"Español - AC3 stereo","language":"spa"},{"index":5,"name":"Japones - AC3 mono","language":"jpn"}],"audioIndex":0,"subtitles":[{"index":0,"name":"Español Latino","language":"spa"}],"subtitleIndex":null,"queue":{"position":1,"count":50},"volume":100,"muted":false}"#

    static func playing(paused: Bool = false, time: Int = 749, skip: String? = nil) -> NowPlaying {
        NowPlaying(playing: true, paused: paused, time: time, total: 1453, title: "El pasado de Gokū", show: "Dragon Ball Z", season: 1, episode: 2,
                   list: .init(id: "dragonballz", n: 2), thumb: nil, fanart: nil, audio: [], audioIndex: nil, subtitles: [], subtitleIndex: nil,
                   queue: .init(position: 1, count: 50), skip: skip, volume: 100, muted: false)
    }

    @Test("reads what the TV plays, and that nothing plays")
    func decode() async throws {
        let mac = FakeMac(["/kodi/now": .init(body: Self.playingBody)])
        let idle = FakeMac(["/kodi/now": .init(body: #"{"playing":false,"volume":80,"muted":true}"#)])

        let now = try await mac.api(key: "SECRET").nowPlaying(on: "haier")
        let nothing = try await idle.api().nowPlaying(on: "haier")

        #expect(now.title == "El pasado de Gokū")
        #expect(now.list == NowPlaying.ListRef(id: "dragonballz", n: 2))
        #expect(now.audio.map(\.index) == [0, 5])
        #expect(now.subtitleIndex == nil)
        #expect(now.queue?.count == 50)
        #expect(mac.requests.first?.query == ["target": "haier"])
        #expect(mac.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer SECRET")
        #expect(nothing.playing == false)
        #expect(nothing.muted == true)
        #expect(nothing.audio.isEmpty)
    }

    @Test("sends each button as the Mac reads it")
    func buttons() async throws {
        let mac = FakeMac(["/kodi/control": .init(body: #"{"ok":true}"#)])
        let api = mac.api()
        let buttons: [RemoteButton] = [.playPause, .stop, .seek(to: 600), .jump(by: -10), .next, .previous, .audio(5), .subtitle(0), .subtitle(nil), .volume(35), .mute, .key(.select), .skip]

        for b in buttons { _ = try await api.press(b, on: "haier") }

        #expect(mac.requests.allSatisfy { $0.httpMethod == "POST" && $0.url?.path == "/kodi/control" })
        #expect(mac.requests.map(\.query) == [
            ["target": "haier", "do": "playpause"],
            ["target": "haier", "do": "stop"],
            ["target": "haier", "do": "seek", "to": "600"],
            ["target": "haier", "do": "jump", "by": "-10"],
            ["target": "haier", "do": "next"],
            ["target": "haier", "do": "previous"],
            ["target": "haier", "do": "audio", "index": "5"],
            ["target": "haier", "do": "subtitle", "index": "0"],
            ["target": "haier", "do": "subtitle", "index": "off"],
            ["target": "haier", "do": "volume", "level": "35"],
            ["target": "haier", "do": "mute"],
            ["target": "haier", "do": "key", "name": "select"],
            ["target": "haier", "do": "skip"],
        ])
    }

    @Test("hears the skip button the TV shows, and none when there is none")
    func skipShown() async throws {
        let offering = FakeMac(["/kodi/now": .init(body: Self.playingBody.replacingOccurrences(of: #""queue":"#, with: #""skip":"Saltar intro","queue":"#))])
        let plain = FakeMac(["/kodi/now": .init(body: Self.playingBody)])

        #expect(try await offering.api().nowPlaying(on: "haier").skip == "Saltar intro")
        #expect(try await plain.api().nowPlaying(on: "haier").skip == nil)
    }

    @Test("skipping hides the button at once, even before the TV answers again")
    func skipPressed() async {
        let api = FakeAPI()
        api.nowResults = [.success(Self.playing(skip: "Saltar intro"))]
        let model = NowPlayingModel(api: api)
        let haier = Target(id: "haier", name: "Haier", online: true)
        await model.refresh(on: haier)
        api.nowResults = [.failure(.unreachable)]

        await model.press(.skip, on: haier)

        #expect(api.presses == ["skip → haier"])
        #expect(model.now?.skip == nil)
        #expect(model.now?.title == "El pasado de Gokū")
    }

    @Test("hears that nothing plays, and that the TV does not answer")
    func outcomes() async throws {
        let idle = FakeMac(["/kodi/control": .init(status: 409, body: #"{"error":"Nothing is playing on Haier"}"#)])
        let off = FakeMac(["/kodi/control": .init(status: 502, body: #"{"error":"Kodi on Haier did not answer"}"#)])

        #expect(try await idle.api().press(.playPause, on: "haier") == .nothingPlaying)
        #expect(try await off.api().press(.playPause, on: "haier") == .tvDidNotAnswer)
    }

    @Test("pausing shows at once, before the TV is asked again")
    func optimistic() async {
        let api = FakeAPI()
        api.nowResults = [.success(Self.playing())]
        let model = NowPlayingModel(api: api)
        let haier = Target(id: "haier", name: "Haier", online: true)
        await model.refresh(on: haier)
        api.nowResults = [.success(Self.playing(paused: true))]

        await model.press(.playPause, on: haier)

        #expect(api.presses == ["playPause → haier"])
        #expect(model.now?.paused == true)
    }

    @Test("the time runs on between looks while it plays, and stands still when paused")
    func clock() async {
        let api = FakeAPI()
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        api.nowResults = [.success(Self.playing(time: 100))]
        let model = NowPlayingModel(api: api, now: { start })
        let haier = Target(id: "haier", name: "Haier", online: true)

        await model.refresh(on: haier)

        #expect(model.position(at: start.addingTimeInterval(2.5)) == 102)
        #expect(model.position(at: start.addingTimeInterval(9999)) == 1453)

        api.nowResults = [.success(Self.playing(paused: true, time: 100))]
        await model.refresh(on: haier)
        #expect(model.position(at: start.addingTimeInterval(30)) == 100)
    }

    @Test("says when the TV stopped answering, and keeps the last thing it said")
    func tvOff() async {
        let api = FakeAPI()
        api.nowResults = [.success(Self.playing()), .failure(.server(status: 502, message: "Kodi on Haier did not answer"))]
        let model = NowPlayingModel(api: api)
        let haier = Target(id: "haier", name: "Haier", online: true)

        await model.refresh(on: haier)
        await model.refresh(on: haier)

        #expect(model.now?.title == "El pasado de Gokū")
        #expect(model.error != nil)
    }

    @Test("names what plays in one line")
    func copy() {
        #expect(Copy.nowSubtitle(Self.playing()) == "Dragon Ball Z · T1 E2 · 1 de 50 en la cola")
        #expect(Copy.clock(749) == "12:29")
    }
}
