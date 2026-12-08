import Foundation

/// What the remote asks of Dante. The screens talk to this, never to the network.
public protocol DanteAPI: Sendable {
    func watchable() async throws -> WatchableFeed
    func shelves() async throws -> [Shelf]
    func shelf(_ id: Shelf.ID) async throws -> [Title]
    func details(of title: Title) async throws -> TitleDetails
    func related(to title: Title) async throws -> [Title]
    func titles(matching query: String) async throws -> [Title]
    func seasons(of show: Title) async throws -> [Season]
    func versions(of media: MediaRef) async throws -> VersionList
    func targets() async throws -> [Target]
    func cast(_ source: Source, of media: MediaRef, to target: Target.ID) async throws -> CastOutcome
    func lists() async throws -> DanteLists
    func list(_ id: DanteList.ID) async throws -> ListDetail
    /// Plays episode `n` of a list on a TV, with the rest of the list after it; from `resume` seconds when given.
    func castEpisode(_ n: Int, of list: DanteList.ID, resume: Int?, to target: Target.ID) async throws -> CastOutcome
    /// What a TV plays now.
    func nowPlaying(on target: Target.ID) async throws -> NowPlaying
    /// One press of the remote on a TV.
    func press(_ button: RemoteButton, on target: Target.ID) async throws -> PressOutcome
    /// What the person says of a title they were offered; Trakt hears it.
    func tell(_ opinion: Opinion, about title: Title) async throws
}

/// `DanteAPI` over HTTP, to `dante serve` on the Mac.
public struct HTTPDanteAPI: DanteAPI {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let connection: Connection
    let transport: Transport

    public init(connection: Connection, transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }) {
        self.connection = connection
        self.transport = transport
    }

    public func watchable() async throws -> WatchableFeed {
        try await get("/kodi/watchable", [])
    }

    public func shelves() async throws -> [Shelf] {
        let body: Shelves = try await get("/kodi/shelves", [])
        return body.shelves
    }

    public func shelf(_ id: Shelf.ID) async throws -> [Title] {
        let body: Titles = try await get("/kodi/catalog", [URLQueryItem(name: "shelf", value: id)])
        return body.titles
    }

    public func details(of title: Title) async throws -> TitleDetails {
        try await get("/kodi/details", title.idQuery)
    }

    public func related(to title: Title) async throws -> [Title] {
        let body: Titles = try await get("/kodi/related", title.idQuery)
        return body.titles
    }

    public func titles(matching query: String) async throws -> [Title] {
        let body: Titles = try await get("/kodi/titles", [URLQueryItem(name: "q", value: query)])
        return body.titles
    }

    public func seasons(of show: Title) async throws -> [Season] {
        let body: Seasons = try await get("/kodi/episodes", [URLQueryItem(name: "imdb", value: show.imdbId)])
        return body.seasons
    }

    public func versions(of media: MediaRef) async throws -> VersionList {
        // The Mac searches every engine and checks AllDebrid before it answers: that can take a while.
        try await get("/kodi/sources", media.queryItems, timeout: 120)
    }

    public func targets() async throws -> [Target] {
        let body: Targets = try await get("/kodi/targets", [])
        return body.targets
    }

    public func cast(_ source: Source, of media: MediaRef, to target: Target.ID) async throws -> CastOutcome {
        var query = [URLQueryItem(name: "target", value: target), URLQueryItem(name: "hash", value: source.hash)] + media.queryItems
        if let resume = media.resume { query.append(URLQueryItem(name: "resume", value: String(resume))) }
        let (status, data) = try await send(request("/kodi/cast", query, method: "POST", timeout: 60))
        switch status {
        case 200: return .sent
        case 409: return .notReady
        case 502: return .tvDidNotAnswer
        default: throw failure(status, data)
        }
    }

    public func lists() async throws -> DanteLists {
        // The Mac asks each TV's Kodi where the lists go on, and gives a TV that is off a few seconds.
        try await get("/kodi/lists", [], timeout: 30)
    }

    public func list(_ id: DanteList.ID) async throws -> ListDetail {
        try await get("/kodi/list", [URLQueryItem(name: "id", value: id)])
    }

    public func castEpisode(_ n: Int, of list: DanteList.ID, resume: Int?, to target: Target.ID) async throws -> CastOutcome {
        var query = [URLQueryItem(name: "target", value: target), URLQueryItem(name: "list", value: list), URLQueryItem(name: "n", value: String(n))]
        if let resume { query.append(URLQueryItem(name: "resume", value: String(resume))) }
        let (status, data) = try await send(request("/kodi/cast", query, method: "POST", timeout: 30))
        switch status {
        case 200: return .sent
        case 502: return .tvDidNotAnswer
        default: throw failure(status, data)
        }
    }

    public func nowPlaying(on target: Target.ID) async throws -> NowPlaying {
        try await get("/kodi/now", [URLQueryItem(name: "target", value: target)], timeout: 8)
    }

    public func press(_ button: RemoteButton, on target: Target.ID) async throws -> PressOutcome {
        let (status, data) = try await send(request("/kodi/control", [URLQueryItem(name: "target", value: target)] + button.queryItems, method: "POST", timeout: 8))
        switch status {
        case 200: return .done
        case 409: return .nothingPlaying
        case 502: return .tvDidNotAnswer
        default: throw failure(status, data)
        }
    }

    public func tell(_ opinion: Opinion, about title: Title) async throws {
        let query = opinion.queryItems + [URLQueryItem(name: "type", value: title.type.rawValue), URLQueryItem(name: "imdb", value: title.imdbId)]
        let (status, data) = try await send(request("/kodi/opinion", query, method: "POST", timeout: 20))
        guard status == 200 else { throw failure(status, data) }
    }

    // MARK: - HTTP

    private struct Titles: Decodable { let titles: [Title] }
    private struct Shelves: Decodable { let shelves: [Shelf] }
    private struct Seasons: Decodable { let seasons: [Season] }
    private struct Targets: Decodable { let targets: [Target] }
    private struct Problem: Decodable { let error: String }

    private func request(_ path: String, _ query: [URLQueryItem], method: String = "GET", timeout: TimeInterval = 20) -> URLRequest {
        var parts = URLComponents(url: connection.baseURL, resolvingAgainstBaseURL: false)!
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: parts.url!, timeoutInterval: timeout)
        request.httpMethod = method
        // Only the remote's own routes check it, but it never hurts the others.
        request.setValue("Bearer \(connection.key)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Int, Data) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch is URLError {
            throw DanteError.unreachable
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem], timeout: TimeInterval = 20) async throws -> T {
        let (status, data) = try await send(request(path, query, timeout: timeout))
        guard status == 200 else { throw failure(status, data) }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DanteError.server(status: status, message: "the answer could not be read: \(error)")
        }
    }

    private func failure(_ status: Int, _ data: Data) -> DanteError {
        switch status {
        case 401: return .unauthorized
        case 503: return .noKeyOnMac
        default:
            let message = (try? JSONDecoder().decode(Problem.self, from: data))?.error ?? String(decoding: data.prefix(200), as: UTF8.self)
            return .server(status: status, message: message)
        }
    }
}

private extension Title {
    var idQuery: [URLQueryItem] {
        [URLQueryItem(name: "type", value: type.rawValue), URLQueryItem(name: "imdb", value: imdbId)]
    }
}
