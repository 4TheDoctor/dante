import SwiftUI

/// The dust of a pressed bubble in flight, at `date`: each grain a short streak. The grains add up like light
/// (plus-lighter), so where they cross they burn brighter.
public struct SparkCloud: View {
    let burst: SparkBurst
    let colour: Color
    /// The bubble's size: the dust drifts out to about this far from its middle.
    let size: CGFloat
    let date: Date

    public init(burst: SparkBurst, colour: Color, size: CGFloat, date: Date) {
        self.burst = burst
        self.colour = colour
        self.size = size
        self.date = date
    }

    public var body: some View {
        Canvas { context, canvas in
            context.blendMode = .plusLighter
            let middle = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            // Around the bubble's colour, five tones worked out once a frame: some grains hotter (towards white),
            // some deeper.
            let tones = (0..<5).map { step -> Color in
                let shade = 0.75 + 0.15 * Double(step)
                return shade >= 1 ? colour.mix(with: .white, by: (shade - 1) * 2) : colour.mix(with: .black, by: 1 - shade)
            }
            for spark in burst.sparks(at: date, size: size) {
                let tone = tones[min(4, max(0, Int(((spark.shade - 0.75) / 0.15).rounded())))]
                // Each grain is a short streak from where it was a frame ago: the jump between frames reads as movement.
                var streak = Path()
                streak.move(to: CGPoint(x: middle.x + spark.tailX, y: middle.y + spark.tailY))
                streak.addLine(to: CGPoint(x: middle.x + spark.x, y: middle.y + spark.y))
                context.stroke(streak, with: .color(tone.opacity(spark.opacity)),
                               style: StrokeStyle(lineWidth: spark.radius * 2, lineCap: .round))
            }
        }
        // The grains drift out to just over one size from the middle.
        .frame(width: size * 2.2, height: size * 2.2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
