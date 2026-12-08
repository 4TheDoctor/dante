#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import DanteRemoteKit

/// How long the dust takes to draw, frame by frame through a whole burst, on this Mac: a yardstick to compare two
/// versions, not the phone's own time. Only when `DANTE_SPARK_COST` is set
/// (`DANTE_SPARK_COST=1 swift test --filter SparkCost`).
@Suite("The dust's cost to draw")
@MainActor
struct SparkCostTests {
    @Test("draws every frame of a burst and prints the time per frame", .enabled(if: ProcessInfo.processInfo.environment["DANTE_SPARK_COST"] != nil))
    func perFrame() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let burst = SparkBurst(start: start, seed: 7)
        let frames = Int(SparkBurst.total * 60)
        // A first draw outside the clock, so setting up the renderer is not counted.
        _ = ImageRenderer(content: SparkCloud(burst: burst, colour: .orange, size: 92, date: start)).cgImage
        let clock = ContinuousClock()
        var grains = 0
        let took = clock.measure {
            for frame in 0..<frames {
                let date = start.addingTimeInterval(Double(frame) / 60)
                grains += burst.sparks(at: date, size: 92).count
                let renderer = ImageRenderer(content: SparkCloud(burst: burst, colour: .orange, size: 92, date: date))
                renderer.scale = 3
                _ = renderer.cgImage
            }
        }
        let ms = Double(took.components.attoseconds) / 1e15 + Double(took.components.seconds) * 1000
        print("SPARK COST: \(frames) frames, \(String(format: "%.2f", ms / Double(frames))) ms a frame, \(grains / frames) grains a frame on average")
    }
}
#endif
