import Foundation

/// Where Dante's Mac is and the key it asks of the remote (made with `dante remote-key`).
public struct Connection: Hashable, Sendable {
    /// The port `dante serve` listens on unless told otherwise.
    public static let defaultPort = 7880

    public let baseURL: URL
    public let key: String

    /// Reads the address as typed: `192.168.1.44`, `192.168.1.44:7880` or `http://mac.local:7880/`.
    public init?(address: String, key: String) {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text), parts.host?.isEmpty == false else { return nil }
        if parts.port == nil { parts.port = Self.defaultPort }
        parts.path = ""
        guard let url = parts.url else { return nil }
        self.baseURL = url
        self.key = key
    }
}

/// What can go wrong between the phone and the Mac.
public enum DanteError: Error, Hashable, Sendable {
    /// Nothing answered: the Mac is off, asleep, on another network, or the address is wrong.
    case unreachable
    /// The Mac answered but did not accept the key.
    case unauthorized
    /// The Mac has no remote key stored yet.
    case noKeyOnMac
    /// Any other answer the remote did not expect.
    case server(status: Int, message: String)
}

extension DanteError {
    /// Any error as one of these: the API only throws DanteError, the rest is a surprise.
    static func from(_ error: any Error) -> DanteError {
        error as? DanteError ?? .server(status: 0, message: error.localizedDescription)
    }
}
