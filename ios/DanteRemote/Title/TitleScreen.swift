import DanteRemoteKit
import SwiftUI

/// A film's or series' page: backdrop and logo, then the best version (a film) or the episodes (a series).
struct TitleScreen: View {
    let api: DanteAPI
    let remote: RemoteModel
    @State private var page: TitleModel
    /// The film or episode whose versions are open in the sheet.
    @State private var versionsOf: MediaRef?

    init(title: Title, api: DanteAPI, remote: RemoteModel) {
        self.api = api
        self.remote = remote
        _page = State(initialValue: TitleModel(title: title, api: api))
    }

    private var title: Title { page.title }
    private var card: TitleDetails? { page.details.value }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                header
                switch title.type {
                case .movie: film
                case .series: series
                }
            }
            .padding(.bottom, Space.xl)
        }
        .ignoresSafeArea(edges: .top)
        .background(Theme.pit)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { TargetMenu(remote: remote, floating: false) }
        }
        .sheet(item: $versionsOf) { media in
            VersionsSheet(api: api, remote: remote, media: media, found: media.episode == nil ? page.versions.value : nil)
        }
        .overlay(alignment: .bottom) {
            if versionsOf == nil { CastBanner(remote: remote) }
        }
        .task {
            if case .idle = page.details.state { await page.load() }
        }
    }

    // MARK: - Header

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: card?.backdrop ?? title.backdrop, alignment: .center)
                .frame(height: title.type == .movie ? 400 : 360)
                .frame(maxWidth: .infinity)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Theme.pit.opacity(0.5), location: 0),
                        .init(color: Theme.pit.opacity(0), location: 0.25),
                        .init(color: Theme.pit.opacity(0.3), location: 0.5),
                        .init(color: Theme.pit.opacity(0.92), location: 0.85),
                        .init(color: Theme.pit, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: Space.s) {
                TitleLogo(name: card?.name ?? title.name, logo: card?.logo, maxWidth: title.type == .movie ? 230 : 160)
                Text(card.map(Copy.facts(of:)) ?? [title.type == .movie ? "Película" : "Serie", title.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Theme.vellum)
                if let card, let rating = card.rating {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.gold)
                        Text(Copy.rating(rating)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.parchment)
                        Text(Copy.ratingSource(card.source)).font(.footnote).foregroundStyle(Theme.vellum)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, Space.m)
        }
    }

    @ViewBuilder
    private var plot: some View {
        if let text = card?.plot ?? title.plot {
            Text(text)
                .font(.subheadline)
                .lineSpacing(2)
                .foregroundStyle(Theme.vellum)
                .padding(.horizontal, Space.m)
        }
    }

    // MARK: - Film

    @ViewBuilder
    private var film: some View {
        if let progress = title.progress {
            Text("Lo dejaste en el \(progress) %, según Trakt: la tele empieza ahí.")
                .font(.footnote)
                .foregroundStyle(Theme.ash)
                .padding(.horizontal, Space.m)
        }
        BestVersionCard(
            state: page.versions.state,
            remote: remote,
            media: .movie(title, resume: title.progress),
            retry: { Task { await page.reloadVersions() } }
        )
        .padding(.horizontal, Space.m)
        if let list = page.versions.value, list.sources.count > 1 {
            // A plain row, as in the preview: the card above is the one thing that stands out.
            Button {
                versionsOf = .movie(title, resume: title.progress)
            } label: {
                HStack(spacing: Space.xs) {
                    Text("Otras \(list.sources.count - 1) versiones").font(.body.weight(.semibold))
                    Spacer()
                    Text("\(VersionFilter.ready.apply(to: list.sources).count) con AD+").font(.footnote)
                        .foregroundStyle(Theme.ash)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ash)
                }
                .foregroundStyle(Theme.parchment)
                .padding(.horizontal, Space.m)
                .frame(minHeight: Space.xl)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.m)
        }
        plot
    }

    // MARK: - Series

    @ViewBuilder
    private var series: some View {
        plot
        switch page.seasons.state {
        case .idle, .loading:
            DanteWaiting(text: "Buscando los episodios…").padding(.top, Space.l)
        case .loaded(let seasons) where seasons.isEmpty:
            ContentUnavailableView("Sin episodios", systemImage: "list.bullet", description: Text("Cinemeta no tiene episodios de esta serie."))
        case .loaded(let seasons):
            seasonChips(seasons)
            let current = seasons.first { $0.season == page.selectedSeason } ?? seasons[0]
            LazyVStack(alignment: .leading, spacing: Space.xs) {
                ForEach(current.episodes) { episode in
                    Button {
                        // The episode left halfway starts where it was left.
                        let halfway = title.episode?.season == current.season && title.episode?.episode == episode.episode
                        versionsOf = .episode(episode.episode, season: current.season, of: title, resume: halfway ? title.progress : nil)
                    } label: {
                        EpisodeRow(episode: episode)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Space.m)
        case .failed(let error):
            FailureView(error: error) { Task { await page.load() } }
        }
    }

    private func seasonChips(_ seasons: [Season]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                ForEach(seasons) { season in
                    let chosen = season.season == page.selectedSeason
                    Button {
                        withAnimation(.snappy) { page.selectedSeason = season.season }
                    } label: {
                        Chip(text: chosen ? "Temporada \(season.season)" : "\(season.season)", chosen: chosen)
                            .frame(minWidth: Space.xl)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Temporada \(season.season)")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(.horizontal, Space.m)
        }
        .scrollIndicators(.hidden)
    }
}

/// One episode: its still, its number in pixel type, its name, length and day.
struct EpisodeRow: View {
    let episode: Episode

    var body: some View {
        HStack(spacing: Space.s) {
            RemoteImage(url: episode.thumbnail)
                .frame(width: 124, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: Radius.picture))
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text("\(episode.episode)").font(Theme.pixel(20)).foregroundStyle(Theme.gold)
                    Text(episode.title ?? "Episodio \(episode.episode)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.parchment)
                        .lineLimit(2)
                }
                let facts = Copy.facts(of: episode)
                if !facts.isEmpty {
                    Text(facts).font(.footnote).foregroundStyle(Theme.ash)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ash)
        }
        .padding(.vertical, Space.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ver sus versiones")
    }
}

/// The version Dante would pick, and the button that sends it to the TV.
struct BestVersionCard: View {
    let state: LoadState<VersionList>
    let remote: RemoteModel
    let media: MediaRef
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            switch state {
            case .idle, .loading:
                HStack(spacing: Space.s) {
                    DanteSprite(mood: .ponder, height: 52)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Buscando la mejor versión…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.parchment)
                        Text("El Mac pregunta a tus motores y a AllDebrid. Puede tardar medio minuto.")
                            .font(.footnote).foregroundStyle(Theme.ash)
                    }
                }
            case .loaded(let list):
                if let best = list.best {
                    found(best, of: list)
                } else {
                    Text("Ninguna versión").font(.headline).foregroundStyle(Theme.parchment)
                    Text(list.errors.isEmpty ? "Tus motores no encontraron nada que se pueda mandar a la tele." : "Tus motores fallaron: \(list.errors.joined(separator: " · "))")
                        .font(.footnote).foregroundStyle(Theme.ash)
                }
            case .failed(let error):
                Text(Copy.message(for: error)).font(.footnote).foregroundStyle(Theme.vellum)
                Button("Reintentar", action: retry).buttonStyle(.bordered).tint(Theme.parchment)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Content, so a solid card as in the preview; the glass stays on the controls that float.
        .background(Theme.ember, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Theme.parchment.opacity(0.08), lineWidth: 1) }
    }

    @ViewBuilder
    private func found(_ best: Source, of list: VersionList) -> some View {
        let summary = SourceSummary(best)
        HStack {
            Eyebrow(text: "La mejor para ti")
            Spacer()
            Text("de \(list.total) encontradas").font(.caption).foregroundStyle(Theme.ash)
        }
        SourceBadges(summary: summary, size: 20)
        Text(best.name)
            .font(.caption.monospaced())
            .foregroundStyle(Theme.vellum)
            .lineLimit(3)
        Text([summary.size, best.engine.capitalized, Copy.readiness(summary.readiness), Copy.versionNotes(summary)].compactMap { $0 }.joined(separator: " · "))
            .font(.footnote)
            .foregroundStyle(Theme.ash)
        SendButton(source: best, media: media, remote: remote)
            .padding(.top, Space.xxs)
    }
}

/// The big button: send this version to the TV chosen at the top.
struct SendButton: View {
    let source: Source
    let media: MediaRef
    let remote: RemoteModel

    var body: some View {
        Button {
            guard let target = remote.selected else { return }
            Task { await remote.cast(source, of: media, to: target) }
        } label: {
            HStack(spacing: Space.s) {
                if sending {
                    ProgressView().tint(Theme.parchment)
                } else {
                    Image(systemName: "play.fill")
                }
                Text(remote.selected.map { "Ver en \($0.name)" } ?? "Elige una tele arriba")
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: Space.xl - Space.xs)
        }
        .primaryButton()
        .controlSize(.large)
        .disabled(remote.selected == nil || sending)
        .sensoryFeedback(.success, trigger: remote.lastCast) { _, new in
            if case .done(.sent, _) = new { true } else { false }
        }
    }

    private var sending: Bool {
        if case .sending(source.id, _) = remote.lastCast { true } else { false }
    }
}

/// Readiness, picture and kind as badges, the audio on the right.
struct SourceBadges: View {
    let summary: SourceSummary
    var size: CGFloat = 19

    var body: some View {
        HStack(spacing: Space.xxs) {
            // Ready is said by the fill, not by a colour: AD+ filled, AD↓ and AD? an outline.
            switch summary.readiness {
            case .ready: Badge(text: summary.readiness.badge, look: .on, size: size)
            case .notReady, .unchecked: Badge(text: summary.readiness.badge, look: .outline, size: size)
            }
            ForEach(summary.picture, id: \.self) { Badge(text: $0, size: size) }
            if let kind = summary.kind {
                // A screener is a warning: an outline, like what is not ready.
                Badge(text: kind == "Disco completo" ? "DISCO" : kind.uppercased(), look: kind == "Screener" ? .outline : .fact, size: size)
            }
            if summary.cinemaAudio {
                Badge(text: "AUDIO DE CINE", look: .outline, size: size)
            }
            Spacer(minLength: Space.xxs)
            if summary.heard {
                Image(systemName: "waveform")
                    .font(.caption)
                    .foregroundStyle(Theme.ash)
                    .accessibilityLabel("Idioma leído del archivo")
            }
            Text(summary.audio)
                .font(.subheadline.weight(summary.audio == "Castellano" ? .semibold : .medium))
                .foregroundStyle(summary.audio == "Castellano" ? Theme.gold : Theme.ash)
                .lineLimit(1)
        }
    }
}
