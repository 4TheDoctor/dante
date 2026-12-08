import Foundation

/// What the locked phone shows of what plays on the TV (a Live Activity). Small on purpose: the system takes 4 KB.
/// It says when the episode would have started had it never been paused, so the lock screen runs the bar on its own
/// while the app sleeps.
public struct PlayingCard: Codable, Hashable, Sendable {
    public var title: String
    /// The series, the episode and its place in the queue.
    public var subtitle: String
    public var tv: String
    public var paused: Bool
    /// Seconds played when the TV was last asked, and the length.
    public var time: Int
    public var total: Int
    /// When it was asked.
    public var seenAt: Date

    public var startedAt: Date { seenAt.addingTimeInterval(-Double(time)) }
    public var endsAt: Date { startedAt.addingTimeInterval(Double(total)) }

    public init(title: String, subtitle: String, tv: String, paused: Bool, time: Int, total: Int, seenAt: Date) {
        self.title = title
        self.subtitle = subtitle
        self.tv = tv
        self.paused = paused
        self.time = time
        self.total = total
        self.seenAt = seenAt
    }
}

public enum CardChange: Equatable, Sendable {
    case start(PlayingCard)
    case update(PlayingCard)
    case end
    case keep
}

public enum LiveCard {
    /// How far the card may drift from what the TV says before it is told again.
    public static let drift: TimeInterval = 5

    /// The card for what plays; nil when nothing does, or Kodi does not know its length yet.
    public static func card(for now: NowPlaying, tv: String, at date: Date) -> PlayingCard? {
        guard now.playing, now.total > 0 else { return nil }
        return PlayingCard(title: now.title.isEmpty ? "En \(tv)" : now.title, subtitle: Copy.nowSubtitle(now), tv: tv, paused: now.paused,
                           time: now.time, total: now.total, seenAt: date)
    }

    /// What to do with the card on screen, given what the TV says now (nil: it could not be asked).
    public static func change(from current: PlayingCard?, to now: NowPlaying?, tv: String, at date: Date) -> CardChange {
        guard let now else { return .keep }
        guard now.playing else { return current == nil ? .keep : .end }
        guard let card = card(for: now, tv: tv, at: date) else { return .keep }
        guard let current else { return .start(card) }
        let same = current.title == card.title && current.subtitle == card.subtitle && current.tv == card.tv && current.paused == card.paused
            && current.total == card.total
        // Playing, the card's start time says where it is now; paused, the time it shows.
        let off = card.paused ? abs(Double(current.time - card.time)) : abs(current.startedAt.timeIntervalSince(card.startedAt))
        return same && off <= drift ? .keep : .update(card)
    }
}
