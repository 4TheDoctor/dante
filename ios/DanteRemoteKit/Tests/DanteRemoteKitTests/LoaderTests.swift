import Testing
@testable import DanteRemoteKit

@MainActor
@Suite("Screens that wait for the Mac")
struct LoaderTests {
    let matrix = Title(imdbId: "tt0133093", type: .movie, name: "The Matrix", year: 1999, poster: nil)

    @Test("shows what the Mac answered")
    func loads() async {
        let loader = Loader<Int>()
        await loader.load { 42 }
        #expect(loader.state == .loaded(42))
    }

    @Test("keeps the reason when the Mac fails")
    func fails() async {
        let loader = Loader<Int>()
        await loader.load { throw DanteError.unreachable }
        #expect(loader.state == .failed(.unreachable))
    }

    @Test("does not ask the Mac about an empty search")
    func emptySearch() async {
        let api = FakeAPI()
        api.titlesResult = .success([matrix])
        let search = SearchModel(api: api)

        await search.search("   ")
        #expect(search.results.state == .idle)

        await search.search("matrix")
        #expect(search.results.state == .loaded([matrix]))
    }

    @Test("says why the TVs could not be listed")
    func targetsError() async {
        let api = FakeAPI()
        api.targetsResult = .failure(.noKeyOnMac)
        let remote = RemoteModel(api: api, settings: MemorySettings())

        await remote.refreshTargets()

        #expect(remote.targetsError == .noKeyOnMac)
        #expect(remote.selected == nil)
    }
}
