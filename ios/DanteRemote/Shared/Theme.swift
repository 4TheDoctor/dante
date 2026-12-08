import DanteRemoteKit
import SwiftUI
import UIKit

/// Dante's colours, taken from the Kodi skin on the TV, and its two fonts.
///
/// Each colour means one thing:
/// - flame: act, or what is happening now (the button that sends, what the TV plays, the TV that is on);
/// - gold: Castilian audio and the guide's own labels and numbers;
/// - parchment filled in: ready or chosen (AD+, the chip picked, SIGUE); an outline: not yet, or not as good.
enum Theme {
    static let pit = Color(hex: 0x0F0806)
    /// The sheets, a step up from the pit.
    static let sheet = Color(hex: 0x170B08)
    /// Cards on the pit: the best version, the row it goes on with.
    static let ember = Color(hex: 0x2A1713)
    /// The badges with plain facts: 4K, DV, REMUX.
    static let coal = Color(hex: 0x3D2219)
    /// Text, 16.2:1 on the pit.
    static let parchment = Color(hex: 0xF3E7D3)
    /// Text that reads over a backdrop: the plot, the facts.
    static let vellum = Color(hex: 0xCDBBA5)
    /// Secondary text, 6.6:1 on the pit.
    static let ash = Color(hex: 0xA8907A)
    static let flame = Color(hex: 0xD9452B)
    /// The main button: the flame, deep enough for parchment on it to read (5.18:1).
    static let button = Color(hex: 0xB0321C)
    static let gold = Color(hex: 0xD4A24C)
    /// "Ya la vi": 6.95:1 on the pit.
    static let green = Color(hex: 0x7FA36B)
    /// Ink on a parchment or gold badge.
    static let soot = Color(hex: 0x1A0B07)

    /// The wordmark over the gate.
    static func wordmark(_ size: CGFloat) -> Font { .custom("DanteRockRegular", size: size, relativeTo: .title) }

    /// Pixel type for badges and numbers, like the circles in the terminal. It grows with the text size the person
    /// chose, along the curve of the text style nearest to it (VT323 reads about three quarters of its size).
    static func pixel(_ size: CGFloat, relativeTo style: Font.TextStyle? = nil) -> Font {
        .custom("VT323-Regular", size: size, relativeTo: style ?? nearestStyle(to: size * 0.75))
    }

    private static func nearestStyle(to size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12: .caption
        case ..<14: .footnote
        case ..<16: .subheadline
        case ..<19: .body
        case ..<22: .title3
        default: .title2
        }
    }
}

/// The spacing and the corners, on one golden ladder anchored at the body text (17) and the tap target (44):
/// each step is the one before times φ.
enum Space {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 6
    static let s: CGFloat = 10
    static let m: CGFloat = 17
    static let l: CGFloat = 28
    static let xl: CGFloat = 44
    static let xxl: CGFloat = 72
}

/// Corners nest: a shape inside another, `Space.m` in, has the next radius down.
enum Radius {
    static let card: CGFloat = 28
    static let panel: CGFloat = 17
    static let picture: CGFloat = 10
    static let badge: CGFloat = 6
}

/// The golden ratio (φ), for the hero and the answer bubbles.
let goldenRatio: CGFloat = 1.618_034

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// A small tag: 4K, DV, AD+…
struct Badge: View {
    enum Look {
        /// A plain fact: 4K, DV, REMUX.
        case fact
        /// Ready or chosen: AD+, SIGUE.
        case on
        /// Not yet, or a warning: AD↓, SCREENER.
        case outline
        /// In the guide's gold: for numbers and labels, never for a state.
        case gold
    }

    let text: String
    var look: Look = .fact
    var size: CGFloat = 19

    var body: some View {
        Text(text)
            .font(Theme.pixel(size))
            .padding(.horizontal, Space.xs)
            .foregroundStyle(ink)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.badge)
                switch look {
                case .fact: shape.fill(Theme.coal)
                case .on: shape.fill(Theme.parchment)
                case .gold: shape.fill(Theme.gold)
                case .outline: shape.strokeBorder(Theme.ash, lineWidth: 1)
                }
            }
    }

    private var ink: Color {
        switch look {
        case .fact: Theme.parchment
        case .on, .gold: Theme.soot
        case .outline: Theme.vellum
        }
    }
}

/// A debrid service a title can be ready on. Another one (Real-Debrid, TorBox) is a case here and its mark in the
/// asset catalog, once dante serve says which service has the title.
enum DebridService {
    case allDebrid

    var name: String {
        switch self {
        case .allDebrid: "AllDebrid"
        }
    }

    /// The image set in Assets.xcassets: the service's own emblem, cut from its logo.
    fileprivate var mark: String {
        switch self {
        case .allDebrid: "AllDebrid"
        }
    }

}

/// "Ready on this service", said with the service's own emblem instead of a word: "AD+" read like more ads.
/// It goes in the line under a poster, where it covers nothing of the poster; on the dark page the white emblem needs
/// no chip behind it. A point taller than that line's caption text (12), because a shield ending in a point reads
/// smaller than a square of its height.
struct DebridMark: View {
    let service: DebridService
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 13

    var body: some View {
        Image(service.mark)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: height)
            .accessibilityLabel("En \(service.name)")
    }
}

/// The section labels in pixel type: LA MEJOR PARA TI, TENDENCIAS DE LA SEMANA.
struct Eyebrow: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(Theme.pixel(18))
            .tracking(1.5)
            .foregroundStyle(Theme.gold)
    }
}

/// A symbol in a round control. It grows with the text size the person chose, and so does its circle.
struct RoundIcon: View {
    let symbol: String
    private let style: Font.TextStyle
    private let weight: Font.Weight
    @ScaledMetric private var side: CGFloat

    init(_ symbol: String, side: CGFloat = Space.xl, style: Font.TextStyle = .body, weight: Font.Weight = .semibold) {
        self.symbol = symbol
        self.style = style
        self.weight = weight
        _side = ScaledMetric(wrappedValue: side, relativeTo: style)
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(style, weight: weight))
            .frame(width: side, height: side)
            .contentShape(Circle())
    }
}

/// A choice among a few, as in the preview: the one picked filled with parchment, the others an outline.
struct Chip: View {
    let text: String
    let chosen: Bool

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, Space.m)
            .frame(minHeight: Space.xl)
            .foregroundStyle(chosen ? Theme.soot : Theme.parchment)
            .background {
                if chosen {
                    Capsule().fill(Theme.parchment)
                } else {
                    Capsule().strokeBorder(Theme.parchment.opacity(0.2), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
    }
}

/// How far something was watched, along the bottom of its picture.
struct WatchedBar: View {
    /// From 0 to 1.
    let fraction: Double

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.soot.opacity(0.7))
                Capsule().fill(Theme.parchment).frame(width: box.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The pixel Dante from the TV, moving: idle, searching, thinking, or with the film started.
struct DanteSprite: View {
    enum Mood: String {
        case idle, search, ponder, play

        var frameCount: Int {
            switch self {
            case .idle: 14
            case .search: 11
            case .ponder: 7
            case .play: 16
            }
        }
    }

    let mood: Mood
    var height: CGFloat = 48
    /// The TV's sprites run at this pace.
    private static let fps = 10.0
    private static var frames: [Mood: [UIImage]] = [:]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1 / Self.fps)) { context in
            let all = Self.images(for: mood)
            if !all.isEmpty {
                let index = Int(context.date.timeIntervalSinceReferenceDate * Self.fps) % all.count
                Image(uiImage: all[index])
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            }
        }
        // The frames are 154 × 128.
        .frame(width: height * 154 / 128, height: height)
        .accessibilityHidden(true)
    }

    private static func images(for mood: Mood) -> [UIImage] {
        if let cached = frames[mood] { return cached }
        let loaded = (0..<mood.frameCount).compactMap { UIImage(named: String(format: "dante-%@-%02d", mood.rawValue, $0)) }
        frames[mood] = loaded
        return loaded
    }
}

/// A picture from the web that fills its frame, with the ember's colour until it arrives.
struct RemoteImage: View {
    let url: URL?
    var alignment: Alignment = .center

    var body: some View {
        Color.clear.overlay(alignment: alignment) {
            AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Theme.ember
                }
            }
        }
        .clipped()
    }
}

/// What a screen shows when the Mac failed: the reason in full, and a way to try again.
struct FailureView: View {
    let error: DanteError
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No ha funcionado", systemImage: "exclamationmark.triangle")
        } description: {
            Text(Copy.message(for: error))
        } actions: {
            Button("Reintentar", action: retry).buttonStyle(.borderedProminent).tint(Theme.button)
        }
    }
}

extension View {
    /// The main action of a screen, in the content: the deep flame, as a capsule.
    func primaryButton() -> some View {
        buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Theme.button)
            .foregroundStyle(Theme.parchment)
    }

    /// Floating chrome (the top bar, the remote's keys) stops growing at this text size; past it, holding a
    /// control shows it big, as the system bars do.
    func chromeTextLimit() -> some View {
        dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// Grows from a small blurred drop at the bottom into its place: how notes pop in.
private struct PopIn: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? 0.35 : 1, anchor: .bottom)
            .blur(radius: active ? 14 : 0)
            .opacity(active ? 0 : 1)
            .offset(y: active ? 36 : 0)
    }
}

extension AnyTransition {
    static var popIn: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: PopIn(active: true), identity: PopIn(active: false)),
            removal: .opacity.combined(with: .scale(scale: 0.92, anchor: .bottom))
        )
    }
}

extension Animation {
    /// The spring notes pop in with.
    static var pop: Animation { .spring(response: 0.45, dampingFraction: 0.66) }
}
