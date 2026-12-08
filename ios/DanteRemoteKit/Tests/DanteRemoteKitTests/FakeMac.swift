import Foundation
import Synchronization
@testable import DanteRemoteKit

/// Dante's Mac as the tests see it: answers each path from a table and records every request.
final class FakeMac: Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = "{}"
    }

    private let replies: [String: Reply]
    private let failure: URLError.Code?
    private let recorded = Mutex<[URLRequest]>([])

    init(_ replies: [String: Reply] = [:], failing failure: URLError.Code? = nil) {
        self.replies = replies
        self.failure = failure
    }

    var requests: [URLRequest] { recorded.withLock { $0 } }

    func api(key: String = "KEY") -> HTTPDanteAPI {
        HTTPDanteAPI(connection: Connection(address: "mac.test:7880", key: key)!) { request in
            self.recorded.withLock { $0.append(request) }
            if let failure = self.failure { throw URLError(failure) }
            let path = request.url!.path
            let reply = self.replies[path] ?? Reply(status: 404, body: #"{"error":"not found"}"#)
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
            return (Data(reply.body.utf8), response)
        }
    }
}

extension URLRequest {
    /// The query of the request as a dictionary, for asserting on what was asked.
    var query: [String: String] {
        let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
    }
}
