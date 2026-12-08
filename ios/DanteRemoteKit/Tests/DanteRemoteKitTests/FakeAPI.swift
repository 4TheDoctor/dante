import Foundation
import Synchronization
@testable import DanteRemoteKit

/// A `DanteAPI` that answers from fixed results and records what was cast.
// Results are set before a test runs and only read after: no two tasks touch them at once.
final class FakeAPI: DanteAPI, @unchecked Sendable {
    var shelvesResult: Result<[Shelf], DanteError> = .success([])
    var shelfResults: [Shelf.ID: Result<[Title], DanteError>] = [:]
    var detailsResult: Result<TitleDetails, DanteError> = .failure(.unreachable)
    var relatedResult: Result<[Title], DanteError> = .success([])
    var seasonsResult: Result<[Season], DanteError> = .success([])
    var versionsResult: Result<VersionList, DanteError> = .success(VersionList(sources: [], total: 0, errors: [], warnings: []))
    var titlesResult: Result<[Title], DanteError> = .success([])
    /// One answer per call, in order; the last one repeats.
    var watchableResults: [Result<WatchableFeed, DanteError>] = []
    private let watchableCount = Mutex(0)
    var watchableCalls: Int { watchableCount.withLock { $0 } }
    var targetsResult: Result<[Target], DanteError> = .success([])
    var castResult: Result<CastOutcome, DanteError> = .success(.sent)
    var listsResult: Result<DanteLists, DanteError> = .success(DanteLists(lists: [], asked: ListAsked(answered: [], silent: [])))
    var listResult: Result<ListDetail, DanteError> = .failure(.unreachable)
    /// One answer per look, in order; the last one repeats.
    var nowResults: [Result<NowPlaying, DanteError>] = []
    var pressResult: Result<PressOutcome, DanteError> = .success(.done)
    var tellResult: Result<Void, DanteError> = .success(())
    private let opinionLog = Mutex<[String]>([])
    var opinions: [String] { opinionLog.withLock { $0 } }
    /// Every opinion sent, as it was sent.
    var told: [Opinion] { toldLog.withLock { $0 } }
    private let toldLog = Mutex<[Opinion]>([])
    private let pressLog = Mutex<[String]>([])
    var presses: [String] { pressLog.withLock { $0 } }
    private let log = Mutex<[String]>([])

    var casts: [String] { log.withLock { $0 } }

    func watchable() async throws -> WatchableFeed {
        let n = watchableCount.withLock { count in
            count += 1
            return count
        }
        return try watchableResults[min(n, watchableResults.count) - 1].get()
    }
    func shelves() async throws -> [Shelf] { try shelvesResult.get() }
    func shelf(_ id: Shelf.ID) async throws -> [Title] { try (shelfResults[id] ?? .success([])).get() }
    func details(of title: Title) async throws -> TitleDetails { try detailsResult.get() }
    func related(to title: Title) async throws -> [Title] { try relatedResult.get() }
    func titles(matching query: String) async throws -> [Title] { try titlesResult.get() }
    func seasons(of show: Title) async throws -> [Season] { try seasonsResult.get() }
    func versions(of media: MediaRef) async throws -> VersionList { try versionsResult.get() }
    func targets() async throws -> [Target] { try targetsResult.get() }
    func cast(_ source: Source, of media: MediaRef, to target: Target.ID) async throws -> CastOutcome {
        log.withLock { $0.append("\(source.hash) → \(target)") }
        return try castResult.get()
    }
    func lists() async throws -> DanteLists { try listsResult.get() }
    func nowPlaying(on target: Target.ID) async throws -> NowPlaying {
        let answer = nowResults.count > 1 ? nowResults.removeFirst() : nowResults[0]
        return try answer.get()
    }
    func tell(_ opinion: Opinion, about title: Title) async throws {
        try tellResult.get()
        opinionLog.withLock { $0.append("\(opinion.name) \(title.imdbId)") }
        toldLog.withLock { $0.append(opinion) }
    }
    func press(_ button: RemoteButton, on target: Target.ID) async throws -> PressOutcome {
        pressLog.withLock { $0.append("\(button.name) → \(target)") }
        return try pressResult.get()
    }
    func list(_ id: DanteList.ID) async throws -> ListDetail { try listResult.get() }
    func castEpisode(_ n: Int, of list: DanteList.ID, resume: Int?, to target: Target.ID) async throws -> CastOutcome {
        log.withLock { $0.append("\(list)#\(n) → \(target)") }
        return try castResult.get()
    }
}

/// Settings kept in memory, as the Keychain and UserDefaults would keep them.
@MainActor
final class MemorySettings: RemoteSettings {
    var address = ""
    var key = ""
    var lastTarget: Target.ID?
}
