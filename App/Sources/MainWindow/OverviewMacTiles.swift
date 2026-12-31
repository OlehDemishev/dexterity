import SwiftUI
import DexterityCore

/// The tiles of what Dexterity does for the Mac itself (#180).
struct KeepAwakeTile: View {
    @ObservedObject var model: KeepAwakeModel
    @ObservedObject var apps: InstalledApps
    @ObservedObject var overview: OverviewModel

    private var state: KeepAwakeState { model.state }
    @Environment(\.tileState) private var tile

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: state.holds ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 19))
                    .foregroundStyle(state.holds ? Look.tileDot(tile.hue) : Look.quiet)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(state.holds ? Look.tileFill(tile.hue).opacity(0.22) : Look.button))
                    .accessibilityHidden(true)
                // Recounted only while somebody can see it.
                if overview.isWatched {
                    TimelineView(.periodic(from: .now, by: 15)) { context in line(at: context.date) }
                } else {
                    line(at: Date())
                }
            }
            if state.holds, state.displayRefused {
                WarningLabel(String(localized: "macOS refused to keep the display on.", comment: "Menu, Keep Awake: the Mac is held awake, but its display is not."))
                    .font(Look.noteFont)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button { model.hold(.hour) } label: {
                    Text("1 h", comment: "Menu, Keep Awake: button that keeps the Mac awake for 1 hour.")
                }
                if KeepAwakeChoice.offersEnd(state) {
                    Button { model.release() } label: {
                        Text("Turn Off", comment: "Menu, Keep Awake: button that ends keeping the Mac awake by hand.")
                    }
                }
            }
            .buttonStyle(LookButtonStyle())
        }
        .tilePicture()
        TileFoot(rule)
            .onAppear {
                // A chosen app is named, not shown as its id.
                let chosen = model.settings.whileApps
                if chosen.isEmpty { return }
                if apps.catalog.apps.isEmpty { apps.scan(extraBundleIDs: chosen) } else { apps.resolve(chosen) }
            }
    }

    /// The first rule that holds the Mac awake by itself; one line.
    private var rule: Text? {
        if model.settings.whileOnPower {
            return Text("Also while the Mac is on power.", comment: "Overview, Keep Awake tile: a rule that holds the Mac awake by itself. On power: plugged in.")
        }
        if model.settings.whileExternalDisplay {
            return Text("Also while an external display is connected.", comment: "Overview, Keep Awake tile: a rule that holds the Mac awake by itself.")
        }
        if !model.settings.whileApps.isEmpty {
            return Text("Also while a chosen app runs.", comment: "Overview, Keep Awake tile: a rule that holds the Mac awake by itself.")
        }
        return nil
    }

    @ViewBuilder private func line(at date: Date) -> some View {
        let text = KeepAwakeModel.line(state, now: date, appName: { apps.catalog.displayName(for: $0) })
        if state.reason != nil, !state.holds {
            WarningLabel(text).font(.system(size: 13)).foregroundStyle(Look.text).fixedSize(horizontal: false, vertical: true)
        } else {
            TileLine(Text(verbatim: text))
        }
    }
}

struct MacLoadTile: View {
    @ObservedObject var overview: OverviewModel

    var body: some View {
        let state = overview.load ?? MacLoadState(enabled: true)
        let rows = MacRow.rows(state).filter { [MacRow.Kind.processor, .memory, .disk].contains($0.id) }
        VStack(spacing: 10) {
            ForEach(rows) { LoadBar(row: $0) }
        }
        // The last numbers, while nobody watches.
        .opacity(overview.isWatched ? 1 : 0.6)
        .tilePicture()
        TileFoot(nil)
    }
}

private struct LoadBar: View {
    let row: MacRow
    @Environment(\.tileState) private var tile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: row.title)
                Spacer(minLength: 8)
                Text(verbatim: row.value).foregroundStyle(Look.quiet).monospacedDigit()
                    .fontDesign(Look.style.monoNumbers ? .monospaced : nil)
            }
            .font(.system(size: 13))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Look.key)
                    Capsule().fill(row.high ? Color.orange : Look.tileDot(tile.hue))
                        .frame(width: space.size.width * min(max(row.share ?? 0, 0), 100) / 100)
                }
            }
            .frame(height: 6)
            if let note = row.note {
                Text(verbatim: note).font(.system(size: 12)).foregroundStyle(Look.quiet)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.spoken))
    }
}

struct QuickActionsTile: View {
    @ObservedObject var model: QuickActionsModel

    var body: some View {
        let shown = model.settings.shown
        VStack(alignment: .leading, spacing: 8) {
            ChipsLayout(spacing: 8) {
                // With nothing chosen, all of them stand there, dimmed.
                ForEach(shown.isEmpty ? QuickAction.allCases : shown, id: \.self) { button($0) }
            }
            .disabled(shown.isEmpty)
            if let notice = model.state.notice { line(notice) }
        }
        .tilePicture()
        TileFoot(shown.isEmpty ? Text("Nothing is set up yet.", comment: "Overview: a feature that is on but has nothing to do.")
            : Text("The same actions work in rules.", comment: "Overview, Quick Actions tile: at its foot."))
    }

    private func button(_ action: QuickAction) -> some View {
        let running = model.state.running.contains(action)
        return Button { model.perform(action) } label: {
            Group {
                if running {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: action.symbol).font(.system(size: 16))
                }
            }
            .frame(width: 16, height: 30)
        }
        .buttonStyle(LookButtonStyle())
        .disabled(running)
        .help(Text(verbatim: action.title))
        .accessibilityLabel(Text(verbatim: action.title))
        .accessibilityValue(running ? Text("Running…", comment: "Menu, quick actions: the name of a button while what it does is still going on. Keep it short.") : Text(verbatim: ""))
    }

    private func line(_ notice: QuickNotice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Group {
                    if notice.isFailure {
                        WarningLabel(notice.text)
                    } else {
                        Text(verbatim: notice.text)
                    }
                }
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { model.dismissNotice() } label: { Image(systemName: "xmark") }
                    .buttonStyle(LookButtonStyle(square: true))
                    .help(Text("Dismiss"))
                    .accessibilityLabel(Text("Dismiss"))
            }
            if case .notAllowed = notice {
                Button { AutomationSettings.open() } label: { Text("Open System Settings") }
                    .buttonStyle(LookButtonStyle())
            }
        }
    }
}

/// Protection has no module: the two shortcuts and the lock for cleaning, which the keyboard module carries out.
struct ProtectionTile: View {
    @ObservedObject var overview: OverviewModel
    @ObservedObject var protection: QuitProtectionModel
    @ObservedObject var cleaning: CleaningModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(.quit, Text("Quit (⌘Q)", comment: "Keyboard section → Quit and close protection: picker for what ⌘Q needs before it quits an app. Use macOS's own word for Quit."))
            row(.close, Text("Close (⌘W)", comment: "Keyboard section → Quit and close protection: picker for what ⌘W needs before it closes a window. Use macOS's own word for Close."))
            Button { cleaning.start() } label: {
                Text("Lock Keyboard for Cleaning", comment: "Menu item and button: locks the keyboard for a while, so it can be wiped.")
            }
            .buttonStyle(LookButtonStyle())
            .disabled(!cleaning.moduleRunning)
            .padding(.top, 4)
            if !cleaning.moduleRunning { KeyboardOffWarning() }
        }
        .tilePicture()
        TileFoot(nil)
    }

    private func row(_ shortcut: OverviewModel.ProtectedShortcut, _ title: Text) -> some View {
        let mode = overview.protectionMode(shortcut)
        return HStack(spacing: 8) {
            title.font(.system(size: 13))
            Spacer(minLength: 4)
            modeText(mode).font(.system(size: 12)).foregroundStyle(Look.quiet)
            Toggle(isOn: Binding(get: { overview.protectionMode(shortcut) != .off }, set: { overview.setProtection(shortcut, $0) })) {
                title
            }
            .toggleStyle(LookSwitchStyle())
            .scaleEffect(0.85)
        }
    }

    private func modeText(_ mode: QuitProtectionMode) -> Text {
        switch mode {
        case .off: return Text("Off", comment: "Keyboard section → Quit and close protection: the shortcut is not held back.")
        case .hold: return Text("Hold", comment: "Keyboard section → Quit and close protection: the shortcut must be held.")
        case .pressTwice: return Text("Press twice", comment: "Keyboard section → Quit and close protection: the shortcut must be pressed twice.")
        }
    }
}

struct ShortcutsTile: View {
    @ObservedObject var overview: OverviewModel

    var body: some View {
        HStack(spacing: 12) {
            ModifierCaps()
            line
            Spacer(minLength: 0)
        }
    }

    /// Beside the keys: the conflicts, or else what the list is.
    @ViewBuilder private var line: some View {
        if let conflicts = overview.conflicts, conflicts > 0 {
            WarningLabel {
                Text("\(conflicts) conflicts", comment: "Overview, Keyboard Shortcuts tile: how many shortcuts use the same keys as another. Plural.")
            }
            .font(Look.textFont)
            .foregroundStyle(Look.text)
        } else {
            Text("Every shortcut of Dexterity and macOS in one list.", comment: "Overview, Keyboard Shortcuts tile.")
                .lookNote()
                .lineLimit(2)
        }
    }
}
