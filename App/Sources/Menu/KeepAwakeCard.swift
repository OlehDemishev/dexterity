import SwiftUI
import DexterityCore

/// Keep Awake in the menu (#172), there while the module is on. Filled with the accent while it holds the Mac.
struct KeepAwakeCard: View {
    @ObservedObject var model: KeepAwakeModel
    @ObservedObject var apps: InstalledApps

    private var state: KeepAwakeState { model.state }
    private var filled: Bool { state.holds }
    private var quiet: Color { filled ? MenuLook.onAccent.opacity(0.9) : MenuLook.quiet }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: state.holds ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep Awake", comment: "The name of the feature that stops the Mac from going to sleep by itself: heading in the menu and in the section System.")
                        .fontWeight(.semibold)
                    // Recounted only while the menu is on screen.
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        line(at: context.date)
                            .font(MenuLook.small)
                            .foregroundStyle(state.reason == nil ? quiet : (filled ? MenuLook.onAccent : .primary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if KeepAwakeChoice.offersEnd(state) {
                    Button { model.release() } label: {
                        Text("Turn Off", comment: "Menu, Keep Awake: button that ends keeping the Mac awake by hand.")
                            .font(MenuLook.small)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(MenuButtonStyle(fill: choiceFill, overFill: filled))
                }
            }
            if state.holds, state.displayRefused {
                WarningLabel(String(localized: "macOS refused to keep the display on.", comment: "Menu, Keep Awake: the Mac is held awake, but its display is not."))
                    .font(MenuLook.small)
            }
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let marked = KeepAwakeChoice.marked(state, now: context.date)
                HStack(spacing: 6) {
                    ForEach(KeepAwakeDuration.allCases, id: \.self) { duration in
                        choice(duration, marked: marked == duration)
                    }
                }
            }
        }
        .foregroundStyle(filled ? MenuLook.onAccent : .primary)
        .menuCard(fill: filled ? MenuLook.accentFill : MenuLook.card)
        .onAppear {
            model.load()
            // A chosen app is named, not shown as its id: the apps are read once, if the Rules window has not read them yet.
            let chosen = model.settings.whileApps
            if chosen.isEmpty { return }
            if apps.catalog.apps.isEmpty { apps.scan(extraBundleIDs: chosen) } else { apps.resolve(chosen) }
        }
    }

    /// Darker on the filled card, so that white text keeps its contrast.
    private var choiceFill: Color { filled ? Color.black.opacity(0.18) : Color.primary.opacity(0.08) }

    @ViewBuilder private func line(at date: Date) -> some View {
        let text = KeepAwakeModel.line(state, now: date, appName: { apps.catalog.displayName(for: $0) })
        if state.reason != nil, !state.holds {
            WarningLabel(text)
        } else {
            Text(verbatim: text)
        }
    }

    private func choice(_ duration: KeepAwakeDuration, marked: Bool) -> some View {
        let fill = marked ? (filled ? MenuLook.onAccent : MenuLook.accentFill) : choiceFill
        let textColor: Color = marked ? (filled ? MenuLook.accentFill : MenuLook.onAccent) : (filled ? MenuLook.onAccent : .primary)
        return Button { model.hold(duration) } label: {
            label(duration)
                .font(MenuLook.small.weight(marked ? .semibold : .regular))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
        }
        .buttonStyle(MenuButtonStyle(fill: fill, overFill: filled || marked))
        .accessibilityAddTraits(marked ? .isSelected : [])
        .help(duration == .untilOff ? Text("Keep the Mac awake until you switch this off", comment: "Help tag of the button “Always” of Keep Awake in the menu.") : Text(verbatim: ""))
    }

    private func label(_ duration: KeepAwakeDuration) -> Text {
        switch duration {
        case .quarterHour: return Text("15 min", comment: "Menu, Keep Awake: button that keeps the Mac awake for 15 minutes.")
        case .hour: return Text("1 h", comment: "Menu, Keep Awake: button that keeps the Mac awake for 1 hour.")
        case .twoHours: return Text("2 h", comment: "Menu, Keep Awake: button that keeps the Mac awake for 2 hours.")
        case .untilOff: return Text("Always", comment: "Menu, Keep Awake: short button that keeps the Mac awake until the user switches it off.")
        }
    }
}
