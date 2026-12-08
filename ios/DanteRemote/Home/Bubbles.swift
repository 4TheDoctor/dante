import DanteRemoteKit
import SwiftUI

/// Answers as bubbles of Liquid Glass that are alive: they float, bump into each other, stretch under the finger
/// like rubber and bounce back where they were, pushing the others as they go. A tap is still a tap.
struct BubbleRow: View {
    struct Bubble: Identifiable {
        let id: Int
        let symbol: String
        /// What its symbol fills with when pressed.
        let colour: Color
        let label: String
        let action: () -> Void
    }

    let bubbles: [Bubble]
    /// The middle one's size: the home works it out from the width in golden steps (`HomeScreen.bubbleSize`).
    var size: CGFloat = 88
    /// The room between them at rest.
    var gap: CGFloat = 29
    /// The title the bubbles answer for: when it changes (a page let go, turned by itself, or one left), the page's
    /// spring goes through them.
    var turn: String = ""
    /// Which way the wave runs: from the right when the next title came in, from the left when going back.
    var leftward = false

    /// The ones at the sides, a step smaller so the middle one leads: the middle one over ∛φ (0.85), 75 beside 88.
    static let sideScale: CGFloat = 1 / pow(goldenRatio, 1.0 / 3)

    /// Each bubble's size, in order: the middle one full, the others `sideScale` of it. An even row has no middle.
    private var sizes: [CGFloat] {
        let middle = bubbles.count > 1 && !bubbles.count.isMultiple(of: 2) ? bubbles.count / 2 : nil
        return bubbles.indices.map { middle == nil || $0 == middle ? size : (size * Self.sideScale).rounded() }
    }

    @State private var physics = BubblePhysics()
    @State private var taps = 0
    /// The sparks of each bubble pressed, while they last.
    @State private var bursts: [Int: SparkBurst] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { context in
            // The springs move on to this frame before it is drawn: one pass a frame, and nothing a frame late.
            let _ = physics.step(to: context.date, sizes: sizes, gap: gap, float: !reduceMotion)
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: gap) {
                    ForEach(bubbles) { bubble in
                        let state = physics.state(bubble.id)
                        let burst = bursts[bubble.id]
                        // A bubble's id is its place in the row, as the physics counts them.
                        let side = sizes[bubble.id]
                        symbol(bubble, side: side, burst: burst, at: context.date)
                            .symbolEffect(.bounce, value: physics.pokes(bubble.id))
                            .frame(width: side, height: side)
                            // The whole circle takes the finger, not just the symbol's strokes: a frame alone has no
                            // body to touch, and the glass behind does not take touches.
                            .contentShape(Circle())
                            .glassEffect(.regular.interactive(), in: .circle)
                            .overlay {
                                // The Quick Start dust; with Reduce Motion the symbol only takes the colour.
                                if let burst, !reduceMotion {
                                    SparkCloud(burst: burst, colour: bubble.colour, size: side, date: context.date)
                                }
                            }
                            .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
                            .scaleEffect(x: state.scaleX, y: state.scaleY)
                            .offset(x: state.offset.x, y: state.offset.y)
                            .onTapGesture {
                                #if DEBUG
                                FrameMeter.shared.mark("tap \(bubble.symbol)")
                                #endif
                                bursts[bubble.id] = SparkBurst(start: Date(), seed: UInt64.random(in: 0...UInt64.max))
                                physics.poke(bubble.id)
                                taps += 1
                                bubble.action()
                            }
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 6)
                                    .onChanged { physics.grab(bubble.id, $0.translation) }
                                    .onEnded { physics.release(bubble.id, $0.velocity) }
                            )
                            .accessibilityElement()
                            .accessibilityLabel(bubble.label)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { bubble.action() }
                    }
                }
            }
            .onChange(of: context.date) { _, date in
                if bursts.values.contains(where: { $0.isOver(at: date) }) {
                    bursts = bursts.filter { !$0.value.isOver(at: date) }
                }
            }
        }
        .frame(height: size + 24)
        .onChange(of: turn) {
            // A page let go: its spring goes through the bubbles at once, every time.
            #if DEBUG
            FrameMeter.shared.mark("wave")
            #endif
            if !reduceMotion { physics.wave(count: bubbles.count, at: Date(), leftward: leftward) }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
    }

    /// The white symbol, and over it the same symbol in the bubble's colour, showing up to the level the dust has
    /// filled, with a rippling top like a liquid. With Reduce Motion it is all coloured at once, with no ripple.
    private func symbol(_ bubble: Bubble, side: CGFloat, burst: SparkBurst?, at date: Date) -> some View {
        // A glyph in proportion to its bubble, which is sized by the width, not by the text.
        let glyph = Image(systemName: bubble.symbol).font(.system(size: side * 0.38, weight: .heavy))
        return ZStack {
            glyph.foregroundStyle(Theme.parchment)
            if let burst {
                glyph
                    .foregroundStyle(bubble.colour)
                    .mask {
                        LiquidLevel(level: reduceMotion ? 1 : burst.level(at: date),
                                    phase: reduceMotion ? 0 : date.timeIntervalSinceReferenceDate * 7)
                    }
                    .opacity(burst.colour(at: date))
                    .shadow(color: bubble.colour.opacity(0.6 * burst.colour(at: date)), radius: 8)
            }
        }
    }
}

/// The colour inside a symbol up to `level` (0 to 1) from the bottom, its top rippling as `phase` runs.
nonisolated struct LiquidLevel: Shape {
    var level: CGFloat
    var phase: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let top = rect.maxY - rect.height * min(1, max(0, level))
        let ripple: CGFloat = level > 0.02 && level < 0.98 ? 2.2 : 0
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for x in stride(from: rect.minX, through: rect.maxX, by: 2) {
            let wave = CGFloat(sin(Double((x - rect.minX) / max(rect.width, 1)) * 2 * .pi * 1.4 + phase))
            path.addLine(to: CGPoint(x: x, y: top + ripple * wave))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

}
