import DanteRemoteKit
import SwiftUI
import UIKit

struct SettingsScreen: View {
    let firstRun: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var key = ""
    @State private var check = Loader<[Target]>()

    var body: some View {
        Form {
            if firstRun {
                Section {
                    Text("Este mando habla con Dante en tu Mac. El Mac busca y elige; el iPhone solo te enseña las listas y dice a qué tele mandarlo.")
                        .foregroundStyle(Theme.ash)
                }
            }
            Section {
                TextField("192.168.1.10:7880", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Dirección del Mac")
            } footer: {
                Text("La que escribe «dante serve» al arrancar. Sin puerto se usa el 7880.")
            }
            Section {
                HStack {
                    SecureField("Clave del mando", text: $key)
                    Button("Pegar") { key = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? key }
                        .buttonStyle(.bordered)
                }
            } header: {
                Text("Clave")
            } footer: {
                Text("Ejecuta «dante remote-key» en el Mac: crea la clave y la copia. Con el Portapapeles universal, aquí solo tienes que pulsar Pegar.")
            }
            Section {
                Button("Guardar y probar") { Task { await saveAndCheck() } }
                    .disabled(Connection(address: address, key: key) == nil || key.isEmpty)
                result
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.pit)
        .navigationTitle(firstRun ? "Conecta con tu Mac" : "Ajustes")
        .toolbar {
            if !firstRun {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
        .onAppear {
            address = app.settings.address
            key = app.settings.key
        }
    }

    @ViewBuilder
    private var result: some View {
        switch check.state {
        case .idle:
            EmptyView()
        case .loading:
            ProgressView("Preguntando al Mac…")
        case .loaded(let targets):
            Label(targets.isEmpty ? "Conectado. El Mac aún no tiene teles en dante.toml." : "Conectado. Teles: " + targets.map { "\($0.name) (\($0.online ? "encendida" : "apagada"))" }.joined(separator: ", "), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.gold)
        case .failed(let error):
            Label(Copy.message(for: error), systemImage: "xmark.octagon.fill").foregroundStyle(Theme.flame)
        }
    }

    private func saveAndCheck() async {
        app.settings.address = address
        app.settings.key = key
        guard let connection = Connection(address: address, key: key) else { return }
        await check.load { try await HTTPDanteAPI(connection: connection).targets() }
        // The search opens only once the Mac accepted the key.
        if case .loaded = check.state { app.reconnect() }
    }
}
