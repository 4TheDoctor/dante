import DanteRemoteKit
import SwiftUI

/// What was just said, with the chance to take it back; or why Trakt did not take it. One just seen also asks,
/// without stopping anything, whether it was liked: answered, Trakt rates it; left alone, it is only marked.
/// Its own view, so that the note coming and going does not lay the whole home out again.
struct OpinionNote: View {
    let home: HomeModel

    /// The height of the thumbs, and so of every note: the three are as high as each other.
    @ScaledMetric(relativeTo: .subheadline) private var control: CGFloat = 36

    @ViewBuilder
    var body: some View {
        if let pending = home.pending {
            // One line: the symbol, what it did (or, for one just seen, whether it was liked), and Deshacer. Large
            // text that does not fit in one line stacks the question under it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) {
                    noteIcon(pending)
                    if case .seen(nil) = pending.opinion {
                        likedQuestion
                    } else {
                        line(pending).lineLimit(1)
                    }
                    Spacer(minLength: Space.xxs)
                    undoButton
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        noteIcon(pending)
                        line(pending)
                        Spacer(minLength: Space.xxs)
                        undoButton
                    }
                    if case .seen(nil) = pending.opinion {
                        likedQuestion
                    }
                }
            }
            .frame(minHeight: control)
            .padding(Space.s)
            .measured("note \(pending.opinion.name)")
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.card))
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.s)
            .transition(.popIn)
            // The same note while the same title is pending: rating it changes the line, it does not pop a new note.
            .id(pending.title)
        } else if let error = home.opinionError {
            Text("No ha llegado a Trakt: \(Copy.message(for: error))")
                .font(.footnote)
                .foregroundStyle(Theme.parchment)
                .padding(Space.m)
                .glassEffect(in: RoundedRectangle(cornerRadius: Radius.card))
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.s)
        }
    }

    /// What the opinion did, short.
    private func line(_ pending: PendingOpinion) -> some View {
        Text(Copy.opinionLine(pending))
            .font(.subheadline)
            .foregroundStyle(Theme.parchment)
            // VoiceOver reads it from the symbol, with the title.
            .accessibilityHidden(true)
    }

    private func noteIcon(_ pending: PendingOpinion) -> some View {
        RoundIcon(HomeScreen.symbol(of: pending.opinion), side: 34, style: .subheadline, weight: .bold)
            .foregroundStyle(HomeScreen.tint(of: pending.opinion))
            .symbolEffect(.bounce.up, value: pending)
            .background(Theme.pit.opacity(0.5), in: Circle())
            .accessibilityLabel(Copy.opinionDone(pending))
    }

    private var undoButton: some View {
        Button("Deshacer") { withAnimation(.pop) { home.undo() } }
            .font(.subheadline.weight(.bold))
            .buttonStyle(.glass)
            .measured("undo")
    }

    /// "¿Te gustó?" and a thumb up and a thumb down: the question says what the thumbs mean, and VoiceOver reads them
    /// as "Me gustó" and "No me gustó".
    private var likedQuestion: some View {
        HStack(spacing: Space.xs) {
            Text("¿Te gustó?")
                .font(.subheadline)
                .foregroundStyle(Theme.parchment)
                .fixedSize()
                .padding(.trailing, Space.xxs)
            thumb("hand.thumbsup", label: "Me gustó", liked: true)
            thumb("hand.thumbsdown", label: "No me gustó", liked: false)
        }
    }

    private func thumb(_ symbol: String, label: String, liked: Bool) -> some View {
        Button { withAnimation(.pop) { home.rate(liked: liked) } } label: {
            RoundIcon(symbol, side: 36, style: .subheadline, weight: .semibold)
                .foregroundStyle(Theme.parchment)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(label)
    }
}

/// Where the shelves come from, and how fresh they are: its own view, so it is worked out again only when those change.
struct Lineage: View {
    let home: HomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(Copy.lineage(source: home.source, checkedAt: home.checkedAt))
            if !home.warnings.isEmpty {
                Text("Avisos del Mac: \(home.warnings.joined(separator: " · "))")
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.ash)
        .padding(.horizontal, Space.m)
        .padding(.top, -Space.s)
    }
}
