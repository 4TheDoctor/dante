import Foundation

extension Copy {
    /// Under a list's name: the episode it goes on with, or how many it has.
    public static func listNext(_ list: DanteList) -> String {
        if let next = list.next { return "Sigue con el \(next.n): \(next.title)" }
        return "\(list.count) episodios"
    }

    /// Where "Sigue con…" comes from: which TV's Kodi said so, or why it is not known.
    public static func listLineage(_ list: DanteList, asked: ListAsked?) -> String {
        listLineage(next: list.next, count: list.count, asked: asked)
    }

    public static func listLineage(next: ListNext?, count: Int, asked: ListAsked?) -> String {
        if let next { return "Vas por el \(next.position) de \(count), según Kodi en \(next.tv)." }
        guard let asked else { return "No sé por dónde vas." }
        if !asked.answered.isEmpty { return "Sin empezar, según Kodi en \(asked.answered.joined(separator: " y "))." }
        if let old = asked.outdated, !old.isEmpty {
            return "El addon de Dante en \(old.joined(separator: " y ")) es antiguo: actualízalo para ver lo visto."
        }
        if !asked.silent.isEmpty { return "Kodi no contestó en \(asked.silent.joined(separator: " ni en ")): no sé por dónde vas." }
        return "No sé por dónde vas."
    }

    /// Under an episode of a list: seen, or where it was left; nil when it was not played.
    public static func episodeState(_ episode: ListEpisode) -> String? {
        if let resume = episode.resume { return "Lo dejaste en el \(clock(resume.seconds)) de \(clock(resume.total))" }
        return episode.seen ? "Visto" : nil
    }

    /// Under what plays: the series and episode, and its place in the queue.
    public static func nowSubtitle(_ now: NowPlaying) -> String {
        var parts: [String] = []
        if let show = now.show { parts.append(show) }
        if let season = now.season, let episode = now.episode { parts.append("T\(season) E\(episode)") }
        if let queue = now.queue, queue.count > 1 { parts.append("\(queue.position) de \(queue.count) en la cola") }
        return parts.joined(separator: " · ")
    }

    /// 574 → "9:34", 3725 → "1:02:05".
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let (h, m, r) = (s / 3600, s % 3600 / 60, s % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }
}
