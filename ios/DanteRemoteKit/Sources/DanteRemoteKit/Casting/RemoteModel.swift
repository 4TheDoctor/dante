import Observation

/// What the remote remembers between launches. The app keeps the key in the Keychain.
@MainActor
public protocol RemoteSettings: AnyObject {
    var address: String { get set }
    var key: String { get set }
    var lastTarget: Target.ID? { get set }
}

public enum CastState: Hashable, Sendable {
    /// A version, by its id, or an episode of a list, as "list#n".
    case sending(Source.ID, to: Target)
    case done(CastOutcome, to: Target)
    case failed(DanteError)
}

@MainActor
@Observable
public final class RemoteModel {
    public private(set) var targets: [Target] = []
    public private(set) var selected: Target?
    public private(set) var lastCast: CastState?
    public private(set) var targetsError: DanteError?

    private let api: DanteAPI
    private let settings: RemoteSettings

    public init(api: DanteAPI, settings: RemoteSettings) {
        self.api = api
        self.settings = settings
    }

    /// Asks the Mac which TVs there are and which are on, and offers the last one used, or else the first one on.
    public func refreshTargets() async {
        do {
            targets = try await api.targets()
            targetsError = nil
        } catch {
            targets = []
            targetsError = error as? DanteError ?? .server(status: 0, message: error.localizedDescription)
        }
        selected = targets.first { $0.id == settings.lastTarget } ?? targets.first(where: \.online) ?? targets.first
    }

    public func select(_ target: Target) {
        selected = target
        settings.lastTarget = target.id
    }

    /// Takes the note about the last thing sent off the screen.
    public func dismissCast() {
        lastCast = nil
    }

    public func cast(_ source: Source, of media: MediaRef, to target: Target) async {
        await send(source.id, to: target) { [api] in try await api.cast(source, of: media, to: target.id) }
    }

    /// Plays episode `n` of a list on the TV, with the rest of the list after it; from `resume` seconds when given.
    public func castEpisode(_ n: Int, of list: DanteList, resume: Int?, to target: Target) async {
        await send(Self.episodeID(n, of: list.id), to: target) { [api] in try await api.castEpisode(n, of: list.id, resume: resume, to: target.id) }
    }

    /// How a list episode shows in `CastState.sending`.
    public static func episodeID(_ n: Int, of list: DanteList.ID) -> String { "\(list)#\(n)" }

    private func send(_ id: String, to target: Target, _ call: @escaping @Sendable () async throws -> CastOutcome) async {
        lastCast = .sending(id, to: target)
        do {
            let outcome = try await call()
            lastCast = .done(outcome, to: target)
            select(target)
        } catch let error as DanteError {
            lastCast = .failed(error)
        } catch {
            lastCast = .failed(.server(status: 0, message: error.localizedDescription))
        }
    }
}
