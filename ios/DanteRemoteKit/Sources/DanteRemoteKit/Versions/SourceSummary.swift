import Foundation

public enum Readiness: Hashable, Sendable {
    /// On AllDebrid already: it starts at once.
    case ready
    /// Not on AllDebrid yet: sending it starts the download, and the TV waits for nothing.
    case notReady
    /// Dante only checks the best ones; this one was not looked at.
    case unchecked

    /// As Stremio marks it.
    public var badge: String {
        switch self {
        case .ready: "AD+"
        case .notReady: "AD↓"
        case .unchecked: "AD?"
        }
    }
}

/// A version as the list shows it.
public struct SourceSummary: Hashable, Sendable {
    /// Resolution first ("4K"), then each HDR format the release states.
    public let picture: [String]
    /// Full disc, remux, WEB-DL…, when the name says.
    public let kind: String?
    public let audio: String
    public let size: String?
    public let readiness: Readiness
    /// The languages come from the file's audio tracks, not its name.
    public let heard: Bool
    /// The name says its sound was recorded in a cinema.
    public let cinemaAudio: Bool

    public init(_ source: Source) {
        let resolution = source.resolution.map { $0 == "2160p" ? "4K" : $0 }
        picture = (resolution.map { [$0] } ?? []) + source.hdr
        kind = source.source.map { Self.kinds[$0] ?? $0 }
        audio = Self.audio(of: source.languages)
        size = source.size.map(Self.gigabytes)
        heard = source.heard ?? false
        cinemaAudio = source.flags?.contains("cinema-audio") ?? false
        readiness = switch source.cached {
        case true?: .ready
        case false?: .notReady
        case nil: .unchecked
        }
    }

    private static let kinds = ["BDMV": "Disco completo", "REMUX": "Remux"]

    private static let names = [
        "eng": "inglés", "fre": "francés", "ger": "alemán", "ita": "italiano", "por": "portugués", "rus": "ruso", "ukr": "ucraniano",
        "pol": "polaco", "cze": "checo", "hun": "húngaro", "rum": "rumano", "gre": "griego", "tur": "turco", "ara": "árabe", "heb": "hebreo",
        "hin": "hindi", "jpn": "japonés", "kor": "coreano", "chi": "chino", "tha": "tailandés", "vie": "vietnamita", "ind": "indonesio",
        "dut": "neerlandés", "dan": "danés", "fin": "finés", "nor": "noruego", "swe": "sueco", "cat": "catalán", "baq": "euskera", "glg": "gallego",
    ]

    private static func audio(of languages: [String]) -> String {
        if languages.contains("spa") { return "Castellano" }
        if languages.contains("lat") { return "Latino" }
        if languages.isEmpty { return "Idioma sin indicar" }
        let named = languages.compactMap { names[$0] }
        guard !named.isEmpty else { return "Versión original" }
        let shown = named.prefix(2).joined(separator: ", ")
        return (shown.prefix(1).uppercased() + shown.dropFirst()) + (named.count > 2 ? "…" : "")
    }

    /// Releases state sizes in binary gigabytes; one decimal, dropped when it is zero.
    private static func gigabytes(_ bytes: Double) -> String {
        let value = bytes / 1_073_741_824
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "es_ES"))
        return "\(value.formatted(format)) GB"
    }
}
