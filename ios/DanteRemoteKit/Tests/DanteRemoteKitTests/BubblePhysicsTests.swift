import CoreGraphics
import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("The answer bubbles' physics")
@MainActor
struct BubblePhysicsTests {
    let start = Date(timeIntervalSinceReferenceDate: 1000)

    /// Runs the physics for `seconds` at 60 frames a second.
    func run(_ physics: BubblePhysics, from: Date, seconds: Double, float: Bool = false) -> Date {
        var t = from
        for _ in 0..<Int(seconds * 60) {
            t = t.addingTimeInterval(1.0 / 60.0)
            physics.step(to: t, count: 3, size: 64, gap: 10, float: float)
        }
        return t
    }

    @Test("stretched and let go, a bubble bounces back to its place")
    func comesBack() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: false)
        physics.grab(1, CGSize(width: 0, height: -120))
        var t = run(physics, from: start, seconds: 0.2)
        #expect(physics.state(1).offset.y < -30)
        #expect(physics.state(1).scaleY > 1)

        physics.release(1, CGSize(width: 0, height: 300))
        t = run(physics, from: t, seconds: 0.15)
        #expect(physics.state(1).offset.y > -30)
        _ = run(physics, from: t, seconds: 4)
        #expect(abs(physics.state(1).offset.y) < 1)
        #expect(abs(physics.state(1).scaleY - 1) < 0.01)
    }

    @Test("however far the finger goes, the rubber band holds it close")
    func rubberBand() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: false)
        physics.grab(0, CGSize(width: -1000, height: 0))
        _ = run(physics, from: start, seconds: 0.1)
        #expect(physics.state(0).offset.x > -BubblePhysics.reach - 0.5)
        #expect(physics.state(0).offset.x < -BubblePhysics.reach * 0.9)
    }

    @Test("pulled into its neighbour, a bubble pushes it, and the push goes on to the next")
    func pushes() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: false)
        physics.grab(0, CGSize(width: 400, height: 0))
        _ = run(physics, from: start, seconds: 0.3)
        #expect(physics.state(1).offset.x > 20)
        #expect(physics.state(2).offset.x > 0)
    }

    @Test("bubbles of different sizes touch at the sum of their own radii: a small one beside the big middle one")
    func sizes() {
        let sizes: [CGFloat] = [40, 92, 40]
        func pulled(_ pull: CGSize) -> CGPoint {
            let physics = BubblePhysics()
            var t = start
            physics.step(to: t, sizes: sizes, gap: 10, float: false)
            physics.grab(0, pull)
            for _ in 0..<18 {
                t = t.addingTimeInterval(1.0 / 60.0)
                physics.step(to: t, sizes: sizes, gap: 10, float: false)
            }
            return physics.state(1).offset
        }
        // Straight up, the small one passes clear of the big one (their middles end 90 apart; they touch at 66).
        let clear = pulled(CGSize(width: 0, height: -100))
        #expect(abs(clear.x) < 0.5 && abs(clear.y) < 0.5)
        // Up and in, it reaches the big one's edge and pushes it.
        #expect(pulled(CGSize(width: 60, height: -20)).x > 5)
    }

    /// Runs the physics for a number of frames at 60 a second.
    func run(_ physics: BubblePhysics, from: Date, frames: Int) -> Date {
        var t = from
        for _ in 0..<frames {
            t = t.addingTimeInterval(1.0 / 60.0)
            physics.step(to: t, count: 3, size: 64, gap: 10, float: false)
        }
        return t
    }

    @Test("a page let go sends its tension through them like a spring: the near one moves in the very first frame, the far one a moment later, and they settle")
    func wave() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: false)
        physics.wave(count: 3, at: start)
        var t = run(physics, from: start, frames: 1)
        #expect(physics.state(0).offset.y < -1)
        #expect(abs(physics.state(2).offset.y) < 0.5)
        t = run(physics, from: t, frames: 6)
        #expect(physics.state(2).offset.y < -1)
        _ = run(physics, from: t, seconds: 4)
        #expect((0..<3).allSatisfy { abs(physics.state($0).offset.y) < 1 })
    }

    @Test("swiped the other way, the spring starts at the right and leans left")
    func waveLeftward() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: false)
        physics.wave(count: 3, at: start, leftward: true)
        var t = run(physics, from: start, frames: 1)
        #expect(physics.state(2).offset.y < -1)
        #expect(physics.state(2).offset.x < 0)
        #expect(abs(physics.state(0).offset.y) < 0.5)
        t = run(physics, from: t, frames: 6)
        #expect(physics.state(0).offset.y < -1)
        _ = run(physics, from: t, seconds: 4)
        #expect((0..<3).allSatisfy { abs(physics.state($0).offset.x) < 1 && abs(physics.state($0).offset.y) < 1 })
    }

    @Test("like a spring let go, each one overshoots its place once on the way back, and rests within half a second")
    func bounce() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 25, float: false)
        physics.wave(count: 3, at: start)
        var t = start
        var highest = [CGFloat](repeating: 0, count: 3), lowest = [CGFloat](repeating: 0, count: 3)
        for frame in 1...27 {
            t = run(physics, from: t, frames: 1)
            for i in 0..<3 {
                let y = physics.state(i).offset.y
                highest[i] = min(highest[i], y)
                // Past the top: how far below its place it goes.
                if frame > 6 { lowest[i] = max(lowest[i], y) }
            }
        }
        #expect(highest.allSatisfy { $0 < -7 })
        #expect(lowest.allSatisfy { $0 > 1 })
        #expect((0..<3).allSatisfy { abs(physics.state($0).offset.x) < 0.5 && abs(physics.state($0).offset.y) < 0.5 })

        physics.grab(1, CGSize(width: 0, height: -400))
        t = run(physics, from: t, seconds: 0.2)
        physics.release(1, .zero)
        _ = run(physics, from: t, seconds: 0.5)
        #expect(abs(physics.state(1).offset.y) < 0.5)
    }

    @Test("every page let go gets its own spring, however quick: seven swipes 0.15 s apart lift the near one seven times, never too far")
    func quickSwipes() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: false)
        var t = start, lifts = 0, farthest: CGFloat = 0
        for _ in 0..<7 {
            let before = physics.state(0).offset.y
            physics.wave(count: 3, at: t)
            var top = before
            for _ in 0..<9 {
                t = run(physics, from: t, frames: 1)
                top = min(top, physics.state(0).offset.y)
                farthest = max(farthest, abs(physics.state(0).offset.y))
            }
            if top < before - 3 { lifts += 1 }
        }
        #expect(lifts == 7)
        #expect(farthest <= 16)
    }

    /// The spring once through three bubbles, frame by frame on a 60 Hz screen: the most any of them moved and changed
    /// its stretch from one frame to the next.
    func waveFrames() -> (move: CGFloat, stretchChange: CGFloat) {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 92, gap: 35, float: false)
        physics.wave(count: 3, at: start)
        var was = (0..<3).map { physics.state($0) }
        var move: CGFloat = 0, stretchChange: CGFloat = 0
        for frame in 1...60 {
            physics.step(to: start.addingTimeInterval(Double(frame) / 60), count: 3, size: 92, gap: 35, float: false)
            for i in 0..<3 {
                let now = physics.state(i)
                move = max(move, hypot(now.offset.x - was[i].offset.x, now.offset.y - was[i].offset.y))
                stretchChange = max(stretchChange, abs(now.scaleX - was[i].scaleX), abs(now.scaleY - was[i].scaleY))
                was[i] = now
            }
        }
        return (move, stretchChange)
    }

    @Test("quick, but never a jump: no frame moves a bubble more than 8 points")
    func noJump() {
        #expect(waveFrames().move <= 8)
    }

    @Test("a spring let go stretches at once, over about four frames: no frame changes it by more than 4 % (it used to snap by 12 %)")
    func softStretch() {
        #expect(waveFrames().stretchChange <= 0.04)
    }

    @Test("left alone, they float a little, never far from their place")
    func floats() {
        let physics = BubblePhysics()
        physics.step(to: start, count: 3, size: 64, gap: 10, float: true)
        _ = run(physics, from: start, seconds: 8, float: true)
        let moved = (0..<3).map { physics.state($0).offset }
        #expect(moved.contains { abs($0.x) > 0.3 || abs($0.y) > 0.3 })
        #expect(moved.allSatisfy { abs($0.x) <= BubblePhysics.drift + 0.5 && abs($0.y) <= BubblePhysics.drift + 0.5 })
    }
}
