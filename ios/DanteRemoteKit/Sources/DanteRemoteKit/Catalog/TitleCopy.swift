import Foundation

/// How a title's facts read on screen.
extension Copy {
    private static let spain = Locale(identifier: "es_ES")

    /// What else a version's line says: where its language comes from, and why its sound may be poor.
    public static func versionNotes(_ summary: SourceSummary) -> String? {
        var notes: [String] = []
        if summary.heard { notes.append("idioma leído del archivo") }
        if summary.cinemaAudio { notes.append("sonido grabado en el cine") } else if summary.kind == "Screener" { notes.append("screener: el sonido puede ser del cine") }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    public static func readiness(_ readiness: Readiness) -> String {
        switch readiness {
        case .ready: "Lista en AllDebrid: empieza al instante"
        case .notReady: "Aún no está en AllDebrid: al mandarla empieza a descargarse"
        case .unchecked: "Sin comprobar en AllDebrid"
        }
    }

    /// "Comprobado en tus motores hace 2 horas.", from the time the Mac wrote; nil before the first check.
    public static func checked(_ iso: String?, now: Date = .now) -> String? {
        guard let iso else { return nil }
        let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(iso)) ?? (try? Date.ISO8601FormatStyle().parse(iso))
        guard let date else { return nil }
        guard now.timeIntervalSince(date) >= 60 else { return "Comprobado en tus motores hace un momento." }
        let ago = RelativeDateTimeFormatter()
        ago.locale = spain
        ago.unitsStyle = .full
        return "Comprobado en tus motores \(ago.localizedString(for: date, relativeTo: now))."
    }

    /// Where the shelves come from and how fresh they are, under the title on top.
    public static func lineage(source: FeedSource?, checkedAt: String?, now: Date = .now) -> String {
        let from = source == .trakt
            ? "Sale de tu Trakt, y todo tiene versiones en tus motores."
            : "Sin Trakt: son los estrenos que tienen versiones en tus motores, no tus gustos. Para ver tus estantes, conecta Trakt en el Mac con «dante trakt»."
        return [from, checked(checkedAt, now: now)].compactMap { $0 }.joined(separator: " ")
    }

    /// An episode out in the last week.
    public static func isNew(_ episode: NewEpisode, now: Date = .now) -> Bool {
        guard let released = episode.released, let day = try? Date("\(released)T00:00:00Z", strategy: .iso8601) else { return false }
        return now.timeIntervalSince(day) < 7 * 86_400
    }

    /// 138 → "2 h 18 min".
    public static func runtime(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest) min"
        case (_, 0): return "\(hours) h"
        default: return "\(hours) h \(rest) min"
        }
    }

    /// "Película · 1999 · 2 h 18 min · Acción, Ciencia ficción": two genres at most, so it fits one line.
    public static func facts(of card: TitleDetails) -> String {
        var parts = [card.type == .movie ? "Película" : "Serie"]
        if let year = card.year { parts.append(String(year)) }
        if card.type == .movie, let minutes = card.runtime { parts.append(runtime(minutes)) }
        if card.type == .series, let seasons = card.seasons { parts.append(seasons == 1 ? "1 temporada" : "\(seasons) temporadas") }
        if !card.genres.isEmpty { parts.append(card.genres.prefix(2).joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    /// 8.3 → "8,3".
    public static func rating(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(spain))
    }

    public static func ratingSource(_ source: CatalogSource) -> String {
        source == .tmdb ? "de 10 en TMDB" : "de 10 en IMDb"
    }

    /// "59 min · 20 ene 2008".
    public static func facts(of episode: Episode) -> String {
        var parts: [String] = []
        if let minutes = episode.runtime { parts.append(runtime(minutes)) }
        if let day = episode.released.flatMap(releaseDay) { parts.append(day) }
        return parts.joined(separator: " · ")
    }

    private static func releaseDay(_ text: String) -> String? {
        let utc = TimeZone(identifier: "UTC")!
        var parse = Date.ISO8601FormatStyle().year().month().day()
        parse.timeZone = utc
        guard let date = try? parse.parse(text) else { return nil }
        var style = Date.FormatStyle(locale: spain, timeZone: utc).day().month(.abbreviated).year()
        style.locale = spain
        return date.formatted(style).replacingOccurrences(of: ".", with: "")
    }
}
