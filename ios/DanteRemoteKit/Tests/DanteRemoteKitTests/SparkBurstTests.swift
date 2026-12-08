import CoreGraphics
import Foundation
import Testing
@testable import DanteRemoteKit

@Suite("The dust a pressed bubble breathes out, and the colour that fills its symbol")
struct SparkBurstTests {
    let start = Date(timeIntervalSinceReferenceDate: 5000)
    let size: CGFloat = 92

    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test("the grains leave from the bubble's edge and drift outward, and are gone once their flight is over")
    func paths() {
        let burst = SparkBurst(start: start, seed: 7)
        let born = burst.seeds.enumerated().compactMap { index, seed in
            burst.sparks(at: at(seed.delay + 0.001), size: size).first { $0.id == index }
        }
        #expect(!born.isEmpty)
        #expect(born.allSatisfy { spark in
            let r = (spark.x * spark.x + spark.y * spark.y).squareRoot()
            return r > size * 0.4 && r < size * 0.6
        })
        #expect(burst.sparks(at: at(SparkBurst.spread + SparkBurst.travel + 0.01), size: size).isEmpty)
    }

    @Test("no whirl: each grain only goes further out, with a slight curl at most")
    func outward() {
        let burst = SparkBurst(start: start, seed: 7)
        #expect(burst.seeds.allSatisfy { abs($0.curl) <= 0.35 })
        for (index, seed) in burst.seeds.enumerated() {
            let early = burst.sparks(at: at(seed.delay + SparkBurst.travel * 0.1), size: size).first { $0.id == index }
            let late = burst.sparks(at: at(seed.delay + SparkBurst.travel * 0.9), size: size).first { $0.id == index }
            guard let early, let late else { continue }
            #expect((late.x * late.x + late.y * late.y) > (early.x * early.x + early.y * early.y))
        }
    }

    @Test("the symbol fills with colour from the bottom at once, stays a moment, then fades: all over in under 0.9 s")
    func fill() {
        let burst = SparkBurst(start: start, seed: 7)

        #expect(burst.level(at: at(0)) == 0)
        let halfway = burst.level(at: at(SparkBurst.fill / 2))
        #expect(halfway > 0.05 && halfway < 0.95)
        #expect(burst.level(at: at(SparkBurst.fill)) == 1)
        #expect(burst.colour(at: at(SparkBurst.fill + SparkBurst.hold * 0.5)) == 1)
        #expect(burst.colour(at: at(SparkBurst.total + 0.01)) == 0)
        #expect(!burst.isOver(at: at(SparkBurst.total - 0.01)))
        #expect(burst.isOver(at: at(SparkBurst.total + 0.01)))
        #expect(SparkBurst.total < 0.9)
    }

    @Test("a fine dust: grains no wider than about 2 points")
    func fine() {
        let burst = SparkBurst(start: start, seed: 7)
        #expect(SparkBurst.count >= 100)
        #expect(burst.seeds.allSatisfy { $0.radius <= 1.05 })
    }

    @Test("between two frames on a 60 Hz screen no grain jumps much more than its own width, so it moves instead of blinking")
    func noStrobe() {
        let burst = SparkBurst(start: start, seed: 7)
        let frame = 1.0 / 60
        var worst: CGFloat = 0
        for step in 0..<Int(SparkBurst.total / frame) {
            let now = Dictionary(uniqueKeysWithValues: burst.sparks(at: at(Double(step) * frame), size: size).map { ($0.id, $0) })
            for next in burst.sparks(at: at(Double(step + 1) * frame), size: size) {
                guard let was = now[next.id] else { continue }
                worst = max(worst, ((next.x - was.x) * (next.x - was.x) + (next.y - was.y) * (next.y - was.y)).squareRoot())
            }
        }
        #expect(worst <= 4.5)
    }

    @Test("each grain carries where it was a frame before, so it can be drawn as a streak over the jump")
    func streaks() {
        let burst = SparkBurst(start: start, seed: 7)
        let moment = at(SparkBurst.spread + SparkBurst.travel / 2)
        let before = Dictionary(uniqueKeysWithValues: burst.sparks(at: moment.addingTimeInterval(-1.0 / 60), size: size).map { ($0.id, $0) })
        let sparks = burst.sparks(at: moment, size: size)
        #expect(!sparks.isEmpty)
        for spark in sparks {
            guard let was = before[spark.id] else { continue }
            #expect(abs(spark.tailX - was.x) < 0.01 && abs(spark.tailY - was.y) < 0.01)
        }
    }

    @Test("a grain fades out as it ends its flight, instead of vanishing")
    func fadesOut() {
        let burst = SparkBurst(start: start, seed: 7)
        let arriving = burst.seeds.enumerated().compactMap { index, seed in
            burst.sparks(at: at(seed.delay + SparkBurst.travel * 0.99), size: size).first { $0.id == index }
        }
        #expect(!arriving.isEmpty)
        #expect(arriving.allSatisfy { $0.opacity < 0.05 })
    }

    @Test("the same seed draws the same sparks, another seed others")
    func seeded() {
        let a = SparkBurst(start: start, seed: 1).sparks(at: at(0.3), size: size)
        let b = SparkBurst(start: start, seed: 1).sparks(at: at(0.3), size: size)
        let c = SparkBurst(start: start, seed: 2).sparks(at: at(0.3), size: size)
        #expect(a == b)
        #expect(a != c)
    }
}
