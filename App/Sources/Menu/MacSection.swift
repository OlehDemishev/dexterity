import SwiftUI
import DexterityCore

/// The Mac's load in the menu (#172), there while the module is on. It tells the engine when it is on screen: only then is the
/// Mac read every 2 seconds and are the processes asked for.
struct MacSection: View {
    @ObservedObject var model: MacLoadModel

    var body: some View {
        VStack(spacing: 0) {
            MenuHeader(title: Text("Mac", comment: "Menu: the section of the Mac's load (processor, memory, disk …).")) {}
            MenuScroll {
                VStack(spacing: 7) {
                    ForEach(MacRow.rows(model.state)) { MacRowView(row: $0) }
                }
                .menuCard()
                processes
            }
        }
        .background(WindowVisibility { model.sectionVisible($0) })
    }

    private var processes: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Busiest apps", comment: "Menu, Mac: heading of the five processes using the most processor now.")
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            if model.state.processes.isEmpty {
                Text(verbatim: MacLoadText.dash)
                    .foregroundStyle(MenuLook.quiet)
                    .accessibilityLabel(Text("no value yet", comment: "VoiceOver, menu, Mac: instead of a dash, while a number is not known."))
            }
            ForEach(Array(model.state.processes.enumerated()), id: \.offset) { _, process in
                HStack(spacing: 8) {
                    Text(verbatim: process.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(verbatim: MacLoadText.percent(process.cpu)).monospacedDigit()
                }
                .font(MenuLook.small)
                .accessibilityElement(children: .combine)
            }
        }
        .menuCard()
    }
}

private struct MacRowView: View {
    let row: MacRow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: row.title).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text(verbatim: row.value)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if let share = row.share {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule().fill(row.high ? Color.orange : MenuLook.accentFill)
                            .frame(width: space.size.width * min(max(share, 0), 100) / 100)
                    }
                }
                .frame(height: 4)
            }
            if let note = row.note {
                Text(verbatim: note)
                    .font(MenuLook.small)
                    .foregroundStyle(MenuLook.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.spoken))
    }
}
