import Foundation
import Observation

/// The remote's screen: what the chosen TV plays, looked at again every moment, and its buttons.
@MainActor
@Observable
public final class NowPlayingModel {
    public private(set) var now: NowPlaying?
    /// Why the last look failed; what the TV said before stays on screen.
    public private(set) var error: DanteError?
    /// When the TV was last heard.
    public private(set) var heardAt: Date?
    /// The last press that found nothing playing, or a TV that did not answer.
    public private(set) var lastProblem: PressOutcome?

    private let api: DanteAPI
    private let clock: () -> Date

    public init(api: DanteAPI, now clock: @escaping () -> Date = Date.init) {
        self.api = api
        self.clock = clock
    }

    public func refresh(on target: Target) async {
        do {
            now = try await api.nowPlaying(on: target.id)
            heardAt = clock()
            error = nil
        } catch {
            self.error = .from(error)
        }
    }

    /// Looks at the TV every `every` until the task is cancelled (the screen went away).
    public func watch(_ target: Target, every: Duration = .seconds(1)) async {
        while !Task.isCancelled {
            await refresh(on: target)
            try? await Task.sleep(for: every)
        }
    }

    /// Where it is now: the last look plus the time since, while it plays.
    public func position(at date: Date) -> Int {
        guard let now, now.playing else { return 0 }
        guard !now.paused, let heardAt else { return now.time }
        let ran = now.time + Int(date.timeIntervalSince(heardAt))
        return now.total > 0 ? min(now.total, ran) : ran
    }

    /// Presses a button: the screen shows it at once, then the TV is asked how it really is.
    public func press(_ button: RemoteButton, on target: Target) async {
        if let now {
            switch button {
            case .playPause: self.now = now.with(paused: !now.paused, time: position(at: clock()))
            case .seek(let to): self.now = now.with(time: to)
            case .jump(let by): self.now = now.with(time: max(0, position(at: clock()) + by))
            case .volume(let level): self.now = now.with(volume: level)
            case .mute: self.now = now.with(muted: !now.muted)
            case .audio(let index): self.now = now.with(audioIndex: .some(index))
            case .subtitle(let index): self.now = now.with(subtitleIndex: .some(index))
            // The TV's button goes away once pressed.
            case .skip: self.now = now.with(skip: .some(nil))
            default: break
            }
            heardAt = clock()
        }
        do {
            let outcome = try await api.press(button, on: target.id)
            lastProblem = outcome == .done ? nil : outcome
        } catch {
            self.error = .from(error)
        }
        await refresh(on: target)
    }
}
