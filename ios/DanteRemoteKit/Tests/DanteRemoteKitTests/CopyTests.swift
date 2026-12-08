import Testing
@testable import DanteRemoteKit

@Suite("What the remote says")
struct CopyTests {
    @Test("tells how to make a key when the Mac has none or refuses it")
    func keyHelp() {
        #expect(Copy.message(for: .noKeyOnMac).contains("dante remote-key"))
        #expect(Copy.message(for: .unauthorized).contains("dante remote-key"))
    }

    @Test("names the TV when something was sent, and says what to do when it was not")
    func outcomes() {
        #expect(Copy.headline(for: .sent, to: "Haier") == "Enviada a Haier")
        #expect(Copy.detail(for: .sent, to: "Haier") == "Ya está empezando en la tele.")
        #expect(Copy.headline(for: .notReady, to: "Haier") == "Aún no está lista")
        #expect(Copy.detail(for: .notReady, to: "Haier").contains("AD+"))
        #expect(Copy.headline(for: .tvDidNotAnswer, to: "Haier") == "Haier no responde")
        #expect(Copy.detail(for: .tvDidNotAnswer, to: "Haier").contains("Kodi abierto"))
    }
}
