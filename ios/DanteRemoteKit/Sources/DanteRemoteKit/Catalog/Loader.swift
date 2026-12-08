import Foundation
import Observation

public enum LoadState<Value: Hashable & Sendable>: Hashable, Sendable {
    case idle
    case loading
    case loaded(Value)
    case failed(DanteError)
}

extension LoadState {
    /// What arrived, once it has.
    public var value: Value? {
        if case let .loaded(value) = self { value } else { nil }
    }
}

/// One thing a screen waits for from the Mac.
@MainActor
@Observable
public final class Loader<Value: Hashable & Sendable> {
    public private(set) var state: LoadState<Value> = .idle

    public init() {}

    public func load(_ operation: @Sendable () async throws -> Value) async {
        state = .loading
        do {
            let value = try await operation()
            // A newer search replaced this one while it waited: its answer is stale.
            guard !Task.isCancelled else { return }
            state = .loaded(value)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(error as? DanteError ?? .server(status: 0, message: error.localizedDescription))
        }
    }

    public var value: Value? { state.value }

    public func reset() {
        state = .idle
    }
}

@MainActor
@Observable
public final class SearchModel {
    public let results = Loader<[Title]>()
    private let api: DanteAPI

    public init(api: DanteAPI) {
        self.api = api
    }

    public func search(_ query: String) async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return results.reset() }
        await results.load { [api] in try await api.titles(matching: text) }
    }
}
