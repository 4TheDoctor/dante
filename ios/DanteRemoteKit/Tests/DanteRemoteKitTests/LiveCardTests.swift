import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("The card on the locked phone")
struct LiveCardTests {
    let at = Date(timeIntervalSinceReferenceDate: 10_000)

    func playing(paused: Bool = false, time: Int = 749, total: Int = 1453, title: String = "El pasado de Gokū") -> NowPlaying {
        NowPlaying(playing: true, paused: paused, time: time, total: total, title: title, show: "Dragon Ball Z", season: 1, episode: 2,
                   list: .init(id: "dragonballz", n: 2), thumb: nil, fanart: nil, audio: [], audioIndex: nil, subtitles: [], subtitleIndex: nil,
                   queue: .init(position: 1, count: 50), volume: 100, muted: false)
    }

    var idle: NowPlaying {
        NowPlaying(playing: false, paused: false, time: 0, total: 0, title: "", show: nil, season: nil, episode: nil, list: nil, thumb: nil, fanart: nil,
                   audio: [], audioIndex: nil, subtitles: [], subtitleIndex: nil, queue: nil, volume: 80, muted: false)
    }

    @Test("says what plays and when it started, so the lock screen runs the bar on its own")
    func card() throws {
        let card = try #require(LiveCard.card(for: playing(), tv: "Haier", at: at))

        #expect(card.title == "El pasado de Gokū")
        #expect(card.subtitle == "Dragon Ball Z · T1 E2 · 1 de 50 en la cola")
        #expect(card.tv == "Haier")
        #expect(card.startedAt == at.addingTimeInterval(-749))
        #expect(card.endsAt == at.addingTimeInterval(1453 - 749))
        #expect(card.time == 749)
        #expect(!card.paused)
        #expect(LiveCard.card(for: idle, tv: "Haier", at: at) == nil)
        // Kodi still opening it: no length yet, nothing to show.
        #expect(LiveCard.card(for: playing(time: 0, total: 0), tv: "Haier", at: at) == nil)
    }

    @Test("starts when something plays, and leaves it alone while it runs as expected")
    func startAndKeep() throws {
        let first = try #require(LiveCard.card(for: playing(), tv: "Haier", at: at))

        #expect(LiveCard.change(from: nil, to: playing(), tv: "Haier", at: at) == .start(first))
        // Three seconds later it played three seconds: the card already shows that.
        #expect(LiveCard.change(from: first, to: playing(time: 752), tv: "Haier", at: at.addingTimeInterval(3)) == .keep)
    }

    @Test("changes the card when it is paused, moved, or another episode starts")
    func update() throws {
        let first = try #require(LiveCard.card(for: playing(), tv: "Haier", at: at))
        let later = at.addingTimeInterval(10)

        #expect(LiveCard.change(from: first, to: playing(paused: true, time: 759), tv: "Haier", at: later) == .update(try #require(LiveCard.card(for: playing(paused: true, time: 759), tv: "Haier", at: later))))
        #expect(LiveCard.change(from: first, to: playing(time: 1200), tv: "Haier", at: later) != .keep)
        #expect(LiveCard.change(from: first, to: playing(time: 5, title: "La unión de los dos adversarios"), tv: "Haier", at: later) != .keep)
    }

    @Test("ends when nothing plays, and keeps the card when the TV could not be asked")
    func end() throws {
        let first = try #require(LiveCard.card(for: playing(), tv: "Haier", at: at))

        #expect(LiveCard.change(from: first, to: idle, tv: "Haier", at: at) == .end)
        #expect(LiveCard.change(from: nil, to: idle, tv: "Haier", at: at) == .keep)
        #expect(LiveCard.change(from: first, to: nil, tv: "Haier", at: at) == .keep)
    }
}
