/// Everything the remote says to the person, in one place. Castilian, like the add-on on the TV.
public enum Copy {
    public static func message(for error: DanteError) -> String {
        switch error {
        case .unreachable:
            "No encuentro el Mac de Dante. Comprueba que está encendido, en la misma wifi que el iPhone, y que la dirección de Ajustes es la suya."
        case .unauthorized:
            "El Mac no acepta esta clave. Ejecuta «dante remote-key» en el Mac y pega la clave nueva en Ajustes."
        case .noKeyOnMac:
            "El Mac todavía no tiene clave para el mando. Ejecuta «dante remote-key» en el Mac: la copia sola, y la pegas en Ajustes."
        case let .server(status, message):
            "El Mac respondió con un error (código \(status)): \(message)"
        }
    }

    /// The first line of the note about something sent.
    public static func headline(for outcome: CastOutcome, to target: String) -> String {
        switch outcome {
        case .sent: "Enviada a \(target)"
        case .notReady: "Aún no está lista"
        case .tvDidNotAnswer: "\(target) no responde"
        }
    }

    /// The line under it: what is happening, or what to do.
    public static func detail(for outcome: CastOutcome, to target: String) -> String {
        switch outcome {
        case .sent:
            "Ya está empezando en la tele."
        case .notReady:
            "AllDebrid la está descargando. Elige una con AD+, o vuelve a intentarlo en un rato."
        case .tvDidNotAnswer:
            "Comprueba que está encendida y con Kodi abierto."
        }
    }
}
