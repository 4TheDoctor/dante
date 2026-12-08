import DanteRemoteKit
import SwiftUI

/// Where a tap on a title leads.
enum Route: Hashable {
    case title(Title)
    case related(Title)
    case list(DanteList)
}

/// A poster with the name under it, as on the shelves and in the results.
struct PosterCell: View {
    let title: Title
    var width: CGFloat? = 104

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            RemoteImage(url: title.poster)
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: Radius.picture))
                .overlay {
                    if title.poster == nil {
                        Text(title.name)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Theme.vellum)
                            .padding(Space.s)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if title.progress == nil, let episode = title.episode, Copy.isNew(episode) {
                        Badge(text: "NUEVO", size: 17).padding(Space.xxs)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress = title.progress {
                        // How far it was watched, as Trakt has it.
                        WatchedBar(fraction: Double(progress) / 100)
                            .padding(.horizontal, Space.xs)
                            .padding(.bottom, Space.xs)
                    }
                }
            Text(title.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.parchment)
                .lineLimit(1)
            if ready || fourK {
                // What plays at once (the debrid's emblem, first) and in 4K (last) go in this line, off the poster,
                // where they hide nothing of it. When it runs out, the caption gets shorter before it is cut.
                ViewThatFits(in: .horizontal) {
                    captionLine(caption)
                    captionLine(shortCaption)
                }
            } else {
                captionLine(caption)
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var ready: Bool { title.available?.ready == true }
    private var fourK: Bool { title.available?.fourK == true }

    private func captionLine(_ text: String) -> some View {
        HStack(spacing: Space.xs) {
            if ready { DebridMark(service: .allDebrid) }
            Group {
                if fourK { Text("\(text) · \(Text("4K").bold())") } else { Text(text) }
            }
            .font(.caption)
            .foregroundStyle(Theme.ash)
            .lineLimit(1)
        }
    }

    /// The caption when the marks after it leave no room for all of it: the episode alone, or the year.
    private var shortCaption: String {
        if let episode = title.episode { return "T\(episode.season) · E\(episode.episode)" }
        return title.year.map(String.init) ?? (title.type == .movie ? "Película" : "Serie")
    }

    /// The episode a feed shelf is about and how far it was watched; else what it is and its year.
    private var caption: String {
        let watched = title.progress.map { "vas por el \($0) %" }
        if let episode = title.episode {
            return (["T\(episode.season) · E\(episode.episode)"] + [watched ?? episode.title].compactMap { $0 }).joined(separator: " · ")
        }
        if let watched { return watched.prefix(1).uppercased() + watched.dropFirst() }
        return [title.type == .movie ? "Película" : "Serie", title.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Titles in three columns: the search results, and the titles like one.
struct PosterGrid: View {
    let titles: [Title]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Space.s, alignment: .top), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: Space.m) {
            ForEach(titles) { title in
                NavigationLink(value: Route.title(title)) {
                    PosterCell(title: title, width: nil)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Space.m)
    }
}

/// "Parecidas": what TMDB recommends after one title.
struct RelatedScreen: View {
    let title: Title
    let api: DanteAPI
    @State private var related = Loader<[Title]>()

    var body: some View {
        ScrollView {
            switch related.state {
            case .idle, .loading:
                DanteWaiting(text: "Buscando parecidas…").padding(.top, Space.xxl + Space.xl)
            case .loaded(let titles) where titles.isEmpty:
                ContentUnavailableView("Sin parecidas", systemImage: "rectangle.stack", description: Text("Ni TMDB ni Trakt recomiendan nada después de \(title.name)."))
                    .padding(.top, Space.xxl)
            case .loaded(let titles):
                PosterGrid(titles: titles).padding(.vertical, Space.s)
            case .failed(let error):
                FailureView(error: error) { Task { await load() } }.padding(.top, Space.xxl)
            }
        }
        .background(Theme.pit)
        .navigationTitle("Parecidas a \(title.name)")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = related.state { await load() } }
    }

    private func load() async {
        await related.load { [api, title] in try await api.related(to: title) }
    }
}

/// Dante thinking, with what he is doing under him.
struct DanteWaiting: View {
    let text: String
    var detail: String?

    var body: some View {
        VStack(spacing: Space.s) {
            DanteSprite(mood: .ponder, height: 64)
            Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.parchment)
            if let detail {
                Text(detail).font(.footnote).foregroundStyle(Theme.ash).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, Space.xl)
        .frame(maxWidth: .infinity)
    }
}
