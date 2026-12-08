import DanteRemoteKit
import SwiftUI

/// The first screen: this week's top title big, the shelves under it, and the search along the bottom.
struct HomeScreen: View {
    let api: DanteAPI
    let remote: RemoteModel
    @State private var home: HomeModel
    @State private var search: SearchModel
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var showsSettings = false
    /// The title showing in the carousel on top.
    @State private var heroPage = 0
    /// The width the carousel has, to size the answer bubbles to it.
    @State private var heroWidth: CGFloat = 390
    /// The next title came in from the right (swiped right to left, turned by itself, or one left): the bubbles'
    /// wave runs leftward. Going back to the one before, it runs rightward.
    @State private var heroLeftward = true
    /// The title flying off the carousel, and which way.
    @State private var leaving: (id: Title.ID, opinion: Opinion)?

    init(api: DanteAPI, remote: RemoteModel) {
        self.api = api
        self.remote = remote
        #if DEBUG
        // Pressing the answers by itself, nothing may reach Trakt: the undo window outlasts the run.
        _home = State(initialValue: HomeModel(api: api, undoWindow: FrameMeter.autoTaps ? .seconds(3600) : .seconds(5)))
        #else
        _home = State(initialValue: HomeModel(api: api))
        #endif
        _search = State(initialValue: SearchModel(api: api))
    }

    var body: some View {
        ZStack {
            Theme.pit.ignoresSafeArea()
            if searching || !query.isEmpty {
                results
            } else {
                shelves
            }
        }
        .safeAreaInset(edge: .bottom) { searchBar }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .title(let title): TitleScreen(title: title, api: api, remote: remote)
            case .related(let title): RelatedScreen(title: title, api: api)
            case .list(let list): ListScreen(list: list, asked: home.listsAsked, api: api, remote: remote)
            }
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack { SettingsScreen(firstRun: false) }
        }
        .task(id: query) {
            // Wait for a pause in the typing, so the Mac is not asked for every letter.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await search.search(query)
        }
        .task {
            async let tvs: Void = remote.refreshTargets()
            if home.rows.isEmpty { await home.load() }
            await tvs
        }
        #if DEBUG
        .task { await autoTap() }
        #endif
    }

    #if DEBUG
    /// Debug builds launched with `DANTE_AUTOTAP=1`: presses each answer three times as a finger would, and undoes
    /// each 1.6 s later; with `DANTE_FRAMES=1` every late frame names the step before it.
    private func autoTap() async {
        guard FrameMeter.autoTaps else { return }
        // The phone must not lock halfway through.
        UIApplication.shared.isIdleTimerDisabled = true
        while home.heroes.isEmpty {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
        }
        try? await Task.sleep(for: .seconds(3))
        for round in 1...3 {
            for index in [0, 1, 2] {
                guard !Task.isCancelled else { return }
                FrameMeter.shared.mark("auto \(round): \(answers[index].symbol)")
                answers[index].action()
                try? await Task.sleep(for: .milliseconds(1600))
                // Always undone, even if the wait was cut short.
                FrameMeter.shared.mark("undo")
                withAnimation(.pop) { home.undo() }
                try? await Task.sleep(for: .milliseconds(1400))
            }
        }
        FrameMeter.shared.mark("auto done")
    }
    #endif

    // MARK: - Shelves

    @ViewBuilder
    private var shelves: some View {
        if let error = home.error {
            VStack {
                topBar
                FailureView(error: error) { Task { await home.load() } }
            }
        } else if home.rows.isEmpty, home.building != nil || !home.warnings.isEmpty {
            VStack {
                topBar
                Spacer()
                firstCheck
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.l) {
                    hero
                    Lineage(home: home)
                    if !home.lists.isEmpty {
                        ListsShelf(lists: home.lists, asked: home.listsAsked)
                    }
                    ForEach(home.rows) { row in
                        ShelfView(row: row) { opinion, title in say(opinion, of: title) }
                    }
                }
                .padding(.bottom, Space.l)
            }
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .top) { topBar }
            .overlay(alignment: .bottom) { OpinionNote(home: home) }
            .refreshable { await home.load() }
        }
    }

    /// The Mac's first look at what can be watched, or why it could not look.
    @ViewBuilder
    private var firstCheck: some View {
        if let progress = home.building {
            VStack(spacing: Space.s) {
                DanteSprite(mood: .search, height: 72)
                Text("Dante está mirando qué se puede ver")
                    .font(.headline)
                    .foregroundStyle(Theme.parchment)
                Text("Busca en tus motores cada película nueva en digital y cada episodio de esta semana. Solo quedan los que tienen versiones.")
                    .font(.footnote)
                    .foregroundStyle(Theme.ash)
                    .multilineTextAlignment(.center)
                if progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                        .tint(Theme.flame)
                        .frame(maxWidth: 220)
                    Text("\(progress.done) de \(progress.total) títulos comprobados")
                        .font(Theme.pixel(18))
                        .foregroundStyle(Theme.gold)
                }
            }
            .padding(.horizontal, Space.xl)
        } else {
            ContentUnavailableView {
                Label("Nada que mostrar todavía", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Avisos del Mac: \(home.warnings.joined(separator: " · "))")
            } actions: {
                Button("Reintentar") { Task { await home.load() } }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var topBar: some View {
        GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                TargetMenu(remote: remote)
                Spacer()
                RemoteButtonView()
                Button {
                    showsSettings = true
                } label: {
                    RoundIcon("gearshape")
                        .foregroundStyle(Theme.parchment)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .accessibilityLabel("Ajustes")
                .accessibilityShowsLargeContentViewer()
            }
        }
        .overlay {
            Text("DANTE")
                .font(Theme.wordmark(28))
                .tracking(1)
                .foregroundStyle(Theme.parchment)
                .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
                .accessibilityAddTraits(.isHeader)
        }
        .chromeTextLimit()
        .padding(.horizontal, Space.m)
        .padding(.top, Space.xs)
    }

    /// How long each title stays on top before the next one comes.
    private static let heroTurn: Duration = .seconds(20)

    @ViewBuilder
    private var hero: some View {
        if home.heroes.isEmpty {
            // The shelves are on their way: room for the titles on top, so nothing jumps.
            Theme.ember.opacity(0.4)
                .frame(height: heroWidth * goldenRatio)
                .overlay { DanteSprite(mood: .idle, height: 64) }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heroWidth = $0 }
        } else {
            let bubble = Self.bubbleSize(for: heroWidth)
            // The bubbles' row (they float a little above and below), the dots under it, and a little air.
            let room = bubble.size + 24 + (home.heroes.count > 1 ? Space.xs + 6 : 0) + Space.xxs
            ZStack(alignment: .bottom) {
                TabView(selection: Binding(get: { heroPage }, set: { page in
                    #if DEBUG
                    FrameMeter.shared.mark("page \(page)")
                    #endif
                    heroLeftward = page > heroPage
                    heroPage = page
                })) {
                    ForEach(Array(home.heroes.enumerated()), id: \.element.id) { index, hero in
                        HeroPage(hero: hero, card: home.heroCards[hero.id], leaving: leaving?.id == hero.id ? leaving?.opinion : nil, room: room)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // One set of answers for whichever title shows: they stay while the pages slide under them.
                VStack(spacing: Space.xs) {
                    BubbleRow(bubbles: answers, size: bubble.size, gap: bubble.gap, turn: home.heroes.indices.contains(heroPage) ? home.heroes[heroPage].id : "", leftward: heroLeftward)
                    if home.heroes.count > 1 {
                        HeroDots(count: home.heroes.count, current: heroPage)
                    }
                }
                .padding(.bottom, Space.xxs)
            }
            // The golden rectangle standing: as tall as the width times φ (631 on a 390 phone).
            .frame(height: heroWidth * goldenRatio)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heroWidth = $0 }
            // Each title stays 20 seconds; swiping starts the count again.
            .task(id: heroPage) {
                await home.cardsNear(heroPage)
                try? await Task.sleep(for: Self.heroTurn)
                guard !Task.isCancelled, home.heroes.count > 1 else { return }
                heroLeftward = true
                withAnimation(.easeInOut(duration: 0.7)) { heroPage = (heroPage + 1) % home.heroes.count }
            }
            .onChange(of: home.heroes.count) { _, count in
                if heroPage >= count { heroPage = 0 }
            }
        }
    }

    // MARK: - Opinions

    /// Three bubbles across the width in golden steps: the side ones are the middle one over ∛φ; the gap beside each is
    /// a side bubble over φ², and the room at each edge a side bubble over φ, which is the gap times φ, so the room
    /// inside the group is clearly less than around it and the eye reads the three as one. As 1/φ + 1/φ² = 1, gap and
    /// edge on each side add up to one side bubble: the width is the middle one plus four side ones.
    /// On a 390 phone: 88 in the middle, 75 at the sides, gaps of 29 and edges of 47.
    static func bubbleSize(for width: CGFloat) -> (size: CGFloat, gap: CGFloat) {
        let size = (width / (1 + 4 * BubbleRow.sideScale)).rounded(.down)
        return (size, (size * BubbleRow.sideScale / pow(goldenRatio, 2)).rounded())
    }

    /// The three answers, about the title showing.
    private var answers: [BubbleRow.Bubble] {
        let current = home.heroes.indices.contains(heroPage) ? home.heroes[heroPage].title : nil
        let name = current.map { ": \($0.name)" } ?? ""
        return [
            .init(id: 0, symbol: "xmark", colour: Self.tint(of: .notForMe), label: "No es para mí\(name)") { if let current { fly(.notForMe, current) } },
            .init(id: 1, symbol: "plus", colour: Self.tint(of: .want), label: "Me apetece\(name)") { if let current { say(.want, of: current) } },
            .init(id: 2, symbol: "checkmark", colour: Self.tint(of: .seen(liked: nil)), label: "Ya la vi\(name)") { if let current { fly(.seen(liked: nil), current) } },
        ]
    }

    /// The card flies off the way of what was said, then the opinion is given (and can be undone for a few seconds).
    private func fly(_ opinion: Opinion, _ title: Title) {
        guard home.heroes.contains(where: { $0.id == title.id }) else { return say(opinion, of: title) }
        #if DEBUG
        FrameMeter.shared.mark("card flies")
        #endif
        withAnimation(.easeIn(duration: 0.35)) { leaving = (title.id, opinion) }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            say(opinion, of: title)
            leaving = nil
        }
    }

    private func say(_ opinion: Opinion, of title: Title) {
        // One leaving lets the next come in from the right.
        if opinion.leaves { heroLeftward = true }
        #if DEBUG
        FrameMeter.shared.mark("say \(opinion.name)")
        #endif
        withAnimation(.pop) { home.say(opinion, of: title) }
    }

    static func symbol(of opinion: Opinion) -> String {
        switch opinion {
        case .notForMe: "xmark"
        case .seen: "checkmark"
        case .want: "plus"
        }
    }

    /// The colour each answer fills with: the same in its bubble and in the note that says it was taken.
    static func tint(of opinion: Opinion) -> Color {
        switch opinion {
        case .notForMe: Theme.flame
        case .want: Theme.gold
        case .seen: Theme.green
        }
    }

    // MARK: - Search

    @ViewBuilder
    private var results: some View {
        ScrollView {
            switch search.results.state {
            case .idle:
                VStack(spacing: Space.s) {
                    DanteSprite(mood: .search, height: 72)
                    Text("Escribe el nombre de una película o serie. El Mac la busca en tus motores, la ordena con tus gustos y la manda a la tele.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ash)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.xxl + Space.xl)
            case .loading:
                DanteWaiting(text: "Buscando «\(query.trimmingCharacters(in: .whitespaces))»…").padding(.top, Space.xxl + Space.xl)
            case .loaded(let titles) where titles.isEmpty:
                ContentUnavailableView.search(text: query).padding(.top, Space.xxl)
            case .loaded(let titles):
                PosterGrid(titles: titles).padding(.vertical, Space.s)
            case .failed(let error):
                FailureView(error: error) { Task { await search.search(query) } }.padding(.top, Space.xxl)
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var searchBar: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.vellum)
            TextField("Buscar película o serie", text: $query)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .foregroundStyle(Theme.parchment)
            if searching || !query.isEmpty {
                Button {
                    query = ""
                    searching = false
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(Theme.ash)
                        .frame(minWidth: Space.xl, minHeight: Space.xl)
                }
                .accessibilityLabel("Dejar de buscar")
            } else {
                DanteSprite(mood: .search, height: 32)
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.s)
        .frame(minHeight: 52)
        .glassEffect(.regular.interactive(), in: Capsule())
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.xs)
    }
}

/// One shelf: its name and a row of posters. Holding a poster of something not started gives the three answers.
struct ShelfView: View {
    let row: ShelfRow
    var opine: (Opinion, Title) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(row.shelf.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.parchment)
                    .accessibilityAddTraits(.isHeader)
                if let about = row.about {
                    Text(about)
                        .font(.caption)
                        .foregroundStyle(Theme.ash)
                }
            }
            .padding(.horizontal, Space.m)
            switch row.titles {
            case .idle, .loading:
                ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: Radius.picture).fill(Theme.ember).frame(width: 104, height: 156)
                        }
                    }
                    .padding(.horizontal, Space.m)
                }
                .scrollDisabled(true)
            case .loaded(let titles):
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Space.s) {
                        ForEach(titles) { title in
                            NavigationLink(value: Route.title(title)) { PosterCell(title: title) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if title.progress == nil && title.episode == nil {
                                        Button("No es para mí", systemImage: "xmark") { opine(.notForMe, title) }
                                        Button("Ya la vi", systemImage: "checkmark") { opine(.seen(liked: nil), title) }
                                        Button("Me apetece", systemImage: "plus") { opine(.want, title) }
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, Space.m)
                }
                .scrollIndicators(.hidden)
            case .failed(let error):
                Text(Copy.message(for: error))
                    .font(.footnote)
                    .foregroundStyle(Theme.ash)
                    .padding(.horizontal, Space.m)
            }
        }
    }
}

/// A title's name as its logo, or in letters while there is none.
struct TitleLogo: View {
    let name: String
    let logo: URL?
    var maxWidth: CGFloat = 230
    var maxHeight: CGFloat = 90

    var body: some View {
        Group {
            if let logo {
                AsyncImage(url: logo) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        letters
                    }
                }
            } else {
                letters
            }
        }
        .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .leading)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isHeader)
    }

    private var letters: some View {
        Text(name)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(Theme.parchment)
            .lineLimit(2)
            .minimumScaleFactor(0.6)
            .shadow(color: .black.opacity(0.5), radius: 8)
    }
}

/// One title of the carousel on top: its backdrop, logo, facts and plot, and the buttons to pick a version.
struct HeroPage: View {
    let hero: Hero
    let card: TitleDetails?
    /// What was said of it while it flies off: away to the side when not for the person, up when already seen.
    var leaving: Opinion?
    /// The room left at the bottom for the answers, which stay over the pages.
    var room: CGFloat = 0

    var body: some View {
        let title = hero.title
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: card?.backdrop ?? title.backdrop)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Theme.pit.opacity(0.55), location: 0),
                        .init(color: Theme.pit.opacity(0), location: 0.22),
                        .init(color: Theme.pit.opacity(0), location: 0.42),
                        .init(color: Theme.pit.opacity(0.85), location: 0.74),
                        .init(color: Theme.pit, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: Space.s) {
                Eyebrow(text: hero.shelf)
                TitleLogo(name: title.name, logo: card?.logo, maxWidth: 250, maxHeight: 64)
                Text(card.map(Copy.facts(of:)) ?? (title.type == .movie ? "Película" : "Serie"))
                    .font(.footnote)
                    .foregroundStyle(Theme.vellum)
                if let plot = card?.plot ?? title.plot {
                    Text(plot)
                        .font(.subheadline)
                        .foregroundStyle(Theme.parchment.opacity(0.9))
                        .lineLimit(2)
                }
                HStack(spacing: Space.s) {
                    NavigationLink(value: Route.title(title)) {
                        Label(title.type == .movie ? "Elegir versión" : "Ver episodios", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .primaryButton()
                    NavigationLink(value: Route.related(title)) {
                        Text("Parecidas").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.parchment)
                }
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .padding(.top, Space.xxs)
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, room + Space.s)
        }
        .offset(x: leaving == .notForMe ? -460 : 0, y: leaving.map { $0 == .notForMe ? 80 : -520 } ?? 0)
        .rotationEffect(.degrees(leaving == .notForMe ? -14 : 0))
        .opacity(leaving == nil ? 1 : 0)
    }
}

/// Where the carousel is: one mark per title, the one showing long and filled. They sit on the picture, not on glass.
struct HeroDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Theme.parchment : Theme.parchment.opacity(0.35))
                    .frame(width: i == current ? 17 : 6, height: 6)
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 3)
        .animation(.snappy, value: current)
        .accessibilityElement()
        .accessibilityLabel("Destacado \(current + 1) de \(count). Desliza para ver otro; cambia solo cada 20 segundos.")
    }
}
