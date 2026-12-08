import Foundation

/// The versions under the groups the Mac puts them in: the best picture whose language nobody stated (the ceiling),
/// every Castilian one together, and the rest. One untitled list when there is only one group.
public struct VersionSection: Hashable, Sendable, Identifiable {
    public let title: String?
    public let sources: [Source]

    public var id: String { title ?? "all" }

    static let titles = ["ceiling": "Más calidad, idioma sin confirmar", "castilian": "En castellano", "rest": "Otras versiones"]

    public static func of(_ sources: [Source]) -> [VersionSection] {
        var order: [String] = []
        var grouped: [String: [Source]] = [:]
        for s in sources {
            let g = s.group ?? "rest"
            if grouped[g] == nil { order.append(g) }
            grouped[g, default: []].append(s)
        }
        guard order.count > 1 else { return [VersionSection(title: nil, sources: sources)] }
        return order.map { VersionSection(title: titles[$0] ?? $0, sources: grouped[$0]!) }
    }
}

extension VersionList {
    /// The one to offer first: the best in Castilian when there is one, else the first.
    public var best: Source? {
        sources.first { $0.group == "castilian" } ?? sources.first
    }
}
