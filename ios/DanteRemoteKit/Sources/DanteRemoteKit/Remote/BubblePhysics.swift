import CoreGraphics
import Foundation
import Observation

/// The bubbles' physics, one step per frame: each is held by a soft spring to a point that drifts slowly around its
/// place; a grabbed one follows the finger through a rubber band; touching ones push each other apart and bounce;
/// when the carousel turns, each hops once on top of its spring; speed stretches them along their way and squashes
/// them across it.
@MainActor
@Observable
public final class BubblePhysics {
    public struct State: Sendable {
        public var offset: CGPoint = .zero
        public var velocity: CGVector = .zero
        public var scaleX: CGFloat = 1
        public var scaleY: CGFloat = 1
    }

    public init() {}

    /// What is drawn: each spring with the wave's hop on top. Not observed: it is stepped and read in the same pass of a
    /// view that redraws every frame (a `TimelineView`); observed, each step would ask for a second pass a frame.
    @ObservationIgnored public private(set) var states: [Int: State] = [:]
    /// The springs alone.
    @ObservationIgnored private var bodies: [Int: State] = [:]
    private var poked: [Int: Int] = [:]
    @ObservationIgnored private var grabbed: [Int: CGSize] = [:]
    /// The wave's hops, waiting for or in their moment: when each starts, and which way it leans (1 right, -1 left).
    @ObservationIgnored private var hops: [(id: Int, at: Date, lean: CGFloat)] = []
    @ObservationIgnored private var last: Date?

    /// How far each drifts from its place: barely, as if suspended.
    public static let drift: CGFloat = 2.2
    /// How slowly: one slow turn every half a minute or so.
    private let pace: Double = 0.22
    private let phases: [Double] = [0, 2.3, 4.4, 1.2]
    /// The spring back to place: one clear bounce (damping ratio 0.5) and a let-go bubble still in about 0.45 s, as
    /// the user asked (150 / 7.5 took 1.1 s; 190 / 14, 0.63 s).
    private let stiffness: CGFloat = 290
    private let damping: CGFloat = 17
    /// How far the rubber band lets a bubble go from its place.
    public static let reach: CGFloat = 48
    /// A page let go is a spring let go: its tension goes through the bubbles. Each one is lifted at once (moving in
    /// the very first frame), tops out `hopHeight` up after about 45 ms, swings a little below its place, and rests:
    /// a sine of period `springPeriod` dying away with time constant `springFade`. The next one gets it `propagation`
    /// later. Every page let go adds its own (they never cancel one another), softly held under `hopCap` when they
    /// pile up.
    public static let hopHeight: CGFloat = 9
    public static let springPeriod = 0.24
    public static let springFade = 0.08
    public static let propagation = 0.03
    /// By then a spring has died away to nothing anyone can see.
    public static let settle = 0.45
    public static let hopCap: CGFloat = 15
    /// How far a spring leans the way the page went, against how high it lifts.
    private static let lean = 0.3
    /// The swing's size before it dies away, so that its top is `hopHeight`: the top comes where tan(ωt) = ω·fade.
    private static let springReach: Double = {
        let w = 2 * Double.pi / springPeriod
        let top = atan(w * springFade) / w
        return Double(hopHeight) / (exp(-top / springFade) * sin(w * top))
    }()
    /// How slowly the stretch follows the speed, in seconds: it eases in and out instead of snapping in one frame.
    private let stretchLag = 0.045

    public func state(_ id: Int) -> State { states[id] ?? State() }
    public func pokes(_ id: Int) -> Int { poked[id] ?? 0 }

    public func grab(_ id: Int, _ translation: CGSize) {
        grabbed[id] = translation
    }

    public func release(_ id: Int, _ velocity: CGSize) {
        grabbed[id] = nil
        var s = bodies[id] ?? State()
        // Let go with the finger's speed, a little tamed.
        s.velocity = CGVector(dx: velocity.width * 0.5, dy: velocity.height * 0.5)
        bodies[id] = s
    }

    /// A tap: a little hop.
    public func poke(_ id: Int) {
        var s = bodies[id] ?? State()
        s.velocity.dy -= 480
        bodies[id] = s
        poked[id, default: 0] += 1
    }

    /// The carousel turned: the page's spring goes through the bubbles, from the first to the last, or `leftward` from
    /// the last to the first, as the finger went. However quick the swipes, each one adds its own.
    public func wave(count: Int, at date: Date, leftward: Bool = false) {
        hops.removeAll { date.timeIntervalSince($0.at) >= Self.settle }
        for n in 0..<count {
            let i = leftward ? count - 1 - n : n
            hops.append((i, date.addingTimeInterval(Double(n) * Self.propagation), leftward ? -1 : 1))
        }
    }

    /// One frame, every bubble of the same size.
    public func step(to date: Date, count: Int, size: CGFloat, gap: CGFloat, float: Bool) {
        step(to: date, sizes: Array(repeating: size, count: count), gap: gap, float: float)
    }

    /// One frame, each bubble its own size (the middle one may be bigger), `gap` apart at rest.
    public func step(to date: Date, sizes: [CGFloat], gap: CGFloat, float: Bool) {
        defer { last = date }
        let count = sizes.count
        guard let last, count > 0 else { return }
        let dt = CGFloat(min(1.0 / 30.0, max(0, date.timeIntervalSince(last))))
        guard dt > 0 else { return }
        let t = date.timeIntervalSinceReferenceDate
        var next = (0..<count).map { bodies[$0] ?? State() }

        for i in 0..<count {
            if let pull = grabbed[i] {
                let p = CGPoint(x: rubber(pull.width), y: rubber(pull.height))
                next[i].velocity = CGVector(dx: (p.x - next[i].offset.x) / dt, dy: (p.y - next[i].offset.y) / dt)
                next[i].offset = p
                continue
            }
            let phase = phases[i % phases.count]
            let target = float
                ? CGPoint(x: Self.drift * CGFloat(sin(t * pace + phase)), y: Self.drift * 0.8 * CGFloat(cos(t * pace * 0.77 + phase * 1.4)))
                : .zero
            var v = next[i].velocity
            v.dx += (stiffness * (target.x - next[i].offset.x) - damping * v.dx) * dt
            v.dy += (stiffness * (target.y - next[i].offset.y) - damping * v.dy) * dt
            next[i].velocity = v
            next[i].offset.x += v.dx * dt
            next[i].offset.y += v.dy * dt
        }

        // Every pair that touches (their middles closer than the sum of their radii) pushes apart and bounces; a
        // grabbed one does not give way. Where each one's middle sits at rest, from the row's left edge:
        var middles: [CGFloat] = []
        for (i, size) in sizes.enumerated() {
            middles.append(i == 0 ? size / 2 : middles[i - 1] + (sizes[i - 1] + size) / 2 + gap)
        }
        for _ in 0..<2 {
            for i in 0..<count {
                for j in (i + 1)..<max(i + 1, count) {
                    let dx = middles[j] - middles[i] + next[j].offset.x - next[i].offset.x
                    let dy = next[j].offset.y - next[i].offset.y
                    let d = max(0.001, (dx * dx + dy * dy).squareRoot())
                    let touching = (sizes[i] + sizes[j]) / 2 + 1
                    guard d < touching else { continue }
                    let nx = dx / d, ny = dy / d
                    let (wi, wj): (CGFloat, CGFloat) = switch (grabbed[i] != nil, grabbed[j] != nil) {
                    case (true, false): (0, 1)
                    case (false, true): (1, 0)
                    case (true, true): (0, 0)
                    case (false, false): (0.5, 0.5)
                    }
                    let overlap = touching - d
                    next[i].offset.x -= nx * overlap * wi
                    next[i].offset.y -= ny * overlap * wi
                    next[j].offset.x += nx * overlap * wj
                    next[j].offset.y += ny * overlap * wj
                    let closing = (next[j].velocity.dx - next[i].velocity.dx) * nx + (next[j].velocity.dy - next[i].velocity.dy) * ny
                    if closing < 0 {
                        let impulse = -closing * 1.6
                        next[i].velocity.dx -= nx * impulse * wi
                        next[i].velocity.dy -= ny * impulse * wi
                        next[j].velocity.dx += nx * impulse * wj
                        next[j].velocity.dy += ny * impulse * wj
                    }
                }
            }
        }

        for i in 0..<count { bodies[i] = next[i] }

        // What is drawn: the spring, and on top of it the hop, unless the finger holds the bubble.
        for i in 0..<count where grabbed[i] == nil {
            let hop = hop(of: i, at: date)
            next[i].offset.x += hop.offset.x
            next[i].offset.y += hop.offset.y
            next[i].velocity.dx += hop.velocity.dx
            next[i].velocity.dy += hop.velocity.dy
        }
        hops.removeAll { date.timeIntervalSince($0.at) >= Self.settle }

        // Stretch along the way it goes, squash across it, following the speed softly; a grabbed one stretches
        // toward the finger at once.
        let follow = CGFloat(1 - exp(-Double(dt) / stretchLag))
        for i in 0..<count {
            next[i].scaleX = state(i).scaleX
            next[i].scaleY = state(i).scaleY
            if let pull = grabbed[i] {
                let sx = min(0.24, abs(pull.width) / 260), sy = min(0.24, abs(pull.height) / 260)
                next[i].scaleX = 1 + sx - sy * 0.5
                next[i].scaleY = 1 + sy - sx * 0.5
                continue
            }
            let v = next[i].velocity
            let speed = (v.dx * v.dx + v.dy * v.dy).squareRoot()
            let s = min(0.12, speed / 2600)
            let (x, y) = abs(v.dx) >= abs(v.dy) ? (1 + s, 1 - s * 0.7) : (1 - s * 0.7, 1 + s)
            next[i].scaleX += (x - next[i].scaleX) * follow
            next[i].scaleY += (y - next[i].scaleY) * follow
        }

        for i in 0..<count { states[i] = next[i] }
    }

    /// Where the springs let go have a bubble at `date`, and how fast they move it: each a sine dying away, lifting it
    /// and leaning it the way its page went; several at once add up, softly held under `hopCap`.
    private func hop(of id: Int, at date: Date) -> (offset: CGPoint, velocity: CGVector) {
        let w = 2 * Double.pi / Self.springPeriod
        var lift = 0.0, rise = 0.0, side = 0.0, drift = 0.0
        for hop in hops where hop.id == id {
            let t = date.timeIntervalSince(hop.at)
            guard t > 0, t < Self.settle else { continue }
            let fade = exp(-t / Self.springFade)
            let y = Self.springReach * fade * sin(w * t)
            let v = Self.springReach * fade * (w * cos(w * t) - sin(w * t) / Self.springFade)
            lift += y
            rise += v
            side += Self.lean * Double(hop.lean) * y
            drift += Self.lean * Double(hop.lean) * v
        }
        guard lift != 0 else { return (.zero, .zero) }
        let cap = Double(Self.hopCap)
        let held = cap * tanh(lift / cap)
        let give = 1 - pow(tanh(lift / cap), 2)
        let share = held / lift
        return (CGPoint(x: side * share, y: -held), CGVector(dx: drift * give, dy: -rise * give))
    }

    private func rubber(_ d: CGFloat) -> CGFloat {
        (d >= 0 ? 1 : -1) * Self.reach * (1 - exp(-abs(d) / Self.reach))
    }
}
