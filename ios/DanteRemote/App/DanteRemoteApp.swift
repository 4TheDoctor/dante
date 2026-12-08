import DanteRemoteKit
import SwiftUI

@main
struct DanteRemoteApp: App {
    @State private var app = AppModel()

    init() {
        // Posters and backdrops come back when scrolling; keep them instead of downloading them again.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
        #if DEBUG
        FrameMeter.shared.startIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(Theme.flame)
                .preferredColorScheme(.dark)
        }
    }
}

/// Holds the connection to the Mac and rebuilds the client when the address or key change.
@Observable
final class AppModel {
    let settings = StoredSettings()
    private(set) var api: DanteAPI?
    private(set) var remote: RemoteModel?
    /// What the chosen TV plays, for the bar along the bottom and the remote.
    private(set) var player: NowPlayingModel?
    var showsRemote = false

    init() {
        #if DEBUG
        // For looking at the app in the simulator: `SIMCTL_CHILD_DANTE_ADDRESS` and `SIMCTL_CHILD_DANTE_KEY` given to
        // `xcrun simctl launch` connect it to the Mac, with no typing.
        let environment = ProcessInfo.processInfo.environment
        if let address = environment["DANTE_ADDRESS"], let key = environment["DANTE_KEY"] {
            settings.address = address
            settings.key = key
        }
        #endif
        reconnect()
    }

    func reconnect() {
        guard let connection = Connection(address: settings.address, key: settings.key), !settings.key.isEmpty else {
            api = nil
            remote = nil
            player = nil
            return
        }
        let api = HTTPDanteAPI(connection: connection)
        self.api = api
        remote = RemoteModel(api: api, settings: settings)
        player = NowPlayingModel(api: api)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            if let api = app.api, let remote = app.remote {
                HomeScreen(api: api, remote: remote)
            } else {
                SettingsScreen(firstRun: true)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let player = app.player, let remote = app.remote {
                NowPlayingBar(player: player, remote: remote) { app.showsRemote = true }
            }
        }
        .sheet(isPresented: $app.showsRemote) {
            if let player = app.player, let remote = app.remote {
                RemoteScreen(player: player, remote: remote)
            }
        }
        // The lock-screen card opens here: danteremote://remote.
        .onOpenURL { url in
            if url.scheme == "danteremote", url.host == "remote" { app.showsRemote = true }
        }
        // The bar looks at the TV every few seconds, and only while the app is open.
        .task(id: Watching(target: app.remote?.selected?.id, active: phase == .active)) {
            guard phase == .active, let player = app.player, let target = app.remote?.selected else { return }
            await player.watch(target, every: .seconds(3))
        }
        // What plays goes to the locked phone too, as a card whose bar runs on its own.
        .onChange(of: app.player?.now) { _, now in
            Task { await LiveCards.sync(now, target: app.remote?.selected) }
        }
        .onChange(of: phase) { _, phase in
            // Leaving the app: one last look, so the card starts from where the TV really is.
            guard phase == .background, let player = app.player, let target = app.remote?.selected else { return }
            Task {
                await player.refresh(on: target)
                await LiveCards.sync(player.now, target: target)
            }
        }
    }

    private struct Watching: Hashable {
        let target: String?
        let active: Bool
    }
}
