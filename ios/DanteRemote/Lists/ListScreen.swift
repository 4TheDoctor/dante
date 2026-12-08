import DanteRemoteKit
import SwiftUI

/// A Dante list (Dragon Ball without the filler…): where it goes on, and every episode. Touching one plays it on
/// the TV chosen at the top, and Kodi goes on with the next ones by itself.
struct ListScreen: View {
    let list: DanteList
    let asked: ListAsked?
    let api: DanteAPI
    let remote: RemoteModel
    @State private var detail = Loader<ListDetail>()

    /// Where it goes on: what every TV kept, once read; until then, what the home had.
    private var next: ListNext? { detail.value.map(\.next) ?? list.next }
    private var lineage: String { Copy.listLineage(next: next, count: list.count, asked: detail.value?.asked ?? asked) }

    private func episode(_ n: Int) -> ListEpisode? { detail.value?.episodes.first { $0.n == n } }

    private func reload() async {
        await detail.load { [api, list] in try await api.list(list.id) }
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    header
                    goOn
                    episodes
                }
                .padding(.bottom, Space.xxl + Space.m)
            }
            .ignoresSafeArea(edges: .top)
            .background(Theme.pit)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { TargetMenu(remote: remote, floating: false) }
                ToolbarItem(placement: .topBarTrailing) { RemoteButtonView(floating: false) }
            }
            .overlay(alignment: .bottom) { CastBanner(remote: remote) }
            .refreshable { await reload() }
            .task {
                if detail.value == nil { await reload() }
                // Long lists open where they go on, not at the first episode.
                if let next, next.position > 3 {
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation { scroller.scrollTo(next.n, anchor: .center) }
                }
            }
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: list.fanart ?? list.poster, alignment: .center)
                .frame(height: 320)
                .frame(maxWidth: .infinity)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Theme.pit.opacity(0.5), location: 0),
                        .init(color: Theme.pit.opacity(0), location: 0.25),
                        .init(color: Theme.pit.opacity(0.4), location: 0.55),
                        .init(color: Theme.pit, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: Space.s) {
                Eyebrow(text: "Lista de Dante")
                Text(list.title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Theme.parchment)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                if let plot = list.plot {
                    Text(plot)
                        .font(.footnote)
                        .foregroundStyle(Theme.vellum)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.m)
        }
    }

    /// The big button: the episode it goes on with, or the first one.
    @ViewBuilder
    private var goOn: some View {
        let first = detail.value?.episodes.first
        VStack(alignment: .leading, spacing: Space.s) {
            if let next {
                let resume = episode(next.n)?.resume
                PlayEpisodeButton(label: resume.map { "Seguir el \(next.n) desde \(Copy.clock($0.seconds))" } ?? "Seguir con el \(next.n)",
                                  n: next.n, resume: resume?.seconds, list: list, remote: remote)
            } else if let first {
                PlayEpisodeButton(label: "Empezar con el \(first.n)", n: first.n, resume: nil, list: list, remote: remote)
            }
            Text(lineage + " Al acabar un episodio, la tele pone el siguiente de la lista.")
                .font(.caption)
                .foregroundStyle(Theme.ash)
        }
        .padding(.horizontal, Space.m)
    }

    @ViewBuilder
    private var episodes: some View {
        switch detail.state {
        case .idle, .loading:
            DanteWaiting(text: "Leyendo la lista…").padding(.top, Space.xl).frame(maxWidth: .infinity)
        case .failed(let error):
            FailureView(error: error) { Task { await detail.load { [api, list] in try await api.list(list.id) } } }
        case .loaded(let found):
            LazyVStack(alignment: .leading, spacing: Space.xxs) {
                Text("\(found.episodes.count) episodios, en orden. Toca uno para verlo en \(remote.selected?.name ?? "la tele").")
                    .font(.caption)
                    .foregroundStyle(Theme.ash)
                    .padding(.bottom, Space.xs)
                ForEach(found.episodes) { episode in
                    Button {
                        play(episode, from: episode.resume?.seconds)
                    } label: {
                        ListEpisodeRow(episode: episode, isNext: episode.n == next?.n, sending: sending(episode.n))
                    }
                    .buttonStyle(.plain)
                    .disabled(remote.selected == nil)
                    .contextMenu {
                        if let resume = episode.resume {
                            Button("Seguir desde \(Copy.clock(resume.seconds))", systemImage: "play.fill") { play(episode, from: resume.seconds) }
                        }
                        Button("Desde el principio", systemImage: "backward.end.fill") { play(episode, from: nil) }
                    }
                    .id(episode.n)
                }
            }
            .padding(.horizontal, Space.m)
        }
    }

    private func sending(_ n: Int) -> Bool {
        if case .sending(RemoteModel.episodeID(n, of: list.id), _) = remote.lastCast { true } else { false }
    }

    private func play(_ episode: ListEpisode, from resume: Int?) {
        guard let target = remote.selected else { return }
        Task { await remote.castEpisode(episode.n, of: list, resume: resume, to: target) }
    }
}

/// The big red button of a list.
struct PlayEpisodeButton: View {
    let label: String
    let n: Int
    let resume: Int?
    let list: DanteList
    let remote: RemoteModel

    var body: some View {
        Button {
            guard let target = remote.selected else { return }
            Task { await remote.castEpisode(n, of: list, resume: resume, to: target) }
        } label: {
            HStack(spacing: Space.s) {
                if sending {
                    ProgressView().tint(Theme.parchment)
                } else {
                    Image(systemName: "play.fill")
                }
                Text(remote.selected.map { "\(label) en \($0.name)" } ?? "Elige una tele arriba")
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
        if case .sending(RemoteModel.episodeID(n, of: list.id), _) = remote.lastCast { true } else { false }
    }
}

/// One episode of a list: its picture, number and name; seen ones dimmed with a tick, the one left halfway with how
/// far it got, and SIGUE on the one it goes on with.
struct ListEpisodeRow: View {
    let episode: ListEpisode
    let isNext: Bool
    let sending: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            RemoteImage(url: episode.thumb)
                .frame(width: 124, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: Radius.picture))
                .opacity(episode.seen && episode.resume == nil ? 0.45 : 1)
                .overlay(alignment: .topTrailing) {
                    if episode.seen && episode.resume == nil {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(Theme.parchment, Theme.soot.opacity(0.8))
                            .padding(Space.xxs)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let resume = episode.resume {
                        WatchedBar(fraction: resume.fraction).padding(Space.xs)
                    }
                }
                .overlay {
                    if sending { ProgressView().tint(Theme.parchment) }
                }
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text("\(episode.n)").font(Theme.pixel(20)).foregroundStyle(Theme.gold)
                    Text(episode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.parchment)
                        .lineLimit(2)
                }
                HStack(spacing: Space.xs) {
                    if isNext {
                        Badge(text: "SIGUE", look: .on, size: 18)
                    }
                    if let state = Copy.episodeState(episode) {
                        Text(state).font(.footnote).foregroundStyle(episode.resume != nil ? Theme.vellum : Theme.ash).lineLimit(1)
                    } else if !isNext, let saga = episode.plot?.split(separator: "\n").first {
                        Text(saga).font(.footnote).foregroundStyle(Theme.ash).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.fill").font(.footnote).foregroundStyle(Theme.ash)
        }
        .padding(.vertical, Space.xs)
        .padding(.horizontal, isNext ? Space.xs : 0)
        // The thumbnail sits 6 in: its corners (10) and the row's (17) nest.
        .background(isNext ? Theme.ember : .clear, in: RoundedRectangle(cornerRadius: Radius.panel))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ponerlo en la tele")
    }
}

/// The lists on the home screen: a wide card for each, with the episode it goes on with.
struct ListsShelf: View {
    let lists: [DanteList]
    let asked: ListAsked?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Tus listas")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.parchment)
                    .accessibilityAddTraits(.isHeader)
                Text("Las que preparó Dante para la tele, en orden y sin relleno.")
                    .font(.caption)
                    .foregroundStyle(Theme.ash)
            }
            .padding(.horizontal, Space.m)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.s) {
                    ForEach(lists) { list in
                        NavigationLink(value: Route.list(list)) { ListCard(list: list, asked: asked) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Space.m)
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct ListCard: View {
    let list: DanteList
    let asked: ListAsked?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            RemoteImage(url: list.next?.thumb ?? list.fanart ?? list.poster)
                .frame(width: 270, height: 152)
                .clipShape(RoundedRectangle(cornerRadius: Radius.picture))
                .overlay(alignment: .bottom) {
                    if let next = list.next {
                        WatchedBar(fraction: Double(next.position) / Double(max(list.count, 1))).padding(Space.s)
                    }
                }
            Text(list.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.parchment)
                .lineLimit(1)
            Text(Copy.listNext(list))
                .font(.footnote)
                .foregroundStyle(Theme.vellum)
                .lineLimit(1)
            Text(Copy.listLineage(list, asked: asked))
                .font(.caption2)
                .foregroundStyle(Theme.ash)
                .lineLimit(2)
        }
        .frame(width: 270, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
