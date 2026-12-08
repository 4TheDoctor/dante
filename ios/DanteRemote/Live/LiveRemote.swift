import ActivityKit
import AppIntents
import DanteRemoteKit
import Foundation

// Shared by the app and the Live Activity extension: the extension draws the card and its buttons, and the system runs
// each button in the app, even with the phone locked and the app asleep.

/// What the card on the locked phone belongs to: one TV.
nonisolated struct NowPlayingAttributes: ActivityAttributes {
    typealias ContentState = PlayingCard
    let target: String
}

/// Starts, changes or ends the card on the locked phone, from what the TV says.
enum LiveCards {
    nonisolated static func sync(_ now: NowPlaying?, target: Target?) async {
        guard let target else { return }
        let all = Activity<NowPlayingAttributes>.activities
        // A card left from another TV goes: the remote follows one TV at a time.
        for other in all where other.attributes.target != target.id {
            await other.end(nil, dismissalPolicy: .immediate)
        }
        let mine = all.filter { $0.attributes.target == target.id }
        switch LiveCard.change(from: mine.first?.content.state, to: now, tv: target.name, at: Date()) {
        case .start(let card):
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            _ = try? Activity.request(attributes: NowPlayingAttributes(target: target.id), content: content(card))
        case .update(let card):
            await mine.first?.update(content(card))
        case .end:
            for activity in mine { await activity.end(nil, dismissalPolicy: .immediate) }
        case .keep:
            break
        }
    }

    /// Past the end of the episode, the card may be about something that is no longer on.
    nonisolated static func content(_ card: PlayingCard) -> ActivityContent<PlayingCard> {
        ActivityContent(state: card, staleDate: card.paused ? nil : card.endsAt.addingTimeInterval(30))
    }
}

/// The card's buttons, run in the app: press on the TV through the Mac, then look again and redraw the card.
enum LiveRemote {
    static func run(_ button: RemoteButton?) async {
        let settings = StoredSettings()
        let card = Activity<NowPlayingAttributes>.activities.first
        guard let connection = Connection(address: settings.address, key: settings.key), !settings.key.isEmpty,
              let id = card?.attributes.target ?? settings.lastTarget else { return }
        let api = HTTPDanteAPI(connection: connection)
        if let button {
            _ = try? await api.press(button, on: id)
            // Kodi takes a moment to apply it.
            try? await Task.sleep(for: .milliseconds(500))
        }
        var now = try? await api.nowPlaying(on: id)
        if button == .skip {
            // "Siguiente episodio" leaves Kodi with nothing playing while the next one starts: the card waits for it
            // instead of ending, and stays as it was if it does not come.
            var looks = 0
            while now?.playing == false, looks < 8 {
                try? await Task.sleep(for: .seconds(1))
                now = try? await api.nowPlaying(on: id)
                looks += 1
            }
            if now?.playing == false { now = nil }
        }
        await LiveCards.sync(now, target: Target(id: id, name: card?.content.state.tv ?? id, online: true))
    }
}

struct PlayPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pausar o seguir en la tele"

    func perform() async throws -> some IntentResult {
        await LiveRemote.run(.playPause)
        return .result()
    }
}

struct JumpIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Saltar en la tele"

    @Parameter(title: "Segundos", default: 30)
    var seconds: Int

    init() {}

    init(seconds: Int) {
        self.seconds = seconds
    }

    func perform() async throws -> some IntentResult {
        await LiveRemote.run(.jump(by: seconds))
        return .result()
    }
}

struct SkipIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Saltar la intro, el resumen o los créditos en la tele"

    func perform() async throws -> some IntentResult {
        await LiveRemote.run(.skip)
        return .result()
    }
}

struct LookAgainIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mirar qué suena en la tele"

    func perform() async throws -> some IntentResult {
        await LiveRemote.run(nil)
        return .result()
    }
}
