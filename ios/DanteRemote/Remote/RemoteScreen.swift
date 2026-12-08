import DanteRemoteKit
import SwiftUI

/// The TV's remote on the phone: what plays and how far, the player's buttons, the audio and subtitle tracks, the
/// volume, and the arrows to move around Kodi. Every press goes to the Mac, which passes it on to the TV.
///
/// One tint only: play and pause, the button the thumb looks for. The rest is plain glass.
struct RemoteScreen: View {
    let player: NowPlayingModel
    let remote: RemoteModel
    @Environment(\.dismiss) private var dismiss
    /// The second the finger is on while dragging the bar; nil when it is not dragging.
    @State private var scrubbing: Double?
    @State private var volume: Double?
    @State private var presses = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let now = player.now, now.playing {
                        artwork(now)
                        scrubber(now)
                        transport(now)
                        tracks(now)
                    } else {
                        idle
                    }
                    volumeRow
                    DPad { key in press(.key(key)) }
                    lineage
                }
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.l)
            }
            .background(Theme.pit)
            .navigationTitle("Mando")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { TargetMenu(remote: remote, floating: false) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar", systemImage: "xmark") { dismiss() }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: presses)
            .onChange(of: player.now?.skip) { _, skip in
                if let skip { AccessibilityNotification.Announcement("En la tele: \(skip)").post() }
            }
            .task(id: remote.selected?.id) {
                guard let target = remote.selected else { return }
                await player.watch(target, every: .seconds(1))
            }
        }
    }

    private func press(_ button: RemoteButton) {
        guard let target = remote.selected else { return }
        presses += 1
        Task { await player.press(button, on: target) }
    }

    // MARK: - What plays

    private func artwork(_ now: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            RemoteImage(url: now.thumb ?? now.fanart)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Radius.panel))
                .overlay(alignment: .topLeading) {
                    if now.paused {
                        Badge(text: "EN PAUSA").padding(Space.s)
                    }
                }
                // The TV's skip button, in the corner where the TV shows it, while it shows there.
                .overlay(alignment: .bottomTrailing) {
                    if let skip = now.skip {
                        TVSkipButton(label: skip) { press(.skip) }
                            .padding(Space.s)
                            .transition(.opacity)
                    }
                }
                .animation(.smooth, value: now.skip)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(now.title.isEmpty ? "Sin título" : now.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.parchment)
                    .lineLimit(2)
                let subtitle = Copy.nowSubtitle(now)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.vellum)
                }
            }
        }
        .padding(.top, Space.s)
    }

    private func scrubber(_ now: NowPlaying) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = Double(player.position(at: context.date))
            let shown = scrubbing ?? position
            VStack(spacing: Space.xxs) {
                Slider(
                    value: Binding(get: { shown }, set: { scrubbing = $0 }),
                    in: 0...Double(max(now.total, 1)),
                    onEditingChanged: { editing in
                        guard !editing, let to = scrubbing else { return }
                        press(.seek(to: Int(to)))
                        scrubbing = nil
                    }
                )
                .tint(Theme.parchment)
                .accessibilityLabel("Posición")
                .accessibilityValue("\(Copy.clock(Int(shown))) de \(Copy.clock(now.total))")
                HStack {
                    Text(Copy.clock(Int(shown)))
                    Spacer()
                    Text("-" + Copy.clock(max(0, now.total - Int(shown))))
                }
                .font(Theme.pixel(20))
                .foregroundStyle(Theme.ash)
            }
        }
    }

    private func transport(_ now: NowPlaying) -> some View {
        let first = (now.queue?.position ?? 1) <= 1
        let last = now.queue.map { $0.position >= $0.count } ?? true
        return GlassEffectContainer(spacing: Space.m) {
            HStack {
                roundButton("backward.end.fill", label: "Anterior", style: .body) { press(.previous) }.disabled(first).opacity(first ? 0.4 : 1)
                Spacer()
                roundButton("gobackward.10", label: "Atrás 10 segundos", style: .title3) { press(.jump(by: -10)) }
                Spacer()
                Button {
                    press(.playPause)
                } label: {
                    RoundIcon(now.paused ? "play.fill" : "pause.fill", side: Space.xxl, style: .title, weight: .bold)
                        .foregroundStyle(Theme.parchment)
                        .contentTransition(.symbolEffect(.replace))
                        .glassEffect(.regular.tint(Theme.button).interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(now.paused ? "Seguir" : "Pausa")
                .accessibilityShowsLargeContentViewer()
                Spacer()
                roundButton("goforward.30", label: "Adelante 30 segundos", style: .title3) { press(.jump(by: 30)) }
                Spacer()
                roundButton("forward.end.fill", label: "Siguiente", style: .body) { press(.next) }.disabled(last).opacity(last ? 0.4 : 1)
            }
        }
        .chromeTextLimit()
    }

    private func tracks(_ now: NowPlaying) -> some View {
        HStack(spacing: Space.s) {
            Menu {
                ForEach(now.audio) { track in
                    Button {
                        press(.audio(track.index))
                    } label: {
                        Label(track.name, systemImage: track.index == now.audioIndex ? "checkmark" : "speaker.wave.2")
                    }
                }
            } label: {
                chip(icon: "speaker.wave.2.fill", text: now.audio.first { $0.index == now.audioIndex }?.name ?? "Audio")
            }
            .disabled(now.audio.isEmpty)
            Menu {
                Button {
                    press(.subtitle(nil))
                } label: {
                    Label("Sin subtítulos", systemImage: now.subtitleIndex == nil ? "checkmark" : "captions.bubble")
                }
                ForEach(now.subtitles) { track in
                    Button {
                        press(.subtitle(track.index))
                    } label: {
                        Label(track.name, systemImage: track.index == now.subtitleIndex ? "checkmark" : "captions.bubble")
                    }
                }
            } label: {
                chip(icon: "captions.bubble.fill", text: now.subtitles.first { $0.index == now.subtitleIndex }?.name ?? "Sin subtítulos")
            }
            Button {
                press(.stop)
            } label: {
                RoundIcon("stop.fill", style: .subheadline, weight: .bold)
                    .foregroundStyle(Theme.parchment)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Parar")
            .accessibilityShowsLargeContentViewer()
        }
    }

    private var idle: some View {
        HStack(spacing: Space.s) {
            DanteSprite(mood: .idle, height: 56)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Nada en reproducción").font(.headline).foregroundStyle(Theme.parchment)
                Text("Con las flechas te mueves por Kodi como con el mando de la tele.")
                    .font(.footnote)
                    .foregroundStyle(Theme.ash)
            }
        }
        .padding(.top, Space.s)
    }

    private var volumeRow: some View {
        let now = player.now
        let level = volume ?? Double(now?.volume ?? 0)
        return HStack(spacing: Space.s) {
            Button {
                press(.mute)
            } label: {
                RoundIcon(now?.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(Theme.parchment)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(now?.muted == true ? "Quitar silencio" : "Silenciar")
            Slider(
                value: Binding(get: { level }, set: { volume = $0 }),
                in: 0...100,
                onEditingChanged: { editing in
                    guard !editing, let v = volume else { return }
                    press(.volume(Int(v)))
                    volume = nil
                }
            )
            .tint(Theme.parchment)
            .accessibilityLabel("Volumen de Kodi")
            Text("\(Int(level))").font(Theme.pixel(20)).foregroundStyle(Theme.ash).frame(minWidth: Space.l + Space.xs, alignment: .trailing)
        }
        .disabled(now == nil)
    }

    /// Only when something is wrong: the TV stopped answering, or there is no TV to ask.
    @ViewBuilder
    private var lineage: some View {
        if let target = remote.selected {
            if player.error != nil {
                Text("\(target.name) no responde: comprueba que Kodi está abierto. Lo de arriba es lo último que dijo.")
                    .font(.caption)
                    .foregroundStyle(Theme.vellum)
            }
        } else {
            Text("Elige una tele arriba.").font(.caption).foregroundStyle(Theme.ash)
        }
    }

    // MARK: - Pieces

    private func roundButton(_ symbol: String, label: String, style: Font.TextStyle, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundIcon(symbol, side: Space.xl + Space.xs, style: style)
                .foregroundStyle(Theme.parchment)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer()
    }

    private func chip(icon: String, text: String) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: icon).font(.caption)
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(Theme.parchment)
        .padding(.horizontal, Space.s)
        .frame(maxWidth: .infinity, minHeight: Space.xl)
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

/// The arrows, OK in the middle, and the keys around them, as on the TV's remote.
struct DPad: View {
    let press: (RemoteKey) -> Void
    /// The pad, its OK (the answer bubbles' golden size) and each arrow's target, growing with the text size.
    @ScaledMetric(relativeTo: .title2) private var pad: CGFloat = 250
    @ScaledMetric(relativeTo: .title2) private var ok: CGFloat = 92

    var body: some View {
        VStack(spacing: Space.m) {
            ZStack {
                Color.clear.glassEffect(.regular, in: .circle)
                VStack {
                    arrow(.up, "chevron.up", "Arriba")
                    Spacer()
                    arrow(.down, "chevron.down", "Abajo")
                }
                .padding(.vertical, Space.s)
                HStack {
                    arrow(.left, "chevron.left", "Izquierda")
                    Spacer()
                    arrow(.right, "chevron.right", "Derecha")
                }
                .padding(.horizontal, Space.s)
                Button {
                    press(.select)
                } label: {
                    Text("OK")
                        .font(Theme.pixel(30))
                        .foregroundStyle(Theme.parchment)
                        .frame(width: ok, height: ok)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Aceptar")
            }
            .frame(width: pad, height: pad)
            .frame(maxWidth: .infinity)
            HStack(spacing: Space.xs) {
                key(.back, "arrow.uturn.backward", "Atrás")
                key(.home, "house.fill", "Inicio")
                key(.osd, "slider.horizontal.below.rectangle", "Menú del vídeo")
                key(.menu, "ellipsis", "Opciones")
                key(.info, "info.circle", "Información")
            }
        }
        // Past this size the pad would not fit the phone's width; holding a key shows it big instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func arrow(_ k: RemoteKey, _ symbol: String, _ label: String) -> some View {
        Button {
            press(k)
        } label: {
            RoundIcon(symbol, side: 64, style: .title2, weight: .bold)
                .foregroundStyle(Theme.vellum)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer()
    }

    private func key(_ k: RemoteKey, _ symbol: String, _ label: String) -> some View {
        Button {
            press(k)
        } label: {
            VStack(spacing: Space.xxs) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(label).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Theme.parchment)
            .frame(maxWidth: .infinity, minHeight: Space.xl + Space.s)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: Radius.panel))
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer()
    }
}

/// What plays on the chosen TV, along the bottom of every screen: tap it for the remote.
struct NowPlayingBar: View {
    let player: NowPlayingModel
    let remote: RemoteModel
    let open: () -> Void

    var body: some View {
        if let now = player.now, now.playing, let target = remote.selected {
            VStack(alignment: .trailing, spacing: Space.xs) {
                if let skip = now.skip {
                    TVSkipButton(label: skip) { Task { await player.press(.skip, on: target) } }
                        .padding(.horizontal, Space.s)
                        .transition(.opacity)
                }
                bar(now, target)
            }
            .animation(.smooth, value: now.skip)
        }
    }

    private func bar(_ now: NowPlaying, _ target: Target) -> some View {
        HStack(spacing: Space.s) {
            RemoteImage(url: now.thumb ?? now.fanart)
                .frame(width: 64, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: Radius.badge))
            VStack(alignment: .leading, spacing: 0) {
                Text(now.title.isEmpty ? "En \(target.name)" : now.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.parchment)
                    .lineLimit(1)
                Text([Copy.nowSubtitle(now), "en \(target.name)"].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Theme.ash)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.xxs)
            Button {
                Task { await player.press(.playPause, on: target) }
            } label: {
                RoundIcon(now.paused ? "play.fill" : "pause.fill", weight: .bold)
                    .foregroundStyle(Theme.parchment)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(now.paused ? "Seguir" : "Pausa")
            .accessibilityShowsLargeContentViewer()
        }
        .padding(.leading, Space.s)
        .padding(.vertical, Space.xxs)
        .overlay(alignment: .bottom) {
            // What plays now: the one bar in flame.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                GeometryReader { box in
                    Capsule().fill(Theme.flame)
                        .frame(width: box.size.width * Double(player.position(at: context.date)) / Double(max(now.total, 1)), height: 3)
                }
                .frame(height: 3)
            }
            .padding(.horizontal, Space.m)
        }
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: Radius.panel))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityHint("Abre el mando")
        .chromeTextLimit()
        .padding(.horizontal, Space.s)
        .padding(.bottom, Space.xxs)
    }
}

/// The skip button the TV shows right now ("Saltar intro", "Saltar resumen", "Siguiente episodio"), pressed from the
/// phone. It reads as the TV's own, word for word.
struct TVSkipButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: "forward.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.parchment)
                .lineLimit(1)
                .padding(.horizontal, Space.m)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Lo pulsa en la tele")
        .accessibilityShowsLargeContentViewer()
        .chromeTextLimit()
    }
}

/// The button that opens the remote, on screens where nothing may be playing yet.
struct RemoteButtonView: View {
    @Environment(AppModel.self) private var app
    var floating = true

    var body: some View {
        Button {
            app.showsRemote = true
        } label: {
            RoundIcon("appletvremote.gen4.fill")
                .foregroundStyle(Theme.parchment)
                .modifier(FloatingGlass(enabled: floating, in: Circle()))
        }
        .accessibilityLabel("Abrir el mando")
        .accessibilityShowsLargeContentViewer()
    }
}

/// The bar of what plays, for screens shown over the others (a sheet hides the one at the root). Tapping it closes
/// this sheet and opens the remote from the root: one sheet at a time, never one on top of another.
struct NowPlayingDock: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let player = app.player, let remote = app.remote {
                    NowPlayingBar(player: player, remote: remote) {
                        dismiss()
                        Task {
                            // The root can only show its sheet once this one has gone down.
                            try? await Task.sleep(for: .milliseconds(500))
                            app.showsRemote = true
                        }
                    }
                }
            }
    }
}

extension View {
    /// The bar of what plays along the bottom, which opens the remote.
    func nowPlayingDock() -> some View {
        modifier(NowPlayingDock())
    }
}
