import Testing
@testable import DanteRemoteKit

@MainActor
@Suite("Choosing the TV and sending to it")
struct RemoteModelTests {
    let haier = Target(id: "haier", name: "Haier", online: true)
    let magcubic = Target(id: "magcubic", name: "Magcubic", online: false)
    let matrix = Title(imdbId: "tt0133093", type: .movie, name: "The Matrix", year: 1999, poster: nil)
    let source = Source(hash: "abc", fileIdx: nil, name: "The.Matrix", size: nil, resolution: nil, hdr: [], source: nil, languages: [], cached: true, seeders: nil, engine: "e")

    @Test("offers the TV used last time when it is still there")
    func remembersLastTarget() async {
        let api = FakeAPI()
        api.targetsResult = .success([haier, magcubic])
        let settings = MemorySettings()
        settings.lastTarget = "magcubic"
        let model = RemoteModel(api: api, settings: settings)

        await model.refreshTargets()

        #expect(model.selected == magcubic)
    }

    @Test("otherwise offers the first TV that is on")
    func firstOnline() async {
        let api = FakeAPI()
        api.targetsResult = .success([magcubic, haier])
        let model = RemoteModel(api: api, settings: MemorySettings())

        await model.refreshTargets()

        #expect(model.selected == haier)
    }

    @Test("sends to the chosen TV and remembers it")
    func castRemembers() async {
        let api = FakeAPI()
        api.targetsResult = .success([haier, magcubic])
        let settings = MemorySettings()
        let model = RemoteModel(api: api, settings: settings)
        await model.refreshTargets()

        await model.cast(source, of: .movie(matrix), to: magcubic)

        #expect(api.casts == ["abc → magcubic"])
        #expect(model.lastCast == .done(.sent, to: magcubic))
        #expect(settings.lastTarget == "magcubic")
        #expect(model.selected == magcubic)
    }

    @Test("keeps the error when the Mac refuses the key")
    func castFails() async {
        let api = FakeAPI()
        api.castResult = .failure(.unauthorized)
        let model = RemoteModel(api: api, settings: MemorySettings())

        await model.cast(source, of: .movie(matrix), to: haier)

        #expect(model.lastCast == .failed(.unauthorized))
    }

    @Test("remembers a TV chosen by hand")
    func chooseByHand() {
        let settings = MemorySettings()
        let model = RemoteModel(api: FakeAPI(), settings: settings)

        model.select(magcubic)

        #expect(model.selected == magcubic)
        #expect(settings.lastTarget == "magcubic")
    }
}
