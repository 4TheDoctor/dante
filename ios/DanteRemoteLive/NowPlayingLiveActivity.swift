import ActivityKit
import AppIntents
import DanteRemoteKit
import SwiftUI
import WidgetKit

@main
struct DanteLiveBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingLiveActivity()
    }
}

private enum Ink {
    static let pit = Color(red: 0x0F / 255, green: 0x08 / 255, blue: 0x06 / 255)
    static let coal = Color(red: 0x3D / 255, green: 0x22 / 255, blue: 0x19 / 255)
    static let parchment = Color(red: 0xF3 / 255, green: 0xE7 / 255, blue: 0xD3 / 255)
    static let ash = Color(red: 0xA8 / 255, green: 0x90 / 255, blue: 0x7A / 255)
    static let flame = Color(red: 0xD9 / 255, green: 0x45 / 255, blue: 0x2B / 255)
    /// The flame deep enough for parchment on it to read (5.18:1), as the app's main button.
    static let button = Color(red: 0xB0 / 255, green: 0x32 / 255, blue: 0x1C / 255)
    static let gold = Color(red: 0xD4 / 255, green: 0xA2 / 255, blue: 0x4C / 255)
}

/// Where a tap on the card leads: the app's remote.
private let remoteURL = URL(string: "danteremote://remote")

/// What plays on the TV, on the locked phone: the bar runs on its own, and the buttons press on the TV. A tap
/// anywhere else opens the remote in the app.
struct NowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            LockCard(card: context.state, stale: context.isStale)
                .activityBackgroundTint(Ink.pit)
                .activitySystemActionForegroundColor(Ink.parchment)
                .widgetURL(remoteURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Sprite(size: 40) }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title).font(.headline).foregroundStyle(Ink.parchment).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        Bar(card: context.state)
                        Buttons(paused: context.state.paused, stale: context.isStale)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.paused ? "pause.fill" : "play.fill").foregroundStyle(Ink.flame)
            } compactTrailing: {
                if context.state.paused {
                    Text(Copy.clock(context.state.time)).monospacedDigit().foregroundStyle(Ink.parchment)
                } else {
                    Text(timerInterval: context.state.startedAt...context.state.endsAt, countsDown: true)
                        .monospacedDigit()
                        .frame(maxWidth: 52)
                        .foregroundStyle(Ink.parchment)
                }
            } minimal: {
                Image(systemName: "tv").foregroundStyle(Ink.flame)
            }
            .widgetURL(remoteURL)
        }
    }
}

struct LockCard: View {
    let card: PlayingCard
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Sprite(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(card.title).font(.headline).foregroundStyle(Ink.parchment).lineLimit(1)
                        if card.paused {
                            Text("EN PAUSA")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .foregroundStyle(Ink.parchment)
                                .background(Ink.coal, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    Text(card.subtitle.isEmpty ? "en \(card.tv)" : card.subtitle)
                        .font(.caption)
                        .foregroundStyle(Ink.ash)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Bar(card: card)
            Buttons(paused: card.paused, stale: stale)
        }
        .padding(14)
    }
}

/// How far it is: running on its own while it plays, still while paused.
struct Bar: View {
    let card: PlayingCard

    var body: some View {
        VStack(spacing: 3) {
            if card.paused {
                ProgressView(value: Double(card.time), total: Double(max(card.total, 1)))
                    .tint(Ink.flame)
                HStack {
                    Text(Copy.clock(card.time))
                    Spacer()
                    Text(Copy.clock(card.total))
                }
            } else {
                ProgressView(timerInterval: card.startedAt...card.endsAt, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(Ink.flame)
                HStack {
                    Text(timerInterval: card.startedAt...card.endsAt, countsDown: false)
                    Spacer()
                    Text(Copy.clock(card.total))
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(Ink.ash)
    }
}

struct Buttons: View {
    let paused: Bool
    /// The episode should be over by now: "Saltar" gives way to ↻, filled in, to look at the TV again.
    var stale = false

    var body: some View {
        HStack(spacing: 10) {
            press(JumpIntent(seconds: -10), "gobackward.10", "Atrás 10 segundos")
            press(PlayPauseIntent(), paused ? "play.fill" : "pause.fill", paused ? "Seguir" : "Pausa", big: true)
            press(JumpIntent(seconds: 30), "goforward.30", "Adelante 30 segundos")
            if stale {
                press(LookAgainIntent(), "arrow.clockwise", "Puede haber cambiado: mirar otra vez", fill: Ink.parchment)
            } else {
                // The card cannot see when the TV shows its skip button, so this one is always here: it presses the
                // one on screen (intro, recap, credits), and does nothing when there is none. Either way the card
                // looks at the TV again.
                Button(intent: SkipIntent()) {
                    Text("Saltar")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(Ink.parchment)
                        .background(Ink.coal, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Saltar intro, resumen o créditos en la tele")
            }
        }
    }

    private func press(_ intent: some AppIntent, _ symbol: String, _ label: String, big: Bool = false, fill: Color? = nil) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(big ? .title3.weight(.bold) : .body.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(fill == nil ? Ink.parchment : Ink.pit)
                .background(fill ?? (big ? Ink.button : Ink.coal), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The pixel Dante with the film started, from the TV.
struct Sprite: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let image = UIImage(named: "dante-play") {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
            } else {
                Image(systemName: "tv").foregroundStyle(Ink.flame)
            }
        }
        .frame(width: size * 154 / 128, height: size)
        .accessibilityHidden(true)
    }
}
