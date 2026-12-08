import DanteRemoteKit
import SwiftUI

/// Every version of a film or episode, best first, with chips to narrow them down.
struct VersionsSheet: View {
    let api: DanteAPI
    let remote: RemoteModel
    let media: MediaRef
    /// The list the film's page already has, so the Mac is not asked twice.
    let found: VersionList?
    @State private var versions = Loader<VersionList>()
    @State private var filter: VersionFilter = .all
    @State private var picked: Source?
    /// The last one sent from this list, marked in it.
    @State private var sent: Source.ID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            heading
            content
        }
        .padding(.top, Space.m)
        .background(Theme.sheet)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.sheet)
        .overlay(alignment: .bottom) { CastBanner(remote: remote) }
        .nowPlayingDock()
        .confirmationDialog("¿Dónde la ves?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), titleVisibility: .visible, presenting: picked) { source in
            ForEach(orderedTargets) { target in
                Button(target.online ? "Ver en \(target.name)" : "Ver en \(target.name) (parece apagada)") {
                    Task {
                        await remote.cast(source, of: media, to: target)
                        if case .done(.sent, _) = remote.lastCast { sent = source.id }
                    }
                }
            }
        } message: { source in
            Text(source.name)
        }
        .sensoryFeedback(.success, trigger: remote.lastCast) { _, new in
            if case .done(.sent, _) = new { true } else { false }
        }
        .task {
            if let found {
                await versions.load { found }
            } else if case .idle = versions.state {
                await load()
            }
            if remote.targets.isEmpty { await remote.refreshTargets() }
        }
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(headline).font(.title3.weight(.bold)).foregroundStyle(Theme.parchment)
                if let list = versions.value, !list.sources.isEmpty {
                    Text("Las \(list.sources.count) mejores de \(list.total). AD+: está en AllDebrid y empieza al instante · AD↓: hay que descargarla · AD?: sin comprobar.")
                        .font(.footnote)
                        .foregroundStyle(Theme.ash)
                }
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                RoundIcon("xmark", style: .subheadline, weight: .bold)
                    .foregroundStyle(Theme.parchment)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar")
            .accessibilityShowsLargeContentViewer()
            .chromeTextLimit()
        }
        .padding(.horizontal, Space.m)
    }

    private var headline: String {
        guard let season = media.season, let episode = media.episode else { return "Versiones de \(media.title.name)" }
        return "\(media.title.name) · \(season)×\(String(format: "%02d", episode))"
    }

    @ViewBuilder
    private var content: some View {
        switch versions.state {
        case .idle, .loading:
            DanteWaiting(text: "Buscando versiones…", detail: "El Mac busca en tus motores y pregunta a AllDebrid cuáles están listas. Puede tardar medio minuto.")
                .frame(maxHeight: .infinity)
        case .loaded(let list) where list.sources.isEmpty:
            ContentUnavailableView("Ninguna versión", systemImage: "film.stack", description: Text(list.errors.isEmpty ? "Tus motores no encontraron nada que se pueda mandar a la tele." : "Tus motores fallaron: \(list.errors.joined(separator: " · "))"))
        case .loaded(let list):
            chips(list.sources)
            rows(list)
        case .failed(let error):
            FailureView(error: error) { Task { await load() } }
        }
    }

    private func chips(_ sources: [Source]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                ForEach(VersionFilter.allCases, id: \.self) { chip in
                    let chosen = chip == filter
                    Button {
                        withAnimation(.snappy) { filter = chip }
                    } label: {
                        Chip(text: "\(chip.label) · \(chip.apply(to: sources).count)", chosen: chosen)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(.horizontal, Space.m)
        }
        .scrollIndicators(.hidden)
    }

    private func rows(_ list: VersionList) -> some View {
        let shown = filter.apply(to: list.sources)
        return List {
            ForEach(VersionSection.of(shown)) { section in
                Section {
                    ForEach(section.sources) { source in
                        Button {
                            picked = source
                        } label: {
                            SourceRow(source: source, sentTo: source.id == sent ? lastTargetName : nil)
                        }
                        .buttonStyle(.plain)
                        .disabled(isSending)
                        .listRowBackground(Theme.sheet)
                        .listRowSeparatorTint(Theme.parchment.opacity(0.07))
                    }
                } header: {
                    if let title = section.title {
                        Eyebrow(text: title)
                            .padding(.top, Space.xs)
                    }
                }
            }
            if shown.isEmpty {
                Text("Ninguna de estas \(list.sources.count) pasa el filtro «\(filter.label)».")
                    .font(.footnote).foregroundStyle(Theme.ash)
                    .listRowBackground(Theme.sheet)
            }
            let notes = list.errors + list.warnings
            if !notes.isEmpty {
                Text("Avisos del Mac: \(notes.joined(separator: " · "))")
                    .font(.caption).foregroundStyle(Theme.ash)
                    .listRowBackground(Theme.sheet)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, Space.xxl + Space.m, for: .scrollContent)
    }

    private var lastTargetName: String? {
        if case let .done(_, target) = remote.lastCast { target.name } else { remote.selected?.name }
    }

    /// The TV used last first, so the usual choice is under the thumb.
    private var orderedTargets: [Target] {
        guard let selected = remote.selected else { return remote.targets }
        return [selected] + remote.targets.filter { $0 != selected }
    }

    private var isSending: Bool {
        if case .sending = remote.lastCast { true } else { false }
    }

    private func load() async {
        await versions.load { [api, media] in try await api.versions(of: media) }
    }
}

/// One version in the list.
struct SourceRow: View {
    let source: Source
    /// The TV it was just sent to, to mark it.
    var sentTo: String?

    var body: some View {
        let summary = SourceSummary(source)
        VStack(alignment: .leading, spacing: Space.xs) {
            SourceBadges(summary: summary)
            Text(source.name)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.vellum)
                .lineLimit(2)
            Text([summary.size, source.engine.capitalized, summary.kind == "Disco completo" ? "disco completo con menús" : nil, Copy.versionNotes(summary), sentTo.map { "enviada a \($0)" }].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(sentTo == nil ? Theme.ash : Theme.flame)
        }
        .padding(.vertical, Space.xs)
        .padding(.horizontal, sentTo == nil ? 0 : Space.s)
        .background {
            // The one on the TV now: in flame.
            if sentTo != nil {
                RoundedRectangle(cornerRadius: Radius.panel).fill(Theme.flame.opacity(0.08))
                    .overlay { RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Theme.flame) }
            }
        }
        .opacity(summary.readiness == .ready ? 1 : 0.8)
        .contentShape(Rectangle())
    }
}

/// What happened with the last thing sent, floating along the bottom, with Dante reacting.
struct CastBanner: View {
    let remote: RemoteModel

    var body: some View {
        Group {
            if let state = remote.lastCast {
                Button {
                    remote.dismissCast()
                } label: {
                    HStack(spacing: Space.s) {
                        DanteSprite(mood: mood(state), height: 48)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text(headline(state)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.parchment)
                            if let detail = detail(state) {
                                Text(detail).font(.footnote).foregroundStyle(Theme.vellum).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Space.s)
                    .padding(.leading, Space.s)
                    .padding(.trailing, Space.m)
                    .glassEffect(in: RoundedRectangle(cornerRadius: Radius.card))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.s)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityHint("Toca para quitar el aviso")
                .task(id: state) {
                    // A film that started needs no more words; a problem stays until it is read.
                    guard case .done(.sent, _) = state else { return }
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    withAnimation { remote.dismissCast() }
                }
            }
        }
        .animation(.snappy, value: remote.lastCast)
    }

    private func mood(_ state: CastState) -> DanteSprite.Mood {
        switch state {
        case .sending: .ponder
        case .done(.sent, _): .play
        default: .idle
        }
    }

    private func headline(_ state: CastState) -> String {
        switch state {
        case .sending(_, let target): "Enviando a \(target.name)…"
        case .done(let outcome, let target): Copy.headline(for: outcome, to: target.name)
        case .failed: "No ha funcionado"
        }
    }

    private func detail(_ state: CastState) -> String? {
        switch state {
        case .sending: nil
        case .done(let outcome, let target): Copy.detail(for: outcome, to: target.name)
        case .failed(let error): Copy.message(for: error)
        }
    }
}
