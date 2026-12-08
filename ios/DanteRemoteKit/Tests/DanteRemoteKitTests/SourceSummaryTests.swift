import Testing
@testable import DanteRemoteKit

@Suite("How a version reads on screen")
struct SourceSummaryTests {
    func source(resolution: String? = "2160p", hdr: [String] = [], kind: String? = nil, languages: [String] = [], cached: Bool? = true, gigabytes: Double? = nil,
                group: String? = nil, heard: Bool? = nil, flags: [String]? = nil, hash: String = "h") -> Source {
        Source(hash: hash, fileIdx: nil, name: "Name", size: gigabytes.map { $0 * 1_073_741_824 }, resolution: resolution, hdr: hdr, source: kind, languages: languages, cached: cached, seeders: nil, engine: "torrentio",
               group: group, heard: heard, flags: flags)
    }

    @Test("calls 2160p 4K and keeps the HDR formats in order")
    func picture() {
        let summary = SourceSummary(source(hdr: ["DV", "HDR10"]))
        #expect(summary.picture == ["4K", "DV", "HDR10"])
        #expect(SourceSummary(source(resolution: "1080p")).picture == ["1080p"])
        #expect(SourceSummary(source(resolution: nil)).picture == [])
    }

    @Test("names the full disc and the remux, the rest as the release says")
    func kind() {
        #expect(SourceSummary(source(kind: "BDMV")).kind == "Disco completo")
        #expect(SourceSummary(source(kind: "REMUX")).kind == "Remux")
        #expect(SourceSummary(source(kind: "WEB-DL")).kind == "WEB-DL")
        #expect(SourceSummary(source(kind: "Screener")).kind == "Screener")
        #expect(SourceSummary(source(kind: nil)).kind == nil)
    }

    @Test("puts castellano first, then latino, and says so when the release states no language")
    func audio() {
        #expect(SourceSummary(source(languages: ["lat", "spa", "eng"])).audio == "Castellano")
        #expect(SourceSummary(source(languages: ["lat"])).audio == "Latino")
        #expect(SourceSummary(source(languages: ["eng", "fre"])).audio == "Inglés, francés")
        #expect(SourceSummary(source(languages: ["pol", "eng", "ita"])).audio == "Polaco, inglés…")
        #expect(SourceSummary(source(languages: ["xyz"])).audio == "Versión original")
        #expect(SourceSummary(source(languages: [])).audio == "Idioma sin indicar")
    }

    @Test("writes the size in GB with a decimal comma")
    func size() {
        #expect(SourceSummary(source(gigabytes: 60)).size == "60 GB")
        #expect(SourceSummary(source(gigabytes: 26.3)).size == "26,3 GB")
        #expect(SourceSummary(source(gigabytes: nil)).size == nil)
    }

    @Test("tells ready, still downloading, and not checked apart")
    func readiness() {
        #expect(SourceSummary(source(cached: true)).readiness == .ready)
        #expect(SourceSummary(source(cached: false)).readiness == .notReady)
        #expect(SourceSummary(source(cached: nil)).readiness == .unchecked)
    }

    @Test("marks AllDebrid as Stremio does: AD+ ready, AD↓ to download, AD? not checked")
    func badges() {
        #expect([Readiness.ready, .notReady, .unchecked].map(\.badge) == ["AD+", "AD↓", "AD?"])
        #expect(VersionFilter.ready.label == "AD+")
    }

    @Test("says when the languages were read from the file, and when its sound was recorded in a cinema")
    func provenance() {
        #expect(SourceSummary(source(languages: ["pol", "spa"], heard: true)).heard)
        #expect(!SourceSummary(source(languages: ["spa"])).heard)
        #expect(SourceSummary(source(flags: ["cinema-audio"])).cinemaAudio)
        #expect(!SourceSummary(source()).cinemaAudio)
    }

    @Test("the best for you is the first Castilian one, not the ceiling above it")
    func best() {
        let ceiling = source(group: "ceiling", hash: "a"), castilian = source(group: "castilian", hash: "b")
        #expect(VersionList(sources: [ceiling, castilian], total: 2, errors: [], warnings: []).best?.hash == "b")
        #expect(VersionList(sources: [source(group: "rest", hash: "c")], total: 1, errors: [], warnings: []).best?.hash == "c")
        #expect(VersionList(sources: [], total: 0, errors: [], warnings: []).best == nil)
    }

    @Test("lists the versions under the groups the Mac gives, and as one list when there is only one")
    func sections() {
        let a = source(group: "ceiling", hash: "a"), b = source(group: "castilian", hash: "b"), c = source(group: "castilian", hash: "c"), d = source(group: "rest", hash: "d")

        let grouped = VersionSection.of([a, b, c, d])
        #expect(grouped.map(\.title) == ["Más calidad, idioma sin confirmar", "En castellano", "Otras versiones"])
        #expect(grouped.map { $0.sources.map(\.hash) } == [["a"], ["b", "c"], ["d"]])

        #expect(VersionSection.of([d, source(group: "rest", hash: "e")]).map(\.title) == [nil])
        #expect(VersionSection.of([source(hash: "x")]).map(\.title) == [nil])
    }
}
