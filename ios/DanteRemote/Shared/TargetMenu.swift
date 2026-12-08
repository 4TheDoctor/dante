import DanteRemoteKit
import SwiftUI

/// The TV things go to, and whether it is on. Tapping it lists the others.
struct TargetMenu: View {
    let remote: RemoteModel
    /// Its own glass capsule, for when it floats over a picture rather than sitting in a toolbar.
    var floating = true

    var body: some View {
        Menu {
            if remote.targets.isEmpty {
                Text(remote.targetsError.map(Copy.message(for:)) ?? "El Mac no tiene teles en dante.toml.")
            }
            ForEach(remote.targets) { target in
                Button {
                    remote.select(target)
                } label: {
                    Label("\(target.name) · \(target.online ? "encendida" : "apagada")", systemImage: target == remote.selected ? "checkmark" : "tv")
                }
            }
            Divider()
            Button("Volver a mirar", systemImage: "arrow.clockwise") { Task { await remote.refreshTargets() } }
        } label: {
            HStack(spacing: Space.s) {
                // On: the flame, as everything happening now.
                Circle()
                    .fill(remote.selected?.online == true ? Theme.flame : Theme.ash)
                    .frame(width: 8, height: 8)
                    .shadow(color: remote.selected?.online == true ? Theme.flame : .clear, radius: 4)
                Text(remote.selected?.name ?? "Sin tele").font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .foregroundStyle(Theme.parchment)
            .padding(.horizontal, floating ? Space.m : Space.xxs)
            .frame(minHeight: Space.xl)
            .modifier(FloatingGlass(enabled: floating, in: Capsule()))
        }
        .accessibilityLabel(remote.selected.map { "Tele elegida: \($0.name), \($0.online ? "encendida" : "apagada"). Cambiar de tele" } ?? "Sin tele elegida. Elegir tele")
    }
}

/// Liquid Glass, when the control floats over a picture rather than sitting in a toolbar (which has its own).
struct FloatingGlass<S: Shape>: ViewModifier {
    var enabled = true
    let shape: S

    init(enabled: Bool = true, in shape: S) {
        self.enabled = enabled
        self.shape = shape
    }

    func body(content: Content) -> some View {
        if enabled {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
        }
    }
}
