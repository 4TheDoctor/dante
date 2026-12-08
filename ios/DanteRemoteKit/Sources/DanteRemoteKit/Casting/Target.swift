/// A TV or projector with Kodi that Dante can send to. Its address stays on the Mac.
public struct Target: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// Its Kodi answered the Mac a moment ago.
    public let online: Bool

    public init(id: String, name: String, online: Bool) {
        self.id = id
        self.name = name
        self.online = online
    }
}

public enum CastOutcome: Hashable, Sendable {
    /// The TV is opening it.
    case sent
    /// AllDebrid is still downloading it: the TV was left alone.
    case notReady
    /// The Mac could not reach Kodi on that TV.
    case tvDidNotAnswer
}
