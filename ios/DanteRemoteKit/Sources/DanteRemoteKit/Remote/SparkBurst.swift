import CoreGraphics
import Foundation

/// One grain of a burst, relative to the bubble's middle.
public struct Spark: Equatable, Sendable, Identifiable {
    /// The same grain all through its flight.
    public let id: Int
    public let x: CGFloat
    public let y: CGFloat
    /// Where it was a frame (a 60th of a second) before: drawn as a streak from there, the jump between two frames
    /// reads as movement, as motion blur does on film.
    public let tailX: CGFloat
    public let tailY: CGFloat
    public let radius: CGFloat
    public let opacity: CGFloat
    /// How much lighter or darker than the bubble's colour, around 1.
    public let shade: CGFloat
}

/// What a pressed answer bubble does: its symbol fills with the bubble's colour from the bottom at once, and a fine
/// dust of that colour breathes out from its edge, drifting off and fading, with no more than a slight curl; the colour
/// stays a moment, then fades back to white. Only a function of time and a seed, so every frame can ask where things
/// are, and the same seed draws the same burst.
public struct SparkBurst: Equatable, Sendable {
    public static let count = 110
    /// The last grain sets off this long after the first.
    public static let spread = 0.12
    /// Each grain's flight out: easing out, fast as it leaves the edge, slowing as it fades; long enough that no grain
    /// jumps much more than its own width between two frames.
    public static let travel = 0.55
    /// The symbol's colour: rises from the bottom in `fill`, stays `hold`, fades in `fade`.
    public static let fill = 0.22
    public static let hold = 0.35
    public static let fade = 0.3
    /// The time between two frames the streaks cover.
    public static let frame = 1.0 / 60
    public static var total: Double { max(spread + travel, fill + hold + fade) }

    struct Seed: Equatable, Sendable {
        let angle: Double
        /// Where it is born, as a share of the bubble's size from its middle: at its edge.
        let from: Double
        /// How much further out it drifts, as a share of the bubble's size.
        let reach: Double
        let delay: Double
        /// How far round it bends on its way, in radians, either way: a slight curl, not a whirl.
        let curl: Double
        let radius: Double
        let shade: Double
    }

    public let start: Date
    let seeds: [Seed]

    public init(start: Date, seed: UInt64) {
        self.start = start
        var random = SplitMix64(seed)
        seeds = (0..<Self.count).map { _ in
            Seed(
                angle: random.next(in: 0...(2 * .pi)),
                from: random.next(in: 0.45...0.56),
                reach: random.next(in: 0.15...0.45),
                delay: random.next(in: 0...(Self.spread * 0.999)),
                curl: random.next(in: -0.3...0.3),
                radius: random.next(in: 0.45...1.0),
                shade: random.next(in: 0.75...1.35)
            )
        }
    }

    /// The grains in flight at `date`: each drifts out from the edge, slowing, bending a little, shrinking and fading.
    public func sparks(at date: Date, size: CGFloat) -> [Spark] {
        let t = date.timeIntervalSince(start)
        return seeds.enumerated().compactMap { index, s in
            let p = (t - s.delay) / Self.travel
            guard p >= 0, p <= 1 else { return nil }
            let here = Self.place(s, at: p, size: size)
            let tail = Self.place(s, at: max(0, p - Self.frame / Self.travel), size: size)
            let opacity = min(1, p * 12) * (1 - Self.smooth(p))
            return Spark(id: index, x: here.x, y: here.y, tailX: tail.x, tailY: tail.y, radius: CGFloat(s.radius * (1 - 0.3 * p)),
                         opacity: CGFloat(opacity), shade: CGFloat(s.shade))
        }
    }

    /// Where a grain is a share `p` of its way out.
    private static func place(_ s: Seed, at p: Double, size: CGFloat) -> CGPoint {
        let out = easeOut(p)
        let r = (s.from + s.reach * out) * Double(size)
        let a = s.angle + s.curl * out
        return CGPoint(x: r * cos(a), y: r * sin(a))
    }

    /// Fast at first, slowing to a stop: 1 − (1 − p)³.
    private static func easeOut(_ p: Double) -> Double {
        let x = min(1, max(0, p))
        return 1 - pow(1 - x, 3)
    }

    /// Eases in and out.
    private static func smooth(_ p: Double) -> Double {
        let x = min(1, max(0, p))
        return x * x * (3 - 2 * x)
    }

    /// How full of colour the symbol is, from 0 to 1: it rises from the bottom over `fill`.
    public func level(at date: Date) -> CGFloat {
        CGFloat(Self.smooth(date.timeIntervalSince(start) / Self.fill))
    }

    /// How strong the colour is: whole until the moment it holds is over, then fading to nothing.
    public func colour(at date: Date) -> CGFloat {
        let end = Self.fill + Self.hold
        let t = date.timeIntervalSince(start)
        return t <= end ? 1 : CGFloat(max(0, 1 - (t - end) / Self.fade))
    }

    public func isOver(at date: Date) -> Bool {
        date.timeIntervalSince(start) > Self.total
    }
}

/// A small seeded random generator, so a burst can be drawn again the same.
struct SplitMix64 {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + Double(next() >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}
